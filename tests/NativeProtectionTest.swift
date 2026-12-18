#if !INKFLIT_INTERACTIVE
import WebKit

// The page only supplies a lookup key. Never print message bodies, errors,
// inputs or other values provided by the page. Retire removes this handler.
final class ProtectionTrace: NSObject, WKScriptMessageHandler {
    private weak var page: WKWebView?
    private enum Step: String {
        case begin, importImage, replaceNote, plainCommands, openEncryption, emptyField, emptyConfirmation
        case mismatch, encrypt, awaitLock, lockedPrivacy, lockedAttachments, lockedCommands
        case localizedFeedback, caret, shortcut, search, restoreFocus, shake, restartShake, clearFeedback
        case reducedMotion, unlock, unlockedCommands, addImage, previewImages, edit, listNotes, autosave
        case relock, reopen, prepareHide, resume, newNote, createPrevious, measureChrome, turn, staticTurn
        case animatedTurn, outgoingPrivacy, sampleDirection, advanceTurn, checkAnimations, checkRemoval
        case lockedFocus, returnToNote, returnPreview, lockBeforeTurn, leaveLocked, enterLocked
        case unlockAfterTurn, leaveUnlocked, rapidNavigation, returnAfterRapid, removeEncryption
        case emptyRemoval, rejectRemoval, decrypt, awaitDecryption, plainAccess, plainPreviews, reencrypt
        case awaitLockedFocus, waitFirstNote, encryptOther, awaitOtherLock, unlockOther, unlockSecond
        case checkFirst, checkSecond, awaitBlur, blurPrivacy, inactiveLock, unlockAgain, navigateAway
        case ready
    }

    @MainActor static func install(on page: WKWebView) {
        let handler = ProtectionTrace()
        handler.page = page
        NativeBatch.lifetimes.watch(.traceHandler, handler)
        page.configuration.userContentController.add(handler, name: "nativeProtectionTrace")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let page, message.webView === page, message.frameInfo.isMainFrame,
              let key = message.body as? String, let step = Step(rawValue: key) else { return }
        fputs("Native protection js \(step.rawValue)\n", stderr)
        fflush(stderr)
    }
}
#endif
