import XCTest
@testable import TrueFocusKit

/// iOS can't see inside an app: a Message pass into Instagram opens Reels too. With Instagram
/// messages-only, its shield sends you to your DMs in Safari, where the extension walls Reels.
final class MessagesOnWebTests: XCTestCase {
    func testInstagramMessagesOpenOnTheWeb() {
        XCTAssertEqual(Blocklist.messagesOnWeb(bundleID: "com.burbn.instagram", settings: TFSettings()), "instagram.com")
    }

    func testOtherAppsKeepTheirMessageButton() {
        for id in ["net.whatsapp.WhatsApp", "com.facebook.Messenger", "com.burbn.barcelona", nil] {
            XCTAssertNil(Blocklist.messagesOnWeb(bundleID: id, settings: TFSettings()), id ?? "nil")
        }
    }

    /// The shield may not get a bundle ID; the app's name still finds Instagram.
    func testInstagramIsFoundByNameWithoutABundleID() {
        XCTAssertEqual(Blocklist.messagesOnWeb(bundleID: nil, appName: "Instagram", settings: TFSettings()), "instagram.com")
        XCTAssertNil(Blocklist.messagesOnWeb(bundleID: nil, appName: "WhatsApp", settings: TFSettings()))
        XCTAssertNil(Blocklist.messagesOnWeb(bundleID: nil, appName: nil, settings: TFSettings()))
    }

    func testTurningOffMessagesOnlyBringsTheAppPassBack() {
        var settings = TFSettings()
        settings.instagramMessagesOnly = false
        XCTAssertNil(Blocklist.messagesOnWeb(bundleID: "com.burbn.instagram", settings: settings))
    }

    /// Instagram open for work, or always allowed, on this device leaves Safari fully open, so the
    /// shield can't promise DMs without Reels: the app keeps its usual pass. Settings don't sync,
    /// so the Mac's rules never get here.
    func testInstagramOpenOnThisDeviceKeepsTheUsualShield() {
        var work = TFSettings()
        work.setOpenForWork("Instagram", true)
        XCTAssertNil(Blocklist.messagesOnWeb(bundleID: "com.burbn.instagram", settings: work))
        var allowed = TFSettings()
        allowed.allowedSites = ["instagram.com"]
        XCTAssertNil(Blocklist.messagesOnWeb(bundleID: "com.burbn.instagram", settings: allowed))
    }
}
