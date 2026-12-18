#if !INKFLIT_INTERACTIVE
import Foundation

// WebKit retains its registered receivers. A delayed message or reply must
// never keep the old delegate alive or look up the next scene's delegate.
final class SceneReceiver: NSObject {
    private(set) weak var owner: AppDelegate?

    init(_ owner: AppDelegate, _ role: SceneLifetimes.Role, in lifetimes: SceneLifetimes) {
        self.owner = owner
        super.init()
        lifetimes.watch(role, self)
    }
}

#if !SCENE_FIXTURE
import AppKit
import WebKit

@MainActor
extension SceneReceiver: WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let owner else { NativeDesktop.fail("message after scene release") }
        owner.userContentController(controller, didReceive: message)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let owner else { NativeDesktop.fail("reply requested after scene release") }
        owner.userContentController(controller, didReceive: message, replyHandler: replyHandler)
    }
}

extension SceneLifetimes {
    // Take weak samples before clearing slots. Only inspect windows which
    // already exist, without loading a controller's window or opening UI.
    @MainActor func capture(_ app: AppDelegate) {
        watch(.workspaceObserver, app.activationObserver)
        watch(.userContentController, app.web.configuration.userContentController)
        watch(.notePanel, app.window)
        watch(.contentView, app.window.contentView)
        watch(.toolbar, app.toolbarDrag)
        watch(.sheet, app.window.attachedSheet)
        watch(.preview, app.imagePreview)
        watch(.settings, app.settingsController)
        if let settings = app.settingsController, settings.isWindowLoaded {
            watch(.settingsWindow, settings.window)
        }
        watch(.recovery, app.testRecoveryBrowser)
        if let browser = app.testRecoveryBrowser, browser.isWindowLoaded {
            watch(.recoveryWindow, browser.window)
        }
        for window in NSApp.windows where !(window is BackgroundPanel) {
            watch(.otherWindow, window)
            watch(.otherContent, window.contentView)
            watch(.otherDelegate, window.delegate)
        }
        watch(.library, app.scripts)
        watch(.notifications, app.scriptNotifications)
        watch(.scriptJobs, app.scriptJobs)
        watch(.mainMenu, NSApp.mainMenu)
        if let menu = NSApp.mainMenu { captureItems(menu, app) }
    }

    @MainActor private func captureItems(_ menu: NSMenu, _ app: AppDelegate) {
        for item in menu.items {
            if item.target === app || item.representedObject as AnyObject? === app {
                watch(.menuItem, item)
            }
            if let submenu = item.submenu { captureItems(submenu, app) }
        }
    }
}
#endif
#endif
