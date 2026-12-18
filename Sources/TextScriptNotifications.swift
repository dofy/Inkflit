import AppKit
import UserNotifications

/// The only payload allowed outside the app is a status key resolved here,
/// an opaque store identity and the original note ID. Never include script data.
@MainActor
final class TextScriptNotifications: NSObject, UNUserNotificationCenterDelegate {
    private weak var app: AppDelegate?
    private var permission: Task<Void, Never>?
    private var fallback: [String] = []
    private var pendingClick: [AnyHashable: Any]?
    private var ready = false
    #if INKFLIT_NATIVE_TEST
    var testGranted = true
    var testRequests = [UNNotificationRequest]()
    #endif

    init(app: AppDelegate) {
        self.app = app
        super.init()
        #if !INKFLIT_NATIVE_TEST
        if !app.isolatedTest { UNUserNotificationCenter.current().delegate = self }
        #endif
    }

    func requestAccess() {
        #if !INKFLIT_NATIVE_TEST
        guard permission == nil, app?.isolatedTest == false else { return }
        permission = Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        }
        #endif
    }

    func post(status: String, noteID: String, root: URL) {
        let content = UNMutableNotificationContent()
        content.title = L("script.group")
        content.body = L(status)
        content.userInfo = ["noteId": noteID, "store": ScriptListing.digest(root.path)]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        #if INKFLIT_NATIVE_TEST
        if testGranted { testRequests.append(request) }
        else { fallback.append(status) }
        #else
        guard app?.isolatedTest == false else { return }
        Task {
            await permission?.value
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                fallback.append(status)
                return
            }
            do { try await center.add(request) }
            catch { fallback.append(status) }
        }
        #endif
    }

    func opened() {
        guard let app, ready else { return }
        if !fallback.isEmpty {
            let statuses = fallback
            fallback.removeAll()
            // No private text here, even if a different note is selected.
            let status = statuses.first(where: { $0 != "script.done" }) ?? "script.done"
            app.web.callAsyncJavaScript("window.showToast?.(status)", arguments: ["status": status],
                                        in: nil, in: .page, completionHandler: nil)
        }
        app.web.evaluateJavaScript("window.checkScriptNotice?.()", completionHandler: nil)
    }

    func editorReady() {
        ready = true
        if let info = pendingClick {
            pendingClick = nil
            reveal(info)
        }
    }

    func reveal(_ info: [AnyHashable: Any]) {
        guard let app, let id = info["noteId"] as? String else { return }
        guard ready else { pendingClick = info; return }
        guard info["store"] as? String == ScriptListing.digest(app.storageURL.deletingLastPathComponent().path) else { return }
        app.showWindow()
        app.web.callAsyncJavaScript("window.inkflitSelectNote(id, true)", arguments: ["id": id],
                                    in: nil, in: .page, completionHandler: nil)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completion: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo as? [String: String]
        let open = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        DispatchQueue.main.async {
            if open, let info { self.reveal(info) }
            completion()
        }
    }
}
