"""Generate or check the per-site migration ledger against its immutable baseline."""
from collections import Counter
from difflib import SequenceMatcher
from pathlib import Path
import re
import subprocess
import sys

BASE = "0a25708913652d47810737614e108393c82de5a7"
TABLE = Path("docs/native-assertions.tsv")
SWIFT = re.compile(
    r"\b(?:fail|expect\w*|check(?:Editor|Layout|Navigation|Text|AppliedTheme|CommentCursor|Calculation|"
    r"CalculationResults|CursorColors|CursorReopen|PageNudge|PageScrollRoundTrip)?|"
    r"verify(?:FormatCommand)?|rejects|fatalError|assert|waitFor(?:JavaScript|Snippet|Preview|EditorFocus|NoteCount|Numbers|"
    r"WindowPinMode|CommandToast)?|errors\.push)\s*(?=\()|"
    r"\bawait (?:wait|[a-zA-Z]*[Ww]aitFor[A-Z]\w*)\s*(?=\()|"
    r"\bthrow (?:new )?(?:Error|NSError|Failure)(?=\()|fputs\(\"FAIL|return '(?!ok'|before\[)|"
    r"return false(?=;)|"
    r"\bdocument\.hasFocus\(\)(?= &&)|\bif app\.window\.isKeyWindow, value"
)
SHELL = re.compile(
    r"\bassert\b|\braise (?:RuntimeError|AssertionError)|\bsys\.exit\(|\bcheck=True\b|"
    r"\bthrow (?:new )?Error\(|\bexit\(1\)|\[\[ (?=\"\$\(cat )"
)
JS = re.compile(r"\bassert(?:\.\w+)?(?=\()|\bassert\.fail\b")
METHOD = re.compile(r"^    (?:@\w+ )?(?:(?:private|static) )*func (\w+)")
HELPERS = {"Sources/Settings.swift": (715, 821), "Sources/MCPSettings.swift": (65, 99),
           "Sources/SnippetSettings.swift": (363, 389)}
SPLIT = {
    # The L5 checks remain. Their background counterparts are additional checks.
    1939: "waitForJavaScript(condition) { [self] in",
    2026: "throw Error(`toast touches or covers undo: gap=",
    2349: "let focusCondition = \"document.hasFocus()\"",
    # The same shared failure branch, split across lines to redact protection output.
    3430: r'fputs("FAIL: \(message)\n", stderr)',
    3457: "let validWindow = app.window.isKeyWindow",
}


def git(*args):
    return subprocess.check_output(["git", *args], text=True)


def route(path, n):
    if path.endswith(".mjs"):
        return "L1", "keep-node"
    if path in ("tests/storage.swift", "tests/script-engine.swift"):
        return "L2", "keep-cli"
    if path == "tests/NativeCodeEditingTest.swift":
        for lo, hi, reason in [
            (13, 39, "backdrop"), (163, 319, "placement"), (320, 369, "cursor"),
            (370, 408, "real"), (409, 579, "regions"), (714, 714, "settings-focus"),
            (1853, 1862, "protection"), (1899, 1935, "shortcut"), (1939, 1939, "shortcut"),
            (2349, 2349, "vim-focus"),
            (3431, 3436, "appkit-key"), (3455, 3457, "vim-focus"),
        ]:
            if lo <= n <= hi:
                return "L5", "move-" + reason
    if path == "tests/NativeAttachmentTest.swift" and (n == 129 or 154 <= n <= 161 or 174 <= n <= 181):
        return "L5", "move-attachments"
    if path == "tests/NativeTextScriptTest.swift" and n == 75:
        return "L5", "move-scripts-capture"
    if path == "scripts/test-recovery.sh" and n == 46:
        return "L5", "move-system-quit"
    if path == "scripts/test-window-placement.sh":
        return "L5", "move-placement"
    if path == "scripts/test-toolbar-drag.sh":
        return "L5", "move-toolbar"
    return "L4", "keep-isolated"


def sites(path, lines):
    pattern = SHELL if path.endswith(".sh") else JS if path.endswith(".mjs") else SWIFT
    scene = Path(path).stem
    for n, line in enumerate(lines, 1):
        if line.lstrip().startswith(("//", "#")):
            continue
        method = METHOD.match(line)
        if method:
            scene = method[1]
        if path.endswith(".mjs") and line.lstrip().startswith("test("):
            scene = f"test@{n}"
        if path == "tests/NativeTextScriptTest.swift" and scene.startswith("run"):
            for start, group in [(159, "validation"), (172, "catalog"), (213, "bridge"),
                                 (231, "multi-edit"), (256, "stale"), (278, "diagnostics"),
                                 (294, "notification"), (316, "conflict"), (324, "marker"),
                                 (335, "timeout"), (338, "external"), (350, "protection"),
                                 (382, "delete"), (391, "move"), (404, "quit")]:
                if n >= start:
                    scene = "run-" + group
        if path == "scripts/test-native.sh" and n == 20:
            scene = "ATTACHMENT"
        if path in HELPERS:
            lo, hi = HELPERS[path]
            if lo <= n <= hi:
                for match in re.finditer(r"\breturn false\b|\breturn (?!true|false)", line):
                    yield n, match.start(), scene, "helper"
            continue
        if path.endswith(".sh") and "INKFLIT_" in line and "python3" in line:
            names = re.findall(r"INKFLIT_(\w+)_TEST=", line)
            if "INKFLIT_${scenario}_TEST" in line:
                scene = "AUTOSAVE+AUTOSAVE_STREAM"
            elif names:
                scene = names[-1]
        for match in pattern.finditer(line):
            if line[:match.start()].endswith(("func ", "function ")):
                continue
            if match.group() == "return false" and ("window.confirm" in line or "const blocked" in line):
                continue
            if path == "tests/script-engine.swift" and "throw Error" in match.group() and "if (" not in line:
                continue  # deliberately thrown fixture exception
            if path == "tests/NativeTextScriptTest.swift" and n == 209:
                continue  # the exception script is test input
            kind = match.group().strip().replace('fputs("FAIL', "failure")
            yield n, match.start(), scene, kind


# Explicit cross-file moves. Each run site supplies a binding deadline and
# a required success check. Batch rejects unchecked requests and missing
# completions, including a zero process exit before the requested scene.
# The settings helper now resolves a swatch, dispatches its real action and
# checks every card in the scroll document along with the existing controls.
SETTINGS = "Sources/Settings.swift"
MOVED = {
    ("tests/NativeAttachmentTest.swift", 498): [("tests/NativeAttachmentTest.swift", "throw Error(`selection probe theme=", "throw Error")],
    (SETTINGS, 728): [(SETTINGS, "guard let card = themeGrid.swatches.first(where: { $0.theme.id == id })", "return false")],
    (SETTINGS, 730): [(SETTINGS, "return card.accessibilityPerformPress()", "return")],
    (SETTINGS, 743): [(SETTINGS, "return fits(appearance + cards, on: .appearance)", "return")],
}


def move(script, lines, anchor, *tokens, path="scripts/native_scenarios.py"):
    if len(lines) != len(tokens):
        raise ValueError("incomplete scenario mapping")
    for n, token in zip(lines, tokens):
        MOVED.setdefault((f"scripts/test-{script}.sh", n), []).append((path, anchor, token))


for timeout_line, status_line, scene, seconds in [
    (41, 42, '"attachments"', 25), (56, 58, 'indent', 30),
    (87, 89, '"type-vim"', 35), (101, 103, '"files"', 20),
    (115, 117, '"comment"', 15), (139, 141, '"group"', 15),
    (159, 161, '"boundary"', 20), (174, 176, '"plain"', 20), (189, 191, 'scenario', 25),
    (207, 209, 'locale', 15), (219, 221, '"regenerate"', 30), (232, 234, '"guide-restart"', 15),
    (250, 252, '"collision"', 15), (265, 267, '"reading"', 20),
]:
    move("native", (timeout_line, status_line), f"batch.run({scene},", f"timeout={seconds}", "check=True")
move("native", [72, 74], "await run('typography', 15)", "15", "await", path="scripts/test-headless.mjs")
move("native", [130, 132], "await run('comments', 15)", "15", "await", path="scripts/test-headless.mjs")
move("native", [15], 'batch.run("scripts",', "check=True")
move("native", [16], "quit wrote a pending script", "sys.exit(")
move("native", [195], "final saved content differs after quit", "sys.exit(")
move("native", [239], "restart changed existing guide notes", "sys.exit(")
move("native", [273], 'batch.run("checklist",', "check=True")
move("automation", [154, 155], "batch.run(theme,", "timeout=20", "check=True")
move("command-palette", [12, 13], 'batch.run("history-"', "timeout=25", "check=True")
move("command-palette", [23], 'batch.run("order-"', "check=True")
move("command-palette", [38], "batch.run(size,", "check=True")
move("settings-appearance", [10, 11], "batch.run(name,", "timeout=20", "check=True")
move("recovery", [25, 26], 'batch.run("journal-"', "timeout=15", "check=True")
move("recovery", [45], "window not ready for system quit", "sys.exit(", path="scripts/native_batch.py")
move("recovery", [46, 46], "NSRunningApplication", "exit(1)", "check=True")
move("recovery", [47], "batch.run(mode,", "check=True")
move("recovery", [54], "assert bodies == ['external','bravo']", "assert")
move("recovery", [55], "assert records[0].stat()", "assert")
move("recovery", [56], "assert json.loads(records[0]", "assert")
move("recovery", [57], 'batch.run("quit-restart"', "check=True")
move("recovery", [59], "assert bodies == ['local-alpha','external']", "assert")


def next_unique(lines, anchor):
    match, = [(i, line) for i, line in enumerate(lines, 1) if anchor in line and not line.lstrip().startswith("#")]
    return match


def browser_sites():
    # Numeric first arguments are immutable source lines. Helpers forwarding
    # a variable site are bound at their callers. Runtime coverage is checked
    # independently in test-headless.mjs, including both motion settings.
    calls = re.compile(r"\b(?:check|step|nav|verify|nudge|cues|expectScroll)\(\s*(\d+)\s*,")
    result = {}
    for path in sorted(Path("tests/headless").glob("*.js")):
        source = path.read_text()
        for match in calls.finditer(source):
            n = int(match[1])
            if n in result:
                raise ValueError(f"duplicate browser site {n}")
            pos = match.start()
            result[n] = (str(path), source.count("\n", 0, pos) + 1, pos - source.rfind("\n", 0, pos) - 1)
    return result


def generate():
    browser = browser_sites()
    rows = ["source_id\ttarget\tscenario\tcheck\tlayer\tdecision"]
    old_ids, new_ids = set(), set()
    counts = Counter()
    scenes = Counter()
    paths = git("ls-tree", "-r", "--name-only", BASE, "tests", "scripts").splitlines()
    for path in sorted([p for p in paths if p.startswith("tests/") or
                        (p.startswith("scripts/test-") and p.endswith(".sh"))] + list(HELPERS)):
        before = git("show", BASE + ":" + path).splitlines()
        after = Path(path).read_text().splitlines()
        mapped = {}
        for i, j, count in SequenceMatcher(None, before, after, autojunk=False).get_matching_blocks():
            for offset in range(count):
                mapped[i + offset + 1] = j + offset + 1
        for n, col, scene, kind in sites(path, before):
            target_path = path
            dest, dest_col = mapped.get(n), col
            if path == "tests/NativeCodeEditingTest.swift" and n in browser:
                target_path, dest, dest_col = browser.pop(n)
            elif (path, n) in MOVED:
                choices = MOVED[path, n]
                index = 1 if len(choices) == 2 and kind == "check=True" else 0
                target_path, anchor, token = choices[index]
                dest, line = next_unique(Path(target_path).read_text().splitlines(), anchor)
                dest_col = line.index(token)
                if token.startswith(("timeout=", "check=")) and line[dest_col + len(token)] not in ",)":
                    raise ValueError(f"changed launcher check: {anchor}")
            elif path == "tests/NativeCodeEditingTest.swift" and n in SPLIT:
                marker = SPLIT[n]
                dest, = [i for i, line in enumerate(after, 1) if marker in line]
                dest_col = after[dest-1].index(marker)
            elif not dest:
                # Whitespace-only change or a test fixture dispatch moved under a gate.
                original = before[n-1].strip()
                if path.startswith("tests/Native"):
                    original = original.replace("ProcessInfo.processInfo.environment", "NativeBatch.environment")
                dest, = [i for i, line in enumerate(after, 1) if line.strip() == original]
                prefix = before[n-1][:col]
                if path.startswith("tests/Native"):
                    prefix = prefix.replace("ProcessInfo.processInfo.environment", "NativeBatch.environment")
                dest_col = len(after[dest-1]) - len(original) + len(prefix.lstrip())
            orig = f"{path}:{n}:{col+1}"
            target = f"{dest}:{dest_col+1}"
            if orig in old_ids or (target_path, target) in new_ids:
                raise ValueError(f"duplicate migration at {orig}")
            old_ids.add(orig)
            new_ids.add((target_path, target))
            if target_path != path:
                target = f"{target_path}:{target}"
            if target_path.startswith("tests/headless/") or target_path == "scripts/test-headless.mjs":
                layer, decision = "L3", "move-chromium"
            else:
                layer, decision = route(path, n)
            counts[layer] += 1
            scenes[path, scene, layer] += 1
            rows.append("\t".join([orig, target, scene, kind, layer, decision]))
    for (path, scene, layer), count in sorted(scenes.items()):
        print(path, scene, layer, count)
    print(f"{len(old_ids)} source sites, {len(new_ids)} unique targets", dict(sorted(counts.items())))
    if browser:
        raise ValueError(f"unmapped browser sites: {sorted(browser)}")
    if dict(counts) != {"L1": 855, "L2": 195, "L3": 162, "L4": 1058, "L5": 93} or len(old_ids) != 2363:
        raise ValueError("unexpected baseline count or layer")
    return "\n".join(rows) + "\n"


if __name__ == "__main__":
    ledger = generate()
    if sys.argv[1:] == ["--write"]:
        TABLE.write_text(ledger)
    elif sys.argv[1:] or ledger != TABLE.read_text():
        sys.exit("Migration ledger differs. Review the changed sites before regenerating.")
