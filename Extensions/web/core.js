/*
 * TrueFocus web core.
 *
 * Pure logic shared by background.js, content.js, popup.js, blocked.js and the node tests.
 * Classic script: sets globalThis.TFCore, and module.exports under node.
 *
 * The doom-scroll detector is a 1:1 port of
 * Packages/TrueFocusKit/Sources/TrueFocusKit/DoomScroll.swift, and the site lists mirror
 * Blocklist.swift. Keep them in step — test/rules.test.mjs and test/reminders.test.mjs check.
 */
(function (root, factory) {
  'use strict';
  var core = factory();
  root.TFCore = core;
  if (typeof module !== 'undefined' && module.exports) { module.exports = core; }
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  // ───────────────────────────── Doom-scroll detector ─────────────────────────────

  /** Same defaults as DoomScrollConfig.standard. */
  var DEFAULT_CONFIG = Object.freeze({
    burstWindowSeconds: 60,
    burstStrokes: 25,
    sessionStrokes: 60,
    sessionGapSeconds: 45,
    dwellSeconds: 8 * 60,
    focusMultiplier: 0.3,
    warnFraction: 0.7
  });

  /** DoomScrollConfig.gentle / .standard / .ruthless. */
  var PRESETS = Object.freeze({
    gentle: Object.freeze(Object.assign({}, DEFAULT_CONFIG, { burstStrokes: 40, sessionStrokes: 100, dwellSeconds: 15 * 60 })),
    standard: DEFAULT_CONFIG,
    ruthless: Object.freeze(Object.assign({}, DEFAULT_CONFIG, { burstStrokes: 15, sessionStrokes: 35, dwellSeconds: 4 * 60, focusMultiplier: 0.2 }))
  });

  /** Tolerant decode: missing or invalid keys fall back to the defaults. */
  function normalizeConfig(partial) {
    var out = {};
    var src = partial && typeof partial === 'object' ? partial : {};
    Object.keys(DEFAULT_CONFIG).forEach(function (key) {
      var value = src[key];
      out[key] = typeof value === 'number' && isFinite(value) ? value : DEFAULT_CONFIG[key];
    });
    return out;
  }

  /** Which preset (if any) a config equals — for the popup's segmented control. */
  function presetName(config) {
    var c = normalizeConfig(config);
    var names = Object.keys(PRESETS);
    for (var i = 0; i < names.length; i++) {
      var p = PRESETS[names[i]];
      var same = Object.keys(DEFAULT_CONFIG).every(function (k) { return p[k] === c[k]; });
      if (same) { return names[i]; }
    }
    return 'custom';
  }

  /** Swift's `rounded()` (to nearest, ties away from zero) for non-negative values. */
  function roundHalfAway(x) {
    return x < 0 ? -Math.round(-x) : Math.round(x);
  }

  /** DoomScrollConfig.limits(strict:). */
  function limits(config, strict) {
    var m = strict ? Math.min(Math.max(config.focusMultiplier, 0.05), 1) : 1;
    return {
      burst: Math.max(4, roundHalfAway(config.burstStrokes * m)),
      session: Math.max(8, roundHalfAway(config.sessionStrokes * m)),
      dwell: Math.max(60, config.dwellSeconds * m)
    };
  }

  var CALM = Object.freeze({ kind: 'calm' });

  /**
   * Watches scroll strokes on a feed surface and decides when you're doom-scrolling.
   * Times are in seconds (any epoch). Three rules, any one boots you:
   *   burst — too many downward strokes inside a short window (skimming)
   *   binge — too many strokes in one sitting, however slow (reels/shorts swiping)
   *   dwell — too much engaged time on the feed at all
   */
  function DoomScrollDetector(config, strict) {
    this.config = normalizeConfig(config || DEFAULT_CONFIG);
    this.strict = !!strict;
    this.reset();
  }

  DoomScrollDetector.prototype.reset = function () {
    this._strokeTimes = [];
    this._strokeWeights = [];
    this._sessionCount = 0;
    this._lastStroke = null;
    this._lastTick = null;
    this._engagedSeconds = 0;
  };

  /** One downward stroke. `screens` = how far it travelled in viewport heights. */
  DoomScrollDetector.prototype.stroke = function (time, screens) {
    if (screens === undefined) { screens = 1; }
    this._accrueEngagement(time);
    if (this._lastStroke !== null && time - this._lastStroke > this.config.sessionGapSeconds) {
      this._sessionCount = 0;
    }
    var weight = Math.min(Math.max(screens, 0.5), 3);
    this._strokeTimes.push(time);
    this._strokeWeights.push(weight);
    this._sessionCount += weight;
    this._lastStroke = time;
    this._lastTick = time;
    this._trimWindow(time);
    return this._evaluate();
  };

  /** Call every few seconds while the feed is on screen. */
  DoomScrollDetector.prototype.tick = function (time) {
    this._accrueEngagement(time);
    this._lastTick = time;
    this._trimWindow(time);
    return this._evaluate();
  };

  Object.defineProperty(DoomScrollDetector.prototype, 'progress', {
    get: function () {
      var l = limits(this.config, this.strict);
      var burst = sum(this._strokeWeights) / l.burst;
      var binge = this._sessionCount / l.session;
      var dwell = this._engagedSeconds / l.dwell;
      return Math.max(burst, binge, dwell);
    }
  });

  Object.defineProperty(DoomScrollDetector.prototype, 'engagedTime', {
    get: function () { return this._engagedSeconds; }
  });

  DoomScrollDetector.prototype._accrueEngagement = function (time) {
    // Time only counts while you're actively scrolling (a stroke within the session gap).
    if (this._lastStroke === null || this._lastTick === null) { return; }
    var activeUntil = this._lastStroke + this.config.sessionGapSeconds;
    var end = Math.min(time, activeUntil);
    if (end > this._lastTick) { this._engagedSeconds += end - this._lastTick; }
  };

  DoomScrollDetector.prototype._trimWindow = function (now) {
    var cutoff = now - this.config.burstWindowSeconds;
    while (this._strokeTimes.length && this._strokeTimes[0] < cutoff) {
      this._strokeTimes.shift();
      this._strokeWeights.shift();
    }
  };

  DoomScrollDetector.prototype._evaluate = function () {
    var l = limits(this.config, this.strict);
    if (sum(this._strokeWeights) >= l.burst) { return { kind: 'boot', reason: 'burst' }; }
    if (this._sessionCount >= l.session) { return { kind: 'boot', reason: 'binge' }; }
    if (this._engagedSeconds >= l.dwell) { return { kind: 'boot', reason: 'dwell' }; }
    var p = this.progress;
    if (p >= this.config.warnFraction) { return { kind: 'warn', fraction: Math.min(p, 1) }; }
    return CALM;
  };

  function sum(values) {
    var total = 0;
    for (var i = 0; i < values.length; i++) { total += values[i]; }
    return total;
  }

  // ───────────────────────────────── Site lists ─────────────────────────────────

  /** Blocklist.feedSites. */
  var FEED_SITES = Object.freeze([
    // The Reels tab and Explore are the scroll. A single reel opened from an account isn't
    // (see isShortFormVisit), and search lives under /explore but stays open.
    { name: 'Instagram', hosts: ['instagram.com'], shortFormPaths: ['/reels', '/explore'],
      shortFormOpen: ['/explore/search'],
      respondPath: '/direct/inbox/',
      // Sign-in checks (/challenge, /auth_platform) stay open so a new browser can sign in.
      safePaths: ['/direct', '/accounts', '/create', '/challenge', '/auth_platform'], allShortForm: false,
      workHosts: ['business.instagram.com', 'accountscenter.instagram.com', 'help.instagram.com', 'l.instagram.com'] },
    // youtube.com/upload opens in Studio, so Studio is work too.
    { name: 'YouTube', hosts: ['youtube.com', 'youtu.be'], shortFormPaths: ['/shorts'],
      respondPath: null, safePaths: ['/upload', '/account'], allShortForm: false,
      workHosts: ['studio.youtube.com'] },
    { name: 'TikTok', hosts: ['tiktok.com'], shortFormPaths: [],
      respondPath: '/messages',
      safePaths: ['/messages', '/upload', '/tiktokstudio', '/login', '/setting', '/auth', '/v2/auth'],
      allShortForm: true,
      workHosts: ['ads.tiktok.com', 'business.tiktok.com', 'developers.tiktok.com', 'seller-us.tiktok.com'] },
    // Facebook's sign-in and app-login dialogs (Graph API Explorer, "Log in with Facebook")
    // are safe, so connecting a tool never hits the focus wall.
    // Watch, Reels and Stories are the scroll. A page's video or reel isn't, and neither is a
    // single Watch video (?v=) someone linked you to.
    { name: 'Facebook', hosts: ['facebook.com'], shortFormPaths: ['/reels', '/watch', '/stories'],
      shortFormOpen: ['/watch/?v=', '/watch?v='],
      respondPath: '/messages/',
      safePaths: ['/messages', '/settings', '/adsmanager', '/ads/', '/business', '/events_manager',
        '/commerce_manager', '/billing_hub', '/ad_center', '/help', '/dialog', '/login', '/oauth',
        '/connect', '/checkpoint', '/recover', '/two_step_verification', '/auth', '/device',
        '/privacy', '/security', '/policies', '/legal'],
      allShortForm: false,
      workHosts: ['business.facebook.com', 'adsmanager.facebook.com', 'developers.facebook.com',
        'accountscenter.facebook.com', 'l.facebook.com', 'lm.facebook.com'] },
    { name: 'X', hosts: ['x.com', 'twitter.com'], shortFormPaths: [],
      respondPath: '/messages', safePaths: ['/messages', '/compose', '/settings'], allShortForm: false },
    { name: 'Threads', hosts: ['threads.net', 'threads.com'], shortFormPaths: [],
      respondPath: null, safePaths: [], allShortForm: false },
    { name: 'Reddit', hosts: ['reddit.com'], shortFormPaths: [],
      respondPath: null, safePaths: ['/message', '/settings', '/submit'], allShortForm: false },
    // LinkedIn is a work tool with a feed bolted on: only the home feed and video are the scroll.
    { name: 'LinkedIn', hosts: ['linkedin.com'], shortFormPaths: ['/video', '/feed/videos'],
      respondPath: '/messaging/',
      safePaths: ['/messaging', '/in/', '/jobs', '/company', '/school', '/search', '/mynetwork',
        '/notifications', '/sales', '/talent', '/recruiter', '/campaignmanager', '/ad/',
        '/analytics', '/dashboard', '/post/', '/feed/update/', '/posts/', '/pulse/',
        '/newsletters', '/events', '/groups', '/learning', '/premium', '/settings',
        '/psettings', '/mypreferences', '/help', '/my-items', '/services', '/verify',
        '/checkpoint', '/login', '/uas', '/signup', '/authwall', '/safety/go', '/redir/'],
      allShortForm: false,
      workHosts: ['business.linkedin.com', 'developer.linkedin.com', 'learn.linkedin.com'] },
    { name: 'Snapchat', hosts: ['snapchat.com'], shortFormPaths: ['/spotlight'],
      respondPath: null, safePaths: [], allShortForm: false },
    { name: 'Pinterest', hosts: ['pinterest.com'], shortFormPaths: [],
      respondPath: null, safePaths: [], allShortForm: false },
    { name: 'Twitch', hosts: ['twitch.tv'], shortFormPaths: [],
      respondPath: null, safePaths: [], allShortForm: false }
  ]);

  /** Blocklist.adultKeywords. */
  var ADULT_KEYWORDS = Object.freeze([
    'porn', 'xxx', 'hentai', 'xvideo', 'xnxx', 'xhamster', 'nsfw', 'onlyfans', 'camgirl',
    'redtube', 'youporn', 'brazzers', 'chaturbate', 'stripchat', 'livejasmin', 'rule34'
  ]);

  /** Blocklist.adultDomains. */
  var ADULT_DOMAINS = Object.freeze([
    'pornhub.com', 'xvideos.com', 'xnxx.com', 'xhamster.com', 'redtube.com', 'youporn.com',
    'tube8.com', 'spankbang.com', 'eporner.com', 'onlyfans.com', 'fansly.com', 'chaturbate.com',
    'stripchat.com', 'bongacams.com', 'cam4.com', 'livejasmin.com', 'myfreecams.com',
    'camsoda.com', 'brazzers.com', 'realitykings.com', 'bangbros.com', 'naughtyamerica.com',
    'porn.com', 'pornhd.com', 'hqporner.com', 'txxx.com', 'hclips.com', 'tnaflix.com',
    'empflix.com', 'motherless.com', 'fapello.com', 'rule34.xxx', 'rule34.paheal.net',
    'e-hentai.org', 'exhentai.org', 'nhentai.net', 'hanime.tv', 'hentaihaven.xxx', 'iwara.tv',
    'porntrex.com', 'beeg.com', 'sunporno.com', 'drtuber.com', 'nuvid.com', '4tube.com',
    'porntube.com', 'fuq.com', 'ixxx.com', 'thumbzilla.com', 'youjizz.com', 'keezmovies.com',
    'extremetube.com', 'spankwire.com', 'slutload.com', 'xtube.com', 'manyvids.com',
    'clips4sale.com', 'erome.com', 'thothub.to', 'coomer.su', 'kemono.su', 'simpcity.su',
    'pornpics.com', 'imagefap.com', 'literotica.com', 'sex.com', 'adultfriendfinder.com',
    'xxxbunker.com', 'pornone.com', '3movs.com', 'tubegalore.com', 'porngo.com',
    'perfectgirls.net', 'ok.xxx', 'vjav.com', 'javhd.com', 'missav.com', 'jable.tv',
    'supjav.com', 'xhamsterlive.com', 'pornhubpremium.com', 'modelhub.com', 'youporngay.com',
    'xvideos.red', 'xnxx.tv', 'sxyprn.com', 'porndig.com', 'pornktube.com', 'anysex.com',
    'hdzog.com', 'upornia.com', 'vxxx.com', 'redgifs.com', 'scrolller.com', 'f95zone.to'
  ]);

  function hostMatches(host, suffix) {
    return host === suffix || host.slice(-(suffix.length + 1)) === '.' + suffix;
  }

  /**
   * Blocklist.FeedSite.matches(host:): a site's work hosts (Ads Manager…) and link shims
   * (l.instagram.com, which only passes a link from your DMs on) are not the site.
   */
  function feedSiteForHost(host) {
    var h = String(host || '').toLowerCase();
    for (var i = 0; i < FEED_SITES.length; i++) {
      var site = FEED_SITES[i];
      if ((site.workHosts || []).some(function (w) { return hostMatches(h, w); })) { return null; }
      for (var j = 0; j < site.hosts.length; j++) {
        if (hostMatches(h, site.hosts[j])) { return site; }
      }
    }
    return null;
  }

  function feedSiteByName(name) {
    for (var i = 0; i < FEED_SITES.length; i++) {
      if (FEED_SITES[i].name === name) { return FEED_SITES[i]; }
    }
    return null;
  }

  function isSafePath(site, path) {
    // Facebook's dialogs also live under a Graph API version: /v19.0/dialog/oauth.
    var p = site.name === 'Facebook' ? path.replace(/^\/v\d+(\.\d+)?(?=\/)/, '') : path;
    return site.safePaths.some(function (prefix) { return p.indexOf(prefix) === 0; });
  }

  function isShortFormPath(site, path) {
    if (site.allShortForm) { return !isSafePath(site, path); }
    return site.shortFormPaths.some(function (p) { return path === p || path.indexOf(p + '/') === 0; });
  }

  /**
   * Whether a visit is short-form you'd scroll: a site's Reels/Watch/Explore/Stories feeds.
   * A single reel or video opened from an account or page is fine, so you can study a
   * business's videos. Unless you got there from a feed (`fromPath`, the page before this one
   * on the same site): a reel tapped in the home feed is the same endless scroll.
   */
  function isShortFormVisit(site, u, fromPath) {
    var path = u.pathname || '/';
    var full = path + (u.search || '');
    if ((site.shortFormOpen || []).some(function (p) { return full.indexOf(p) === 0; })) { return false; }
    if (isShortFormPath(site, path)) { return true; }
    if (isSingleReel(site, path)) { return !!fromPath && isFeedPath(site, fromPath); }
    return false;
  }

  /** One reel's own page: /reel/ID (and Instagram's /account/reel/ID). */
  function isSingleReel(site, path) {
    if (site.name === 'Instagram') { return /^\/(?:[\w.]+\/)?reel\/[^/]+/.test(path); }
    if (site.name === 'Facebook') { return /^\/reel\/[^/]+/.test(path); }
    return false;
  }

  /** A site's feeds: home, and its Reels/Watch/Explore/Stories scroll. Accounts, pages and search aren't. */
  function isFeedPath(site, path) {
    if (!site) { return false; }
    if (site.name === 'Instagram') {
      if (path.indexOf('/explore/search') === 0) { return false; }
      return path === '/' || path === '' || /^\/(reels|explore)(\/|$)/.test(path);
    }
    if (site.name === 'Facebook') { return isFacebookFeed(path) || /^\/(watch|reels|stories)(\/|$)/.test(path); }
    return false;
  }

  /** Blocklist.isLinkedInFeed(path:): the home feed, the only scroll on LinkedIn. */
  function isLinkedInFeed(path) {
    return path === '' || path === '/' || path === '/feed' || path === '/feed/';
  }

  /** Blocklist.isFacebookFeed(path:): the News Feed and the groups feed. */
  function isFacebookFeed(path) {
    return path === '' || path === '/' || path === '/home.php' ||
      path === '/groups' || path === '/groups/' || path === '/groups/feed' || path === '/groups/feed/';
  }

  /** Blocklist.isFacebookVideo(path:): Watch, Reels, Stories and any page's videos. */
  function isFacebookVideo(path) {
    return /(^|\/)(watch|reel|reels|stories|videos|gaming)(\/|$)/.test(path);
  }

  /** Blocklist.normalizedSite: "https://www.Notion.so/x" → "notion.so"; null if not a host. */
  function normalizedSite(input) {
    var text = String(input || '').trim().toLowerCase();
    var scheme = text.indexOf('://');
    if (scheme !== -1) { text = text.slice(scheme + 3); }
    text = text.split(/[\/?#:]/)[0];
    if (text.indexOf('www.') === 0) { text = text.slice(4); }
    text = text.replace(/^\.+|\.+$/g, '');
    if (text.indexOf('.') === -1 || text.length > 253 || !/^[a-z0-9.-]+$/.test(text)) { return null; }
    if (text.split('.').some(function (part) { return part === ''; })) { return null; }
    return text;
  }

  /** Blocklist.isAllowed(host:allowedSites:). */
  function isAllowedHost(host, allowedSites) {
    var h = String(host || '').toLowerCase();
    return (allowedSites || []).some(function (site) { return hostMatches(h, site); });
  }

  /**
   * Network rules (declarativeNetRequest, dynamic) for "Always allowed": an allow rule that
   * outranks the short-form wall (priority 1–2) but not the adult filter's rules (3).
   */
  var ALLOW_PRIORITY = 2;
  function allowRules(allowedSites) {
    var sites = [];
    (allowedSites || []).forEach(function (site) {
      if (typeof site === 'string' && site && sites.indexOf(site) === -1) { sites.push(site); }
    });
    if (!sites.length) { return []; }
    return [{ id: 1, priority: ALLOW_PRIORITY, action: { type: 'allow' },
      condition: { requestDomains: sites, resourceTypes: ['main_frame'] } }];
  }

  /** A blocked site's page in the extension, where its network rule sends you. */
  function blockedPagePath(site) {
    return '/blocked.html?reason=focus&site=' + encodeURIComponent(site);
  }

  /**
   * Network rules for "Blocked on tasks". They tie with the allow rule, and a tie goes to allow,
   * so an allowed subdomain stays open under a blocked domain; the adult filter (3) outranks both.
   */
  function blockRules(blockedSites) {
    var sites = [];
    (blockedSites || []).forEach(function (site) {
      if (typeof site === 'string' && site && sites.indexOf(site) === -1) { sites.push(site); }
    });
    return sites.map(function (site, i) {
      return { id: 2 + i, priority: ALLOW_PRIORITY,
        action: { type: 'redirect', redirect: { extensionPath: blockedPagePath(site) } },
        condition: { requestDomains: [site], resourceTypes: ['main_frame'] } };
    });
  }

  /** Every dynamic rule right now: allowed always, blocked only on a task. */
  function siteRules(eff) {
    return allowRules(eff.allowedSites).concat(eff.onTask ? blockRules(eff.blockedSites) : []);
  }

  /** Whether the browser already holds these rules, in any order. */
  function sameSiteRules(a, b) {
    function key(rule) {
      var redirect = rule.action && rule.action.redirect ? rule.action.redirect.extensionPath : '';
      var domains = (rule.condition && rule.condition.requestDomains || []).slice().sort().join(',');
      return [rule.id, rule.action && rule.action.type, redirect, domains].join('|');
    }
    return JSON.stringify(a.map(key).sort()) === JSON.stringify(b.map(key).sort());
  }

  /** TFSettings.setSiteRule: a site sits on one list, or neither. */
  function withSiteRule(lists, site, rule) {
    function without(list) { return (list || []).filter(function (s) { return s !== site; }); }
    var allowedSites = without(lists && lists.allowedSites);
    var blockedSites = without(lists && lists.blockedSites);
    if (rule === 'allow') { allowedSites.push(site); }
    if (rule === 'block') { blockedSites.push(site); }
    return { allowedSites: allowedSites, blockedSites: blockedSites };
  }

  /** The list entry covering a host: the host itself or a parent domain. */
  function listedSite(host, sites) {
    var h = String(host || '').toLowerCase();
    var found = (sites || []).filter(function (site) { return hostMatches(h, site); });
    return found.length ? found[0] : null;
  }

  /**
   * The site a tab is on, for the popup: a web page's host, or the site named by our own
   * blocked page, so you can allow a site from where it stopped you. Null for anything else.
   */
  function pageSite(url, extensionBase) {
    var text = String(url || '');
    if (extensionBase && text.indexOf(extensionBase) === 0) {
      try { return normalizedSite(new URL(text).searchParams.get('site')); } catch (e) { return null; }
    }
    return /^https?:\/\//i.test(text) ? normalizedSite(text) : null;
  }

  /** What's decided about a site, in words. `entry` is the list entry to remove to undo it. */
  function siteStatus(site, eff) {
    var elsewhere = 'If it won\u2019t load, the cause is elsewhere, like your network.';
    if (eff.adult && eff.adult.active && isAdultHost(site)) {
      return { rule: 'adult', entry: null, line: 'The adult content filter keeps this closed.' };
    }
    var allowed = listedSite(site, eff.allowedSites);
    if (allowed) { return { rule: 'allow', entry: allowed, line: 'TruFocus never blocks this site. ' + elsewhere }; }
    var blocked = listedSite(site, eff.blockedSites);
    if (blocked) {
      return { rule: 'block', entry: blocked,
        line: eff.onTask ? 'Closed while you\u2019re on a task.' : 'Open now. It closes when your next task starts.' };
    }
    var feed = feedSiteForHost(site);
    if (feed && eff.workPlatforms.indexOf(feed.name) === -1) {
      return { rule: 'none', entry: null,
        line: feed.name + (eff.onTask ? '\u2019s feed is closed on a task. Allow it to keep it all open.' : '\u2019s feed closes on your next task.') };
    }
    return { rule: 'none', entry: null, line: 'TruFocus isn\u2019t blocking this site. ' + elsewhere };
  }

  function isAdultHost(host) {
    var h = String(host || '').toLowerCase();
    for (var i = 0; i < ADULT_DOMAINS.length; i++) {
      if (hostMatches(h, ADULT_DOMAINS[i])) { return true; }
    }
    return ADULT_KEYWORDS.some(function (k) { return h.indexOf(k) !== -1; });
  }

  // ───────────────────────────── Settings & app state ─────────────────────────────

  var DEFAULT_PREFS = Object.freeze({
    hideShortForm: true,
    instagramMessagesOnly: true,
    linkedInWorkOnly: true,
    facebookWorkOnly: true,
    workPlatforms: [],
    allowedSites: [],
    blockedSites: [],
    guardEnabled: true,
    sensitivity: 'standard'
  });

  /** Seconds-since-1970 (SharedStore's date encoding) → ms, tolerant of null/strings. */
  function dateMs(value) {
    if (typeof value === 'number' && isFinite(value)) { return value * 1000; }
    if (typeof value === 'string' && value) {
      var parsed = Date.parse(value);
      return isNaN(parsed) ? null : parsed;
    }
    return null;
  }

  /**
   * TFSettings.adultFilterActive(now:): enabled, unless a turn-off request has waited out
   * its cool-off. `settings` is the app's TFSettings JSON (or null for defaults).
   */
  function adultFilterActive(settings, nowMs) {
    var s = settings || {};
    if (s.adultFilterEnabled === false) { return false; }
    var requested = dateMs(s.adultFilterOffRequestedAt);
    if (requested === null) { return true; }
    return nowMs < requested + coolOffHours(s) * 3600 * 1000;
  }

  function coolOffHours(settings) {
    var h = settings && typeof settings.adultFilterCoolOffHours === 'number' ? settings.adultFilterCoolOffHours : 24;
    return Math.min(Math.max(h, 1), 168);
  }

  /**
   * The browser's own turn-off request (made in the popup) combined with the app's.
   * Either one waiting out its cool-off turns the filter off here. Cancel = remove the request.
   */
  function adultFilterState(settings, localRequestMs, nowMs) {
    var appActive = adultFilterActive(settings, nowMs);
    var hours = coolOffHours(settings);
    var localOffAt = typeof localRequestMs === 'number' ? localRequestMs + hours * 3600 * 1000 : null;
    var localActive = localOffAt === null || nowMs < localOffAt;
    var appRequested = dateMs(settings && settings.adultFilterOffRequestedAt);
    var appOffAt = appRequested === null ? null : appRequested + hours * 3600 * 1000;
    var pending = [localOffAt, appOffAt].filter(function (t) { return t !== null && t > nowMs; });
    return {
      active: appActive && localActive,
      coolOffHours: hours,
      offAt: pending.length ? Math.min.apply(null, pending) : null,
      localRequestMs: typeof localRequestMs === 'number' ? localRequestMs : null
    };
  }

  /** Strict mode: a focus or think segment is running (or a system Focus asked for shields). */
  function isStrict(snapshot, nowMs) {
    if (!snapshot) { return false; }
    if (snapshot.systemFocusOn === true) { return true; }
    if (snapshot.mode !== 'focus' && snapshot.mode !== 'think') { return false; }
    // A segment forgotten overnight shouldn't lock the web forever.
    var started = dateMs(snapshot.modeStartedAt);
    return started === null || nowMs - started < 12 * 3600 * 1000;
  }

  /** A site list from the app's settings or, without the app, the extension's own prefs. */
  function siteList(settings, prefs, name) {
    var list = settings && Array.isArray(settings[name]) ? settings[name] : prefs[name];
    return (Array.isArray(list) ? list : []).map(normalizedSite).filter(Boolean);
  }

  /**
   * Everything a surface needs to behave: app settings win over local popup prefs.
   * `state` = { snapshot, settings, fetchedAt, source } from storage.local.tfState.
   */
  function effective(state, prefs, nowMs, localAdultRequestMs) {
    var p = Object.assign({}, DEFAULT_PREFS, prefs || {});
    var settings = state && state.settings ? state.settings : null;
    var snapshot = state && state.snapshot ? state.snapshot : null;
    var appManaged = !!settings;
    var doomScroll = settings && settings.doomScroll
      ? normalizeConfig(settings.doomScroll)
      : normalizeConfig(PRESETS[p.sensitivity] || DEFAULT_CONFIG);
    // Mirrors TFSettings.tone's default: Direct. Savage (strong language) is opt-in in the app.
    var tone = settings && (settings.tone === 'calm' || settings.tone === 'direct' || settings.tone === 'savage')
      ? settings.tone : 'direct';
    var strict = isStrict(snapshot, nowMs);
    function setting(name) {
      return settings && typeof settings[name] === 'boolean' ? settings[name] : !!p[name];
    }
    // One rule everywhere: on a task, Reels and feeds are closed and messages stay open;
    // off a task (paused, resting, stopped) everything opens, Reels included, with a
    // reminder after a while. The four rules below hold only while `onTask`.
    return {
      appManaged: appManaged,
      tone: tone,
      onTask: strict,
      hideShortForm: setting('hideShortForm'),
      instagramMessagesOnly: setting('instagramMessagesOnly'),
      linkedInWorkOnly: setting('linkedInWorkOnly'),
      facebookWorkOnly: setting('facebookWorkOnly'),
      // Off a task: minutes on a feed before a reminder, or a boot-out with lockOutAtLimit.
      remindAfterMinutes: settings && typeof settings.scrollBudgetMinutes === 'number'
        ? Math.min(Math.max(settings.scrollBudgetMinutes, 1), 120) : (p.remindAfterMinutes || 15),
      lockOutAtLimit: settings && typeof settings.lockOutAtLimit === 'boolean' ? settings.lockOutAtLimit : false,
      // The app's "Reminders off a task". Without the app's word on it, reminders stay on.
      offTaskReminders: settings && typeof settings.offTaskReminders === 'boolean' ? settings.offTaskReminders : true,
      workPlatforms: workPlatformsFrom(settings && Array.isArray(settings.workPlatforms) ? settings.workPlatforms : p.workPlatforms),
      allowedSites: siteList(settings, p, 'allowedSites'),
      blockedSites: siteList(settings, p, 'blockedSites'),
      guardEnabled: p.guardEnabled !== false,
      doomScroll: doomScroll,
      strict: strict,
      task: currentTask(snapshot),
      mode: snapshot && snapshot.mode ? snapshot.mode : 'idle',
      adult: adultFilterState(settings, localAdultRequestMs, nowMs),
      customReminders: customReminders(settings)
    };
  }

  /**
   * "Working or scrolling?" for a site you've opened for work. Instead of a boot-out it asks
   * after two minutes of scrolling, then after five more each time you say you're working.
   * A stroke counts as scrolling for 8 seconds, so reading or writing a post doesn't add up;
   * ten quiet minutes start the count over. Times are in seconds. Mirrors ScrollCheckIn in
   * TrueFocusKit. `saved` restores one from JSON.
   */
  var CHECKIN = Object.freeze({ firstAsk: 120, askAgain: 300, activeWindow: 8, idleReset: 600 });

  function ScrollCheckIn(saved) {
    this.scrolled = 0;
    this.threshold = CHECKIN.firstAsk;
    this.asking = false;
    this.lastStroke = null;
    this.lastUpdate = null;
    if (saved && typeof saved === 'object') {
      var self = this;
      ['scrolled', 'threshold', 'lastStroke', 'lastUpdate'].forEach(function (k) {
        if (typeof saved[k] === 'number' && isFinite(saved[k])) { self[k] = saved[k]; }
      });
      this.asking = saved.asking === true;
    }
  }

  ScrollCheckIn.prototype._accrue = function (time) {
    if (this.lastStroke !== null && this.lastUpdate !== null) {
      var start = Math.max(this.lastUpdate, this.lastStroke);
      var end = Math.min(time, this.lastStroke + CHECKIN.activeWindow);
      if (end > start) { this.scrolled += end - start; }
    }
    this.lastUpdate = time;
  };

  ScrollCheckIn.prototype.stroke = function (time) {
    if (this.lastStroke !== null && time - this.lastStroke > CHECKIN.idleReset && !this.asking) {
      this.scrolled = 0;
      this.threshold = CHECKIN.firstAsk;
      this.lastUpdate = time;
    }
    this._accrue(time);
    this.lastStroke = time;
  };

  /** True once, when it's time to ask; then not again until answered. */
  ScrollCheckIn.prototype.tick = function (time) {
    this._accrue(time);
    if (this.asking || this.scrolled < this.threshold) { return false; }
    this.asking = true;
    return true;
  };

  /** "Working": quiet until five more minutes of scrolling. */
  ScrollCheckIn.prototype.working = function () {
    this.asking = false;
    this.scrolled = 0;
    this.threshold = CHECKIN.askAgain;
    // The last stroke's tail belongs to the question just answered.
    this.lastStroke = null;
  };

  Object.defineProperty(ScrollCheckIn.prototype, 'minutes', {
    get: function () { return Math.round(this.threshold / 60); }
  });

  /**
   * Off a task: time spent on a feed site today, and when to remind you to get out.
   * `record` is { day, sites: { name: { seconds, nextAt } } }; returns the updated record and
   * whether to remind now. "5 more min" moves nextAt on by five minutes.
   */
  function feedTime(record, siteName, dayKeyNow, addSeconds, remindAfterMinutes) {
    var next = record && record.day === dayKeyNow ? JSON.parse(JSON.stringify(record)) : { day: dayKeyNow, sites: {} };
    var entry = next.sites[siteName] || { seconds: 0, nextAt: remindAfterMinutes * 60 };
    entry.seconds += addSeconds;
    var remind = entry.seconds >= entry.nextAt;
    next.sites[siteName] = entry;
    return { record: next, remind: remind, minutes: Math.round(entry.seconds / 60) };
  }

  function snoozeFeedTime(record, siteName, minutes) {
    var next = JSON.parse(JSON.stringify(record || { sites: {} }));
    var entry = next.sites && next.sites[siteName];
    if (entry) { entry.nextAt = entry.seconds + minutes * 60; }
    return next;
  }

  function feedReminderCopy(siteName, minutes) {
    return { title: minutes + ' minutes on ' + (siteName || 'this feed'), body: 'Still need it? Time to get out.',
      working: '5 more min', back: 'Close it' };
  }

  /** What the check-in card says. */
  function checkInCopy(siteName, task, minutes) {
    var where = siteName ? ' on ' + siteName : '';
    var body = minutes + ' minutes of scrolling' + where + '.';
    if (task) { body += ' You\u2019re on \u201C' + task + '\u201D.'; }
    return { title: 'Working or scrolling?', body: body, working: 'Working', back: 'Back to work' };
  }

  /**
   * Blocklist.workPlatforms: feed sites with a work mode. LinkedIn has its own switch; Facebook's
   * stricter work-only mode (no posts anywhere) applies while Facebook isn't open for work.
   */
  var WORK_PLATFORMS = Object.freeze(['YouTube', 'Instagram', 'X', 'Facebook']);

  function workPlatformsFrom(list) {
    return (Array.isArray(list) ? list : []).filter(function (n) { return WORK_PLATFORMS.indexOf(n) !== -1; });
  }

  /**
   * Work mode: which pages of a work platform hide a feed. YouTube hides its home grid,
   * suggestions and end screens everywhere; Instagram its home feed; X its home timeline and
   * trends; Facebook its News Feed and groups feed (pages, posting and Ads Manager stay whole).
   */
  function workFeedless(siteName, path) {
    if (siteName === 'Facebook') { return isFacebookFeed(path); }
    if (siteName === 'YouTube') { return true; }
    if (siteName === 'Instagram') { return path === '/' || path === ''; }
    if (siteName === 'X') { return path === '/home' || path === '/' || path === '' || path.indexOf('/explore') === 0; }
    return false;
  }

  /**
   * What the Mac's drift guard may hear about the active tab: host and title, only for web
   * pages, only while a focus task runs, only when the app's drift guard is on, and never
   * for a private (incognito) tab.
   */
  function tabActivity(url, title, eff, settings, incognito) {
    if (incognito) { return null; }
    if (!eff || eff.mode !== 'focus' || !eff.task) { return null; }
    if (settings && settings.macDriftGuard === false) { return null; }
    var text = String(url || '');
    if (!/^https?:\/\//i.test(text)) { return null; }
    var host = normalizedSite(text);
    if (!host) { return null; }
    return { host: host, title: String(title || '').trim().slice(0, 200) };
  }

  /**
   * Whether the popup should say the active tab is going to the Mac app: the same conditions as
   * tabActivity, while connected, and never on iPhone (its handler doesn't store reports).
   */
  function driftNoteVisible(eff, settings, connected, onIPhone) {
    if (!connected || onIPhone) { return false; }
    if (!eff || eff.mode !== 'focus' || !eff.task) { return false; }
    return !(settings && settings.macDriftGuard === false);
  }

  /** The task worth naming right now: the current one, or the next while resting/idle. */
  function currentTask(snapshot) {
    if (!snapshot) { return null; }
    var title = (snapshot.mode === 'focus' || snapshot.mode === 'think') ? snapshot.taskTitle : snapshot.nextTaskTitle;
    title = typeof title === 'string' ? title.trim() : '';
    return title || null;
  }

  // ─────────────────────────────── URL classification ───────────────────────────────

  /** Hosts that serve the site's app (and its inbox): the bare domain, www., m., web.… */
  var APP_PREFIXES = ['', 'www.', 'm.', 'mobile.', 'web.', 'mbasic.', 'touch.'];

  /** Where "respond" sends you: the inbox on this host if it has one, else the site's own. */
  function respondURL(u, site) {
    var host = u.hostname.toLowerCase();
    var app = site.hosts.some(function (h) {
      return APP_PREFIXES.some(function (p) { return host === p + h; });
    });
    return (app ? u.origin : 'https://www.' + site.hosts[0]) + site.respondPath;
  }

  /**
   * What to do with a URL.
   *   adult     → wall (only while the adult filter is active)
   *   shortform → shorts wall
   *   respond   → redirect to `redirect` (Instagram home → DMs, LinkedIn/Facebook feed → messages)
   *   cooldown  → booted earlier; wait it out
   *   strict    → focus is running; feeds are closed
   *   safe      → a feed site's messages/settings: leave alone (`feedless`: hide posts on the page)
   *   feed      → a feed: run the doom-scroll guard
   *   other     → not ours
   * `ctx.from` is the path of the page before this one on the same site, so a reel opened
   * from an account stays open and one opened from the home feed doesn't.
   */
  function classify(url, eff, cooldowns, nowMs, ctx) {
    var u;
    try { u = new URL(url); } catch (e) { return { kind: 'other' }; }
    if (u.protocol !== 'http:' && u.protocol !== 'https:') { return { kind: 'other' }; }
    var host = u.hostname.toLowerCase();
    var path = u.pathname || '/';
    if (eff && eff.adult && eff.adult.active && isAdultHost(host)) { return { kind: 'adult', host: host }; }
    // Sites you always allow are never ours to block or guard.
    if (eff && isAllowedHost(host, eff.allowedSites)) { return { kind: 'other', host: host, allowed: true }; }
    // Sites you block yourself: the whole site closes on a task, messages included.
    var blockedEntry = eff && eff.onTask ? listedSite(host, eff.blockedSites) : null;
    if (blockedEntry) { return { kind: 'strict', custom: true, site: blockedEntry, host: host, path: path }; }
    var site = feedSiteForHost(host);
    if (!site) { return { kind: 'other', host: host }; }
    var base = { site: site.name, host: host, path: path };
    if (isSafePath(site, path)) { return Object.assign({ kind: 'safe' }, base); }
    if (eff && eff.onTask && eff.hideShortForm && isShortFormVisit(site, u, ctx && ctx.from)) { return Object.assign({ kind: 'shortform' }, base); }
    // A platform you use for work: the whole site stays open — unguarded, even in focus —
    // with only its home feed hidden. Short-form was walled above. It comes before the
    // stricter modes below, which would close what you opened it for.
    if (eff && eff.workPlatforms && eff.workPlatforms.indexOf(site.name) !== -1) {
      return Object.assign({ kind: 'safe', work: true, feedless: workFeedless(site.name, path) }, base);
    }
    // Messages-only Instagram: the home feed and the story viewer land you in your DMs.
    if (eff && eff.onTask && eff.instagramMessagesOnly && site.name === 'Instagram' &&
        (path === '/' || path === '' || path === '/stories' || path.indexOf('/stories/') === 0)) {
      return Object.assign({ kind: 'respond', redirect: respondURL(u, site) }, base);
    }
    // Work-only LinkedIn: the home feed lands you in Messaging; the rest of LinkedIn is safe above.
    if (eff && eff.onTask && eff.linkedInWorkOnly && site.name === 'LinkedIn' && isLinkedInFeed(path)) {
      return Object.assign({ kind: 'respond', redirect: respondURL(u, site) }, base);
    }
    // Work-only Facebook: no feed, video or stories; pages, groups, Marketplace, events and
    // everything else stay open — unguarded, even in focus — with their posts hidden.
    if (eff && eff.onTask && eff.facebookWorkOnly && site.name === 'Facebook') {
      if (isFacebookVideo(path)) { return Object.assign({ kind: 'shortform' }, base); }
      if (isFacebookFeed(path)) { return Object.assign({ kind: 'respond', redirect: respondURL(u, site) }, base); }
      // Search results share the feed's markup; keep them so you can find a page or group.
      return Object.assign({ kind: 'safe', feedless: path.indexOf('/search') !== 0 }, base);
    }
    var remaining = cooldownRemaining(cooldowns, site.name, nowMs);
    if (remaining > 0) { return Object.assign({ kind: 'cooldown', remainingMs: remaining }, base); }
    if (eff && eff.strict) { return Object.assign({ kind: 'strict' }, base); }
    return Object.assign({ kind: 'feed' }, base);
  }

  // ─────────────────────────────────── Cooldowns ───────────────────────────────────

  /** Minutes a boot-out locks a site. Longer when it happened during focus. */
  function cooldownMinutes(strict) {
    return strict ? 20 : 10;
  }

  /** Returns a new map with `siteName` locked until now + minutes. Never shortens a lock. */
  function setCooldown(map, siteName, nowMs, minutes) {
    var next = pruneCooldowns(map, nowMs);
    var until = nowMs + minutes * 60 * 1000;
    next[siteName] = Math.max(next[siteName] || 0, until);
    return next;
  }

  function cooldownRemaining(map, siteName, nowMs) {
    if (!map || !siteName) { return 0; }
    var until = map[siteName];
    return typeof until === 'number' && until > nowMs ? until - nowMs : 0;
  }

  function pruneCooldowns(map, nowMs) {
    var next = {};
    if (!map) { return next; }
    Object.keys(map).forEach(function (k) {
      if (typeof map[k] === 'number' && map[k] > nowMs) { next[k] = map[k]; }
    });
    return next;
  }

  // ───────────────────────────────── Your own words ─────────────────────────────────
  // Mirrors CustomReminders.swift and Copy.apply(_:to:task:). test/reminders.test.mjs checks.

  /** ReminderMoment raw values: the keys of the app's settings.customReminders. */
  var REMINDER_MOMENTS = Object.freeze([
    'restOver', 'stuck', 'longFocus', 'idle', 'paused',
    'bootOut', 'shield', 'budgetWarning', 'budgetSpent', 'passEnding'
  ]);
  /** CustomReminders.titleLimit: up to this many characters, custom text is the title. */
  var REMINDER_TITLE_LIMIT = 40;
  /** CustomReminders.noTask: what {task} becomes without a task. */
  var NO_TASK = 'your next task';

  /** settings.customReminders → { moment: trimmed text } for the moments that have text. */
  function customReminders(settings) {
    var out = {};
    var raw = settings && settings.customReminders;
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) { return out; }
    REMINDER_MOMENTS.forEach(function (key) {
      var text = typeof raw[key] === 'string' ? raw[key].trim() : '';
      if (text) { out[key] = text; }
    });
    return out;
  }

  /** CustomReminders.fill: {task} (any case) → the trimmed task title, or "your next task". */
  function fillTask(text, task) {
    var title = typeof task === 'string' ? task.trim() : '';
    // A function replacement, so "$&" and friends in a task title stay literal.
    return text.replace(/\{task\}/gi, function () { return title || NO_TASK; });
  }

  /** Characters as Swift counts them (grapheme clusters), where the browser can tell. */
  function charCount(text) {
    if (typeof Intl !== 'undefined' && typeof Intl.Segmenter === 'function') {
      var n = 0;
      var it = new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(text)[Symbol.iterator]();
      while (!it.next().done) { n += 1; }
      return n;
    }
    return Array.from(text).length;
  }

  /**
   * Copy.apply: no custom text → the built-in line. Otherwise fill in {task}; up to 40
   * characters becomes the title over the built-in body, longer becomes the body under
   * the tone's title.
   */
  function personalize(line, text, task) {
    var trimmed = typeof text === 'string' ? text.trim() : '';
    if (!trimmed) { return line; }
    var filled = fillTask(trimmed, task);
    if (charCount(filled) <= REMINDER_TITLE_LIMIT) { return { title: filled, body: line.body }; }
    return { title: line.title, body: filled };
  }

  // ───────────────────────────────────── Copy ─────────────────────────────────────

  /**
   * Copy.bootOut(site:task:). `reminders` is effective().customReminders (optional):
   * its `bootOut` text, if any, is applied.
   */
  function bootOut(tone, site, task, reminders) {
    return personalize(builtInBootOut(tone, site, task), reminders && reminders.bootOut, task);
  }

  function builtInBootOut(tone, site, task) {
    var place = site ? ' of ' + site : '';
    var back = task ? 'Back to “' + task + '”.' : 'Back to what matters.';
    switch (tone) {
      case 'calm': return { title: "That's enough scrolling", body: 'Taking you out' + place + '. ' + back };
      case 'savage': return { title: 'Wake the fuck up.', body: 'Doom-scroll detected. Booted out' + place + '. ' + back };
      default: return { title: "You're scrolling.", body: 'Booted out' + place + '. ' + back };
    }
  }

  /** The soft warning toast. */
  function warnLine(tone, task) {
    var back = task ? 'Back to “' + task + '”?' : 'Back to work?';
    switch (tone) {
      case 'calm': return { title: 'You’re scrolling a lot.', body: back };
      case 'savage': return { title: 'Still scrolling?', body: back };
      default: return { title: 'You’re scrolling.', body: back };
    }
  }

  /**
   * The blocked page, by reason. `reminders` (effective().customReminders, optional):
   * `shield` applies to the focus page, `bootOut` to the doom-scroll page.
   */
  function blockedCopy(reason, tone, site, task, reminders) {
    var back = task ? 'Back to “' + task + '”.' : 'Back to what matters.';
    switch (reason) {
      case 'adult':
        return { eyebrow: 'Adult content filter', title: 'Walled off.',
          body: 'This site is filtered on this device. Turning the filter off takes a cool-off period — that’s the point.' };
      case 'shortform':
        return { eyebrow: 'Short-form', title: 'Short-form is gone.',
          body: 'Reels, Shorts and TikTok don’t exist here anymore. ' + back };
      case 'focus': {
        var shield = personalize({
          title: tone === 'calm' ? 'Not right now.' : tone === 'savage' ? 'Wake up.' : 'Not now.',
          body: (site ? site + ' is closed while you focus. ' : 'Feeds are closed while you focus. ') + back
        }, reminders && reminders.shield, task);
        return { eyebrow: 'In focus', title: shield.title, body: shield.body };
      }
      case 'cooldown':
        return { eyebrow: 'Cooling down', title: tone === 'savage' ? 'Still no.' : 'Give it a minute.',
          body: (site ? site + ' reopens when the timer runs out. ' : 'This reopens when the timer runs out. ') + back };
      default: {
        var line = bootOut(tone, site, task, reminders);
        return { eyebrow: 'Doom-scroll guard', title: line.title, body: line.body };
      }
    }
  }

  var REASON_DETAIL = Object.freeze({
    burst: 'You were skimming fast.',
    binge: 'That was a lot of swipes in one sitting.',
    dwell: 'Too long on the feed.'
  });

  // ─────────────────────────────────── Formatting ───────────────────────────────────

  /** TFFormat.clock: "4:05", "1:04:05". */
  function clock(seconds) {
    var total = Math.floor(Math.max(0, seconds));
    var h = Math.floor(total / 3600);
    var m = Math.floor((total % 3600) / 60);
    var s = total % 60;
    var ss = s < 10 ? '0' + s : String(s);
    if (h > 0) { return h + ':' + (m < 10 ? '0' + m : m) + ':' + ss; }
    return m + ':' + ss;
  }

  /** Local calendar day key, for "boots today". */
  function dayKey(nowMs) {
    var d = new Date(nowMs);
    var mm = d.getMonth() + 1;
    var dd = d.getDate();
    return d.getFullYear() + '-' + (mm < 10 ? '0' + mm : mm) + '-' + (dd < 10 ? '0' + dd : dd);
  }

  /** Seconds on the current task, live (LiveSnapshot.taskElapsed). */
  function taskElapsed(snapshot, nowMs) {
    if (!snapshot) { return 0; }
    var before = typeof snapshot.taskFocusBefore === 'number' ? snapshot.taskFocusBefore : 0;
    var started = dateMs(snapshot.modeStartedAt);
    if (snapshot.mode === 'focus' && started !== null) { return before + Math.max(0, (nowMs - started) / 1000); }
    return before;
  }

  /**
   * The juggled tasks from a snapshot, in slot order, for the popup:
   * [{ id, title, current, waiting, waitingMinutes }].
   */
  function juggleItems(snapshot, nowMs) {
    if (!snapshot || !Array.isArray(snapshot.inPlay)) { return []; }
    var working = snapshot.mode === 'focus' || snapshot.mode === 'think';
    return snapshot.inPlay
      .filter(function (item) { return item && typeof item.id === 'string' && typeof item.title === 'string'; })
      .map(function (item) {
        var since = dateMs(item.waitingSince);
        return {
          id: item.id,
          title: item.title,
          current: working && item.id === snapshot.taskID,
          waiting: since !== null,
          waitingMinutes: since !== null ? Math.max(0, Math.floor((nowMs - since) / 60000)) : 0,
        };
      });
  }

  function modeLabel(mode) {
    switch (mode) {
      case 'focus': return 'Focus';
      case 'think': return 'Think';
      case 'rest': return 'Rest';
      default: return 'Idle';
    }
  }

  return {
    DEFAULT_CONFIG: DEFAULT_CONFIG,
    PRESETS: PRESETS,
    DEFAULT_PREFS: DEFAULT_PREFS,
    FEED_SITES: FEED_SITES,
    ADULT_DOMAINS: ADULT_DOMAINS,
    ADULT_KEYWORDS: ADULT_KEYWORDS,
    REASON_DETAIL: REASON_DETAIL,
    REMINDER_MOMENTS: REMINDER_MOMENTS,
    REMINDER_TITLE_LIMIT: REMINDER_TITLE_LIMIT,
    NO_TASK: NO_TASK,
    DoomScrollDetector: DoomScrollDetector,
    normalizeConfig: normalizeConfig,
    presetName: presetName,
    limits: limits,
    feedSiteForHost: feedSiteForHost,
    feedSiteByName: feedSiteByName,
    isSafePath: isSafePath,
    isLinkedInFeed: isLinkedInFeed,
    WORK_PLATFORMS: WORK_PLATFORMS,
    workFeedless: workFeedless,
    CHECKIN: CHECKIN,
    ScrollCheckIn: ScrollCheckIn,
    checkInCopy: checkInCopy,
    feedTime: feedTime,
    snoozeFeedTime: snoozeFeedTime,
    feedReminderCopy: feedReminderCopy,
    isFacebookFeed: isFacebookFeed,
    isFacebookVideo: isFacebookVideo,
    normalizedSite: normalizedSite,
    isAllowedHost: isAllowedHost,
    allowRules: allowRules,
    blockRules: blockRules,
    blockedPagePath: blockedPagePath,
    siteRules: siteRules,
    sameSiteRules: sameSiteRules,
    withSiteRule: withSiteRule,
    listedSite: listedSite,
    pageSite: pageSite,
    siteStatus: siteStatus,
    isShortFormPath: isShortFormPath,
    isShortFormVisit: isShortFormVisit,
    isFeedPath: isFeedPath,
    isAdultHost: isAdultHost,
    adultFilterActive: adultFilterActive,
    adultFilterState: adultFilterState,
    isStrict: isStrict,
    effective: effective,
    currentTask: currentTask,
    tabActivity: tabActivity,
    driftNoteVisible: driftNoteVisible,
    classify: classify,
    cooldownMinutes: cooldownMinutes,
    setCooldown: setCooldown,
    cooldownRemaining: cooldownRemaining,
    pruneCooldowns: pruneCooldowns,
    customReminders: customReminders,
    fillTask: fillTask,
    personalize: personalize,
    bootOut: bootOut,
    warnLine: warnLine,
    blockedCopy: blockedCopy,
    clock: clock,
    dayKey: dayKey,
    dateMs: dateMs,
    taskElapsed: taskElapsed,
    juggleItems: juggleItems,
    modeLabel: modeLabel
  };
});
