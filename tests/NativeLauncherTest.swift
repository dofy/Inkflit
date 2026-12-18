import Foundation

extension AppDelegate {
    func startNativeTest() {
        guard isolatedTest else { NativeDesktop.fail("unexpected test host") }
        #if !INKFLIT_INTERACTIVE
        SceneTrace.log("AppDelegate ready, page loaded")
        if NativeBatch.environment["INKFLIT_FOCUS_PROBE"] == "1" {
            NativeDesktop.probe(self)
            return
        }
        #endif
        if NativeBatch.environment["INKFLIT_TEXT_SCRIPTS_TEST"] == "1" {
            NativeTextScriptTest.start(self)
            return
        }
        if let mode = NativeBatch.environment["INKFLIT_CONSISTENCY_TEST"] {
            NativeConsistencyTest.start(self, mode: mode)
            return
        }
        if (NativeBatch.environment["INKFLIT_PROTECTION_TEST"] == "1" ||
                            NativeBatch.environment["INKFLIT_COMMAND_TEST"] == "1") {
            NativeCodeEditingTest.startCommandPalette(self)
            return
        }
        if NativeBatch.environment["INKFLIT_AUTOMATION_EDIT_TEST"] == "1" {
            NativeCodeEditingTest.startAutomationEdit(self)
        }
        if NativeBatch.environment["INKFLIT_AUTOMATION_UI_TEST"] == "1" {
            NativeCodeEditingTest.startAutomationUI(self)
        }
        #if INKFLIT_INTERACTIVE
        if NativeBatch.environment["INKFLIT_TEST_BACKDROP"] == "1" {
            NativeCodeEditingTest.installBackdrop(self)
            return
        }
        #endif
        if NativeBatch.environment["INKFLIT_NATIVE_TEST"] == "1" {
            NativeCodeEditingTest.start(self)
        }
        if NativeBatch.environment["INKFLIT_CURSOR_TEST"] == "1" {
            NativeCodeEditingTest.testCursorColors(self)
        }
        if NativeBatch.environment["INKFLIT_CHECKLIST_TEST"] == "1" {
            NativeCodeEditingTest.startChecklist(self)
        }
        if NativeBatch.environment["INKFLIT_TYPOGRAPHY_TEST"] == "1" {
            NativeCodeEditingTest.testTypography(self)
        }
        if NativeBatch.environment["INKFLIT_TYPOGRAPHY_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startTypographyVim(self)
        }
        if NativeBatch.environment["INKFLIT_COMMENT_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startCommentVim(self)
        }
        if NativeBatch.environment["INKFLIT_COMMENT_LAYOUT_TEST"] == "1" {
            NativeCodeEditingTest.testCommentLayout(self)
        }
        if NativeBatch.environment["INKFLIT_COMMENT_GROUP_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startCommentGroupVim(self)
        }
        if NativeBatch.environment["INKFLIT_BLOCK_BOUNDARY_TEST"] == "1" {
            NativeCodeEditingTest.startBlockBoundary(self)
        }
        if NativeBatch.environment["INKFLIT_PLAIN_TEXT_TEST"] == "1" {
            NativeCodeEditingTest.startPlainText(self)
        }
        if NativeBatch.environment["INKFLIT_ATTACHMENT_TEST"] == "1" {
            NativeAttachmentTest.start(self)
        } else if NativeBatch.environment["INKFLIT_FILE_STORAGE_TEST"] == "1" && NativeBatch.environment["INKFLIT_DELETE_NOTICES_TEST"] != "1" && NativeBatch.environment["INKFLIT_AUTOSAVE_TEST"] != "1" && NativeBatch.environment["INKFLIT_AUTOSAVE_STREAM_TEST"] != "1" && NativeBatch.environment["INKFLIT_ONBOARDING_TEST"] != "1" && NativeBatch.environment["INKFLIT_AUTOMATION_TEST"] != "1" {
            NativeCodeEditingTest.startFileStorage(self)
        }
        if NativeBatch.environment["INKFLIT_AUTOSAVE_TEST"] == "1" {
            NativeCodeEditingTest.startAutosave(self)
        }
        if NativeBatch.environment["INKFLIT_AUTOSAVE_STREAM_TEST"] == "1" {
            NativeCodeEditingTest.startAutosaveStream(self)
        }
        if NativeBatch.environment["INKFLIT_ONBOARDING_TEST"] == "1" && NativeBatch.environment["INKFLIT_ONBOARDING_COLLISION_TEST"] != "1" {
            NativeCodeEditingTest.startOnboarding(self)
        }
        if NativeBatch.environment["INKFLIT_ONBOARDING_COLLISION_TEST"] == "1" {
            NativeCodeEditingTest.testOnboardingCollision(self)
        }
        #if INKFLIT_INTERACTIVE
        if NativeBatch.environment["INKFLIT_PLACEMENT_TEST"] == "1" {
            NativeCodeEditingTest.startPlacement(self)
        }
        if NativeBatch.environment["INKFLIT_TOOLBAR_CURSOR_TEST"] == "1" {
            NativeCodeEditingTest.startToolbarCursor(self)
        }
        if NativeBatch.environment["INKFLIT_REAL_DRAG_TEST"] == "1" {
            NativeCodeEditingTest.startRealToolbarDrag(self)
        }
        if NativeBatch.environment["INKFLIT_HEADER_DRAG_TEST"] == "1" {
            NativeCodeEditingTest.startHeaderDrag(self)
        }
        #endif
        if NativeBatch.environment["INKFLIT_SETTINGS_ACCENT_TEST"] == "1" {
            NativeCodeEditingTest.startSettingsAccent(self)
        }
        if NativeBatch.environment["INKFLIT_CODE_LINE_NUMBERS_TEST"] == "1" {
            NativeCodeEditingTest.startCodeLineNumbers(self)
        }
        if NativeBatch.environment["INKFLIT_BLOCK_CALC_TEST"] == "1" {
            NativeCodeEditingTest.startBlockCalculation(self)
        }
        if NativeBatch.environment["INKFLIT_SNIPPETS_TEST"] == "1" {
            NativeCodeEditingTest.startSnippets(self)
        }
        if NativeBatch.environment["INKFLIT_DELETE_NOTICES_TEST"] == "1" {
            NativeCodeEditingTest.startDeleteNotices(self)
        }
        if NativeBatch.environment["INKFLIT_VIM_BOUNDARIES_TEST"] == "1" {
            NativeCodeEditingTest.startVimBoundaries(self)
        }
        if NativeBatch.environment["INKFLIT_CHECKLIST_PREFIX_TEST"] == "1" {
            NativeCodeEditingTest.startChecklistPrefix(self)
        }
        if NativeBatch.environment["INKFLIT_VIM_TOGGLE_TEST"] == "1" {
            NativeCodeEditingTest.startVimToggle(self)
        }
        if NativeBatch.environment["INKFLIT_READING_NAV_TEST"] == "1" {
            NativeCodeEditingTest.startReadingNavigation(self)
        }
    }
}
