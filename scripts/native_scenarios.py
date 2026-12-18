"""Fixture plans for the guarded L4 queue and explicitly selected L5 cases."""
import base64
import json
from pathlib import Path
import subprocess
import sys
import time

from native_batch import Batch


def store(root, bodies, *, files=False, dated=False):
    root.mkdir(parents=True)
    if files:
        for folder in ("backups", "trash", "notes"):
            (root / folder).mkdir()
    notes = []
    for n, (key, text) in enumerate(bodies.items(), 1):
        note = dict(id=key, updated="2026-01-01" if dated else str(n))
        if files:
            stem = base64.urlsafe_b64encode(key.encode()).decode().rstrip("=")
            (root / "notes" / (stem + ".md")).write_text(text, encoding="utf8")
        else:
            note["content"] = text
        notes.append(note)
    data = root / ("index.json" if files else "notes.json")
    payload = dict(notes=notes, selected=notes[0]["id"])
    if files:
        payload["version"] = 1
    data.write_text(json.dumps(payload), encoding="utf8")
    return data


def text_scripts(batch):
    root = batch.root / "text-tools"
    data = store(root / "source", {"a": "😀abc", "b": "second"}, files=True)
    batch.run("scripts", data, timeout=50, check=True, files=True, quit=True,
              TEST_UI_LANGUAGE="en", TEXT_SCRIPTS_TEST=1)
    if (root / "moved/notes/YQ.md").read_text() != "original":
        sys.exit("FAIL: quit wrote a pending script")
    print("PASS quit cancels pending script without writeback")


def editor(batch, selection):
    root = batch.root
    if selection == "--text-scripts":
        return text_scripts(batch)
    if selection == "--focus-probe":
        data = store(root / "probe", {"probe": ""})
        return batch.run("probe", data, timeout=15, check=True, FOCUS_PROBE=1, end=True)
    data = store(root / "attachments", {"test": "First line\nDrop here", "picker": ""}, files=True, dated=True)
    batch.run("attachments", data, timeout=25, check=True, files=True, ATTACHMENT_TEST=1,
              VIM_CLIPBOARD_TEST=int(selection == "--vim-clipboard"), end=bool(selection))
    if selection:
        return

    code = ":::inkflit code json\n\n:::end"
    opened = ":::inkflit code json\n{}\n:::end"
    for indent in ("spaces2", "spaces4", "tabs"):
        data = store(root / indent, {
            "test": code, "pairs": code, "plain": "", "gap": "// comment\n\n" + opened,
            "open": opened, "checklist": ":::inkflit list\nroot\n  parent\napple\n[x] done\n- [ ] task\n:::end"
        }, dated=True)
        batch.run(indent, data, timeout=30, check=True, NATIVE_TEST=1, NATIVE_INDENT=indent)

    def single(name, content):
        return store(root / name, {"test": content}, dated=True)

    headings = "// body note\n# One\n## Two\n### Three\n#### Four\n##### Five\n###### Six"
    content = headings + "\n:::inkflit list\n// list note\nList item\n:::end\n-\n:::inkflit code js\n// code note\n# code heading\n:::end"
    batch.run("type", single("type", content), timeout=15, check=True, TYPOGRAPHY_TEST=1)
    batch.run("type-vim", single("type-vim", headings), timeout=35, check=True, TYPOGRAPHY_VIM_TEST=1)
    data = store(root / "files", {"first": "first", "second": "second"}, files=True)
    batch.run("files", data, timeout=20, check=True, files=True)
    batch.run("comment", single("comment", "// body note"), timeout=15, check=True, COMMENT_VIM_TEST=1)
    comments = ("// first\n// second\n// third\n:::inkflit code js\n// code comment\nconst x = 3;\n"
                ":::end\n// after code\n// next\n:::inkflit list\n// inside list\napple\n:::end\n// after list")
    batch.run("layout", single("layout", comments), timeout=15, check=True, COMMENT_LAYOUT_TEST=1)
    batch.run("group", single("group", comments), timeout=15, check=True, COMMENT_GROUP_VIM_TEST=1)
    data = store(root / "boundary", {
        "nav": ":::inkflit sum\n12\n\n:::end\nplain", "enter": ":::inkflit sum\n12\n:::end",
        "empty": ":::inkflit code js\n:::end", "literal": "code js\n[x] literal",
    })
    batch.run("boundary", data, timeout=20, check=True, BLOCK_BOUNDARY_TEST=1)
    data = store(root / "plain", {"feature": ":::inkflit sum\n12\n:::end", "plain": ""})
    batch.run("plain", data, timeout=20, check=True, PLAIN_TEXT_TEST=1)
    stream_data = autosave(batch, stream=True)

    def onboarding(name):
        folder = root / ("onboarding-" + name)
        folder.mkdir()
        return folder / "index.json"

    for locale in ("en-US", "zh-CN", "zh-TW", "ja-JP", "fr-FR"):
        batch.run(locale, onboarding(locale), timeout=15, check=True, files=True,
                  ONBOARDING_TEST=1, ONBOARDING_LOCALE_ONLY=1, TEST_SYSTEM_LANGUAGE=locale)
    batch.run("regenerate", onboarding("regenerate"), timeout=30, check=True, files=True,
              ONBOARDING_TEST=1, TEST_SYSTEM_LANGUAGE="ja-JP", TEST_UI_LANGUAGE="en")
    data = onboarding("collision")
    (data.parent / "notes").mkdir()
    (data.parent / "notes/existing.md").write_text("existing data")
    batch.run("collision", data, timeout=15, check=True, files=True,
              ONBOARDING_TEST=1, ONBOARDING_COLLISION_TEST=1)
    data = store(root / "reading", {
        "first": '# Title\nShortcut ⌘[ / ⌘]\n**粗體** and [link](https://example.com)\n:::inkflit code json\n{"name":"value","enabled":true}\n:::end',
        "second": "second", "third": "third",
    })
    batch.run("reading", data, timeout=20, check=True, READING_NAV_TEST=1)
    data = store(root / "checklist", {"checklist": "list: Today\n\n[ ] First item\n  Child item\nLast item"})
    batch.run("checklist", data, timeout=30, check=True, CHECKLIST_PREFIX_TEST=1)
    data = root / "onboarding-en-US/index.json"

    def ids():
        return [note["id"] for note in json.loads(data.read_text())["notes"]]

    original = ids()
    text_scripts(batch)  # Actual termination and post-exit readback.
    verify_autosave(stream_data, True)  # Repeat after the actual exit.
    batch.run("guide-restart", data, timeout=15, check=True, files=True, ONBOARDING_TEST=1,
              ONBOARDING_LOCALE_ONLY=1, TEST_SYSTEM_LANGUAGE="ja-JP", TEST_EXPECT_LANGUAGE="en")
    if ids() != original:
        sys.exit("FAIL: restart changed existing guide notes")
    print("PASS restart preserves existing note IDs and language")
    autosave(batch, stream=False)


def autosave(batch, stream):
    scenario = "AUTOSAVE_STREAM" if stream else "AUTOSAVE"
    data = store(batch.root / scenario, {"first": "one", "second": "two"}, files=True)
    batch.run(scenario, data, timeout=25, check=True, files=True, quit=not stream,
              **{scenario + "_TEST": 1})
    verify_autosave(data, stream)
    return data


def verify_autosave(data, stream):
    first, second = [(data.parent / "notes" / name).read_text() for name in ("Zmlyc3Q.md", "c2Vjb25k.md")]
    expected = ("x" * 15 + "one", "two") if stream else ("abcdone", "xyztwo")
    if (first, second) != expected:
        sys.exit("FAIL: final saved content differs after quit")
    print("PASS final saved content after", data.parent.name)


def recovery(batch, selection):
    root = batch.root / "recovery"
    journal = root / "store"
    (journal / "notes").mkdir(parents=True)

    def index(updated):
        return json.dumps(dict(version=1, notes=[dict(id="test", updated=updated)], selected="test")).encode()

    (journal / "index.json").write_bytes(index("external"))
    (journal / "notes/dGVzdA.md").write_text("current external body")
    record = journal / ".inkflit-save.json"
    record.touch(mode=0o600)
    record.write_text(json.dumps(dict(beforeIndex=base64.b64encode(index("1")).decode(),
                                      afterIndex=base64.b64encode(index("2")).decode(),
                                      bodies=[dict(id="test", before="old", after="new")], deletions=[], date=0)))

    def conflict(first):
        batch.run("journal-" + str(first), journal / "index.json", timeout=15, check=True, files=True,
                  RECOVERY_CONFLICT_TEST=1, RECOVERY_FIRST_LAUNCH=first)

    def consistency(mode):
        folder = root / mode
        data = store(folder, {"a": "alpha", "b": "bravo"}, files=True)
        if batch.interactive == "system-quit":
            system_quit(batch, data)
        else:
            batch.run(mode, data, timeout=20, check=True, files=True,
                      quit=mode.startswith("quit"), CONSISTENCY_TEST=mode)
        if mode.startswith("quit"):
            records = list(folder.glob("inkflit-save-conflict-*.json"))
            bodies = [(folder / "notes" / file).read_text() for file in ("YQ.md", "Yg.md")]
            if mode == "quit":
                assert bodies == ['external','bravo'] and len(records) == 1
                assert records[0].stat().st_mode & 0o777 == 0o600
                assert json.loads(records[0].read_text())['bodies'][0]['after'] == 'local-alpha'
                batch.run("quit-restart", data, timeout=15, check=True, files=True,
                          fresh=False, CONSISTENCY_TEST="restart")
            else:
                assert bodies == ['local-alpha','external'] and not records
            print("PASS", mode, "saved both versions")

    if not batch.interactive:
        conflict(1)
        consistency("reopen")
        consistency("quit")
        conflict(0)
        consistency("rebuild")
        consistency("palettes")
    consistency("quit-merge")


def system_quit(batch, data):
    env = dict(batch.base, INKFLIT_ISOLATED_TEST="1", INKFLIT_FILE_STORAGE_TEST="1",
               INKFLIT_DATA_PATH=str(data), INKFLIT_CONSISTENCY_TEST="quit-merge")
    app = subprocess.Popen(batch.command, env=env)
    try:
        for _ in range(200):
            if (data.parent / "ready-to-quit").exists():
                break
            time.sleep(.05)
        else:
            sys.exit("FAIL: window not ready for system quit")
        subprocess.run(['swift', '-e', 'import AppKit; guard let app = NSRunningApplication(processIdentifier: ' + str(app.pid) + '), app.terminate() else { exit(1) }'], check=True, timeout=30)
        if app.wait(timeout=20):
            sys.exit("FAIL: system quit")
    finally:
        if app.poll() is None:
            app.kill()
            app.wait()


def commands(batch, selection):
    root = batch.root
    if selection != "--protection":
        data = store(root / "history", {"first": "initial"})
        for restart in (0, 1):
            batch.run("history-" + str(restart), data, timeout=25, check=True, COMMAND_TEST=1,
                      TEST_UI_LANGUAGE=batch.base.get("INKFLIT_TEST_UI_LANGUAGE") or "en",
                      COMMAND_HISTORY_RESTART_TEST=restart, fresh=not restart, end=not restart)
        if batch.interactive == "shortcut":
            return
        data = store(root / "note-order", {"first": "initial"}, files=True)
        for stage in ("edit", "restart"):
            batch.run("order-" + stage, data, timeout=25, check=True, COMMAND_TEST=1,
                      TEST_UI_LANGUAGE="en", files=True, NOTE_ORDER_TEST=stage, quit=stage == "edit")
    for size in ("default", "compact"):
        if size == "compact" and batch.interactive:
            subprocess.run(["defaults", "write", batch.base["INKFLIT_TEST_BUNDLE"], "windowSize",
                            "-dict", "width", "-float", "300", "height", "-float", "280"], check=True)
        data = store(root / size, {"first": "initial"}, files=True)
        batch.run(size, data, timeout=25, check=True, PROTECTION_TEST=1, TEST_UI_LANGUAGE="en",
                  files=True, SCENE_SIZE=size, end=size == "compact")


def settings(batch, selection):
    def run(name, data, **flags):
        batch.run(name, data, timeout=20, check=True, **flags)

    data = store(batch.root / "theme", {"test": "sample"})
    # The launcher seeded legacy defaults for the very first scene.
    run("theme", data, SETTINGS_ACCENT_TEST=1, fresh=False, end=True)
    run("theme-restart", data, SETTINGS_ACCENT_TEST=1, TEST_THEME_RESTART=1, fresh=False)
    for restart in (0, 1):
        name = "numbers-" + str(restart)
        data = store(batch.root / name, {
            "numbers": "intro\n:::inkflit code js\nfirst()\n\nsecond()\nthird()\n:::end\nplain text\n"
                       "```js\nfenced()\nend()\n```\n:::inkflit math\n1+2=\n:::end",
            "whole-code": "code js\none()\ntwo()\nthree()",
        })
        run(name, data, CODE_LINE_NUMBERS_TEST=1, TEST_NUMBER_PREFS_RESTART=restart,
            fresh=not restart, end=True)


def automation_ui(batch, selection):
    for theme, language in [("github-light", "en"), ("github-dark", "zh-Hant")]:
        data = store(batch.root / theme, {"first": "Alpha 中文", "second": "Beta note"}, files=True)
        batch.run(theme, data, timeout=20, check=True, files=True, AUTOMATION_TEST=1, AUTOMATION_UI_TEST=1,
                  TEST_UI_LANGUAGE=language, SCENE_THEME=theme, end=language == "zh-Hant",
                  SEARCH_CAPTURE=batch.root / ("search-" + theme + ".png"),
                  SOCKET_PATH=batch.root / ("ui-" + theme + ".sock"))
        print("PASS native search and scheme:", theme, language)


def native(batch, selection):
    editor(batch, selection)
    if not selection:
        recovery(batch, "")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("native checks require assertions")
    entry, binary, root, selection = sys.argv[1:]
    plans = {"editor": native, "recovery": recovery, "commands": commands,
             "settings": settings, "automation": automation_ui}
    with Batch(binary, root) as batch:
        plans[entry](batch, selection)
