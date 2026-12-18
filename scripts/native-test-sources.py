"""Materialize only the L4 host bindings in a new, private build directory.

The signed app, L5 and the opt-in settings proof keep their own entry points.
Never edit Sources or reuse generated Swift from another build.
"""
from pathlib import Path
import sys

BINDINGS = {
    "NoteWindow.swift": ("class NotePanel: NSPanel", "class NotePanel: BackgroundPanel"),
    "NoteAttachments.swift": ("class ImagePreviewPanel: NSPanel", "class ImagePreviewPanel: BackgroundPanel"),
    "SettingsControls.swift": ("class SettingsWindow: NSWindow", "class SettingsWindow: BackgroundPanel"),
    "main.swift": ("let delegate = AppDelegate()\napp.delegate = delegate", "MainActor.assumeIsolated { NativeBatch.start() }"),
}

# Keep each registration (including its reply protocol and content world)
# intact. Only the L4 test host uses a non-owning receiver.
RECEIVERS = {
    'add(self, name: "inkflit")': "editorHandler",
    'addScriptMessageHandler(self, contentWorld: .page, name: "inkflitTextScripts")': "scriptsHandler",
    'addScriptMessageHandler(self, contentWorld: .page, name: "inkflitAttachment")': "attachmentHandler",
}


def bind_receivers(source):
    for call, role in RECEIVERS.items():
        before = "config.userContentController." + call
        if source.count(before) != 1:
            sys.exit("Unexpected L4 message registration: " + role)
        receiver = f"SceneReceiver(self, .{role}, in: NativeBatch.lifetimes)"
        source = source.replace(before, before.replace("(self,", f"({receiver},"))
    if "userContentController.add(self," in source or "userContentController.addScriptMessageHandler(self," in source:
        sys.exit("Untracked L4 message registration")
    return source


def generate(folder):
    folder.mkdir(mode=0o700)
    for name, (before, after) in BINDINGS.items():
        source = (Path("Sources") / name).read_text()
        if source.count(before) != 1:
            sys.exit("Unexpected L4 host declaration: " + name)
        (folder / name).write_text(source.replace(before, after))
    # Bind only the process-environment reads used by the test fixtures.
    # Do not mutate environ under Foundation or WebKit's worker threads.
    for name in ("AppDelegate.swift", "Automation.swift", "AutomationCoordinator.swift"):
        source = (Path("Sources") / name).read_text()
        if "ProcessInfo.processInfo.environment" not in source:
            sys.exit("Missing L4 fixture bindings: " + name)
        if name == "AppDelegate.swift":
            source = bind_receivers(source)
        (folder / name).write_text(source.replace("ProcessInfo.processInfo.environment", "NativeBatch.environment"))


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
