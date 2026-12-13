import Cocoa
import WebKit

/// Serialize requests from the menu, URL scheme and MCP against the live editor.
final class AutomationCoordinator {
    private unowned let app: AppDelegate
    private var automationServer: AutomationServer?
    private var automationReady = false
    private var automationBusy = false
    private var automationQueue: [([String: Any], ([String: Any]) -> Void)] = []
    private var pendingURLs: [URL] = []

    init(app: AppDelegate) { self.app = app }

    func open(_ url: URL) {
        if automationReady { handleAutomationURL(url) } else { pendingURLs.append(url) }
    }

    func stop() { automationServer?.stop() }

    func start() {
        guard !automationReady else { return }
        self.automationReady = true
        if !self.app.isolatedTest || ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_TEST"] == "1" {
            let server = AutomationServer { [weak self] request, completion in
                guard let self else { completion(["error":"Inkflit is unavailable"]); return }
                self.enqueueAutomation(request, completion: completion)
            }
            do { try server.start(); self.automationServer = server }
            catch { NSLog("Inkflit automation unavailable: %@", error.localizedDescription) }
        }
        let urls=self.pendingURLs; self.pendingURLs.removeAll(); urls.forEach { self.handleAutomationURL($0) }
        self.runNextAutomation()
    }

    private func enqueueAutomation(_ request: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard automationQueue.count < 100 else { completion(["error":"Too many pending requests"]); return }
        automationQueue.append((request,completion)); runNextAutomation()
    }
    private func runNextAutomation() {
        guard automationReady, !automationBusy, !automationQueue.isEmpty else { return }
        automationBusy=true
        let (request,completion)=automationQueue.removeFirst()
        func finish(_ reply: [String:Any]) { completion(reply); self.automationBusy=false; self.runNextAutomation() }
        func execute() {
            self.app.web.callAsyncJavaScript("try { return {value: await window.inkflitNotesOperation(request)}; } catch (error) { return {error: String(error.message || error)}; }", arguments:["request":request], in:nil, in:.page) { result in
                switch result {
                case .success(let value):
                    if let object=value as? [String:Any], let message=object["error"] as? String { finish(["error":message]) }
                    else if let object=value as? [String:Any], let result=object["value"] as? [String:Any] { finish(["result":result]) }
                    else { finish(["error":"Invalid response from editor"]) }
                case .failure(let error): finish(["error":error.localizedDescription])
                }
            }
        }
        if ["create","append","replace","delete","format-apply"].contains(request["action"] as? String ?? "") {
            app.requestFlush { ok,message in
                guard ok else { finish(["error":message ?? "Save failed"]); return }
                if self.app.usesNoteFiles && self.app.requireExistingStorage {
                    do {
                        guard let expected=self.app.loadedSnapshot, try NoteFiles.read(self.app.storageURL.deletingLastPathComponent()) == expected else {
                            finish(["error":L("error.notesChangedOutside")]); return
                        }
                    } catch { finish(["error":L("error.notesFileUnavailableRetry")]); return }
                }
                execute()
            }
        } else { execute() }
    }
    private func handleAutomationURL(_ url: URL) {
        guard let components=URLComponents(url:url,resolvingAgainstBaseURL:false), components.scheme?.lowercased()=="inkflit" else { return }
        if let link = AutomationUILink.parse(components) {
            switch link {
            case .noteID(let id): openNoteLink(target: ["id": id])
            case .noteIndex(let index): openNoteLink(target: ["index": index])
            case .appearance: app.withSettings(.appearance) { _ in }
            case .snippets: app.withSettings(.snippets) { _ in }
            case .invalid: app.showWindow(); app.showError(L("error.invalidNoteLink"))
            }
            return
        }
        guard let link = AutomationNoteLink.parse(components) else {
            app.showWindow()
            app.showError(L("error.invalidNoteLink"))
            return
        }
        let action = link.action, request = link.request, callbacks = link.callbacks
        enqueueAutomation(request) { [weak self] reply in
            guard let self else { return }
            if let error=reply["error"] as? String {
                if let callback=callbacks["x-error"], self.openAutomationCallback(callback,payload:["error":error]) { return }
                self.app.showWindow();self.app.showError(error);return
            }
            if let callback=callbacks["x-success"], let result=reply["result"] as? [String:Any] {
                if !self.openAutomationCallback(callback,payload:result) { self.app.showWindow(); self.app.showError(L("error.resultUnavailable")) }
                return
            }
            self.app.showWindow()
            if action == "list" || action == "search" {
                let query=action == "search" ? (request["query"] as? String ?? "") : ""
                self.app.web.callAsyncJavaScript("window.openNoteSearch(query)",arguments:["query":query],in:nil,in:.page,completionHandler:nil)
            } else if let result=reply["result"] as? [String:Any], let note=result["note"] as? [String:Any], let id=note["id"] as? String {
                self.app.web.callAsyncJavaScript("window.inkflitSelectNote(id)",arguments:["id":id],in:nil,in:.page,completionHandler:nil)
            }
        }
    }
    private func openNoteLink(target: [String: Any]) {
        var request = target
        request["action"] = "get"
        enqueueAutomation(request) { [weak self] reply in
            guard let self else { return }
            self.app.showWindow()
            guard let result = reply["result"] as? [String: Any], let note = result["note"] as? [String: Any],
                  let id = note["id"] as? String else {
                self.app.showError(reply["error"] as? String ?? L("error.invalidNoteLink"))
                return
            }
            self.app.web.callAsyncJavaScript("return window.inkflitSelectNote(id, true)", arguments: ["id": id], in: nil, in: .page) { [weak self] response in
                if case .success(let selected) = response, selected as? Bool == true { return }
                self?.app.showError(L("error.invalidNoteLink"))
            }
        }
    }
    private func openAutomationCallback(_ url: URL, payload: [String:Any]) -> Bool {
        guard let data=try? JSONSerialization.data(withJSONObject:payload), data.count <= 48_000,
              let text=String(data:data,encoding:.utf8), var components=URLComponents(url:url,resolvingAgainstBaseURL:false) else { return false }
        var items=components.queryItems ?? []; items.append(URLQueryItem(name:"result",value:text));components.queryItems=items
        guard let result=components.url else { return false }
        #if INKFLIT_NATIVE_TEST
        if app.isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_UI_TEST"] == "1" { app.testAutomationCallbacks.append(result); return true }
        #endif
        return NSWorkspace.shared.open(result)
    }
}
