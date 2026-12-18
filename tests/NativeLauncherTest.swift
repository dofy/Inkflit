import Foundation

extension AppDelegate {
    func startNativeTest() {
        guard isolatedTest else { NativeDesktop.fail("unexpected test host") }
        #if !INKFLIT_INTERACTIVE
        if ProcessInfo.processInfo.environment["INKFLIT_FOCUS_PROBE"] == "1" {
            NativeDesktop.probe(self)
            return
        }
        #endif
        if ProcessInfo.processInfo.environment["INKFLIT_TEXT_SCRIPTS_TEST"] == "1" {
            NativeTextScriptTest.start(self)
            return
        }
        if let mode = ProcessInfo.processInfo.environment["INKFLIT_CONSISTENCY_TEST"] {
            NativeConsistencyTest.start(self, mode: mode)
            return
        }
        if (ProcessInfo.processInfo.environment["INKFLIT_PROTECTION_TEST"] == "1" ||
                            ProcessInfo.processInfo.environment["INKFLIT_COMMAND_TEST"] == "1") {
            NativeCodeEditingTest.startCommandPalette(self)
            return
        }
        if ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_EDIT_TEST"] == "1" {
            NativeCodeEditingTest.startAutomationEdit(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_UI_TEST"] == "1" {
            NativeCodeEditingTest.startAutomationUI(self)
        }
        #if INKFLIT_INTERACTIVE
        if ProcessInfo.processInfo.environment["INKFLIT_TEST_BACKDROP"] == "1" {
            NativeCodeEditingTest.installBackdrop(self)
            return
        }
        #endif
        if ProcessInfo.processInfo.environment["INKFLIT_NATIVE_TEST"] == "1" {
            NativeCodeEditingTest.start(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_CURSOR_TEST"] == "1" {
            NativeCodeEditingTest.testCursorColors(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_CHECKLIST_TEST"] == "1" {
            NativeCodeEditingTest.startChecklist(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_TYPOGRAPHY_TEST"] == "1" {
            NativeCodeEditingTest.testTypography(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_TYPOGRAPHY_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startTypographyVim(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_COMMENT_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startCommentVim(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_COMMENT_LAYOUT_TEST"] == "1" {
            NativeCodeEditingTest.testCommentLayout(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_COMMENT_GROUP_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startCommentGroupVim(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_BLOCK_BOUNDARY_TEST"] == "1" {
            NativeCodeEditingTest.startBlockBoundary(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_PLAIN_TEXT_TEST"] == "1" {
            NativeCodeEditingTest.startPlainText(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_ATTACHMENT_TEST"] == "1" {
            NativeAttachmentTest.start(self)
        } else if ProcessInfo.processInfo.environment["INKFLIT_FILE_STORAGE_TEST"] == "1" && ProcessInfo.processInfo.environment["INKFLIT_DELETE_NOTICES_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_STREAM_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_TEST"] != "1" {
            NativeCodeEditingTest.startFileStorage(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_TEST"] == "1" {
            NativeCodeEditingTest.startAutosave(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_STREAM_TEST"] == "1" {
            NativeCodeEditingTest.startAutosaveStream(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_TEST"] == "1" && ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_COLLISION_TEST"] != "1" {
            NativeCodeEditingTest.startOnboarding(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_COLLISION_TEST"] == "1" {
            NativeCodeEditingTest.testOnboardingCollision(self)
        }
        #if INKFLIT_INTERACTIVE
        if ProcessInfo.processInfo.environment["INKFLIT_PLACEMENT_TEST"] == "1" {
            NativeCodeEditingTest.startPlacement(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_TOOLBAR_CURSOR_TEST"] == "1" {
            NativeCodeEditingTest.startToolbarCursor(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_REAL_DRAG_TEST"] == "1" {
            NativeCodeEditingTest.startRealToolbarDrag(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_HEADER_DRAG_TEST"] == "1" {
            NativeCodeEditingTest.startHeaderDrag(self)
        }
        #endif
        if ProcessInfo.processInfo.environment["INKFLIT_SETTINGS_ACCENT_TEST"] == "1" {
            NativeCodeEditingTest.startSettingsAccent(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_CODE_LINE_NUMBERS_TEST"] == "1" {
            NativeCodeEditingTest.startCodeLineNumbers(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_BLOCK_CALC_TEST"] == "1" {
            NativeCodeEditingTest.startBlockCalculation(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_SNIPPETS_TEST"] == "1" {
            NativeCodeEditingTest.startSnippets(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_DELETE_NOTICES_TEST"] == "1" {
            NativeCodeEditingTest.startDeleteNotices(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_VIM_BOUNDARIES_TEST"] == "1" {
            NativeCodeEditingTest.startVimBoundaries(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_CHECKLIST_PREFIX_TEST"] == "1" {
            NativeCodeEditingTest.startChecklistPrefix(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_VIM_TOGGLE_TEST"] == "1" {
            NativeCodeEditingTest.startVimToggle(self)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_READING_NAV_TEST"] == "1" {
            NativeCodeEditingTest.startReadingNavigation(self)
        }
    }
}
