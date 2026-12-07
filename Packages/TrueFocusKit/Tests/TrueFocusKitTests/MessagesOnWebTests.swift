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

    func testTurningOffMessagesOnlyBringsTheAppPassBack() {
        var settings = TFSettings()
        settings.instagramMessagesOnly = false
        XCTAssertNil(Blocklist.messagesOnWeb(bundleID: "com.burbn.instagram", settings: settings))
    }

    /// Instagram open for work is a Mac and browser rule: the iPhone app still has no pass.
    func testOpenForWorkOnTheMacDoesNotOpenTheIPhoneApp() {
        var settings = TFSettings()
        settings.setOpenForWork("Instagram", true)
        settings.allowedSites = ["instagram.com"]
        XCTAssertEqual(Blocklist.messagesOnWeb(bundleID: "com.burbn.instagram", settings: settings), "instagram.com")
    }
}
