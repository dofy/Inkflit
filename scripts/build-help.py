#!/usr/bin/env python3
"""Build the offline help page, Resources/Help.html, from help/.

help/template.html      page layout, styles and script
help/<language>.html    one file per language: a JSON label block and <section>s
help/shortcuts.json     the shortcut table, rendered into every language
help/commands.json      command keywords with labels from the app translations

All languages go into one self-contained page as <template data-lang> blocks;
the app opens it with ?lang=<language>. Run from the repository root.
"""
import html
import json
import re
from base64 import b64encode
from pathlib import Path
from struct import unpack_from

LANGUAGES = ['en', 'zh-Hans', 'zh-Hant', 'ja']
root = Path('help')
version = json.loads(Path('package.json').read_text())['version']


def keys(row):
    # "⌘1", "⌘9" with range: ⌘1–⌘9; otherwise alternatives: ⌘[ / ⌘]
    combos = [f'<kbd>{html.escape(key)}</kbd>' for key in row['keys']]
    return '–'.join(combos) if row.get('range') else ' / '.join(combos)


def shortcut_table(language, data):
    head = ''.join(f'<th>{html.escape(cell)}</th>' for cell in data['header'][language])
    body = []
    for group in data['groups']:
        body.append(f'<tr class="group"><td colspan="2">{html.escape(group["title"][language])}</td></tr>')
        body += [f'<tr><td>{keys(row)}</td><td>{html.escape(row[language])}</td></tr>' for row in group['rows']]
    return f'<table><thead><tr>{head}</tr></thead><tbody>{"".join(body)}</tbody></table>'


def command_table(language, data, translations):
    head = ''.join(f'<th scope="col">{html.escape(cell)}</th>' for cell in data['header'][language])
    body = []
    for group in data['groups']:
        title = html.escape(translations[group['title']][language])
        body.append(f'<tr class="group"><td colspan="2">{title}</td></tr>')
        for row in group['rows']:
            label = ' / '.join(translations[key][language] for key in row['labels'])
            command = html.escape(row['id'])
            keyword = html.escape(row['keyword'])
            body.append(f'<tr data-command="{command}"><td><code>{keyword}</code></td><td>{html.escape(label)}</td></tr>')
    rows = '\n'.join(body)
    return f'<table class="command-keywords"><thead><tr>{head}</tr></thead><tbody>\n{rows}\n</tbody></table>'


def section_ids(text):
    return re.findall(r'<section id="([^"]+)"', text)


def app_icon_url():
    """Embed the app icon at twice the 64 pt title size when available."""
    icon = Path('Resources/Inkflit.icns').read_bytes()
    signature, length = unpack_from('>4sI', icon)
    if signature != b'icns' or length != len(icon):
        raise ValueError('Invalid Inkflit.icns header')
    offset = 8
    images = {}
    while offset + 8 <= length:
        _, size = unpack_from('>4sI', icon, offset)
        if size < 8 or offset + size > length:
            raise ValueError('Invalid Inkflit.icns image size')
        png = icon[offset + 8:offset + size]
        if len(png) >= 24 and png.startswith(b'\x89PNG\r\n\x1a\n') and png[12:16] == b'IHDR':
            width, height = unpack_from('>II', png, 16)
            if width == height:
                images[width] = png
        offset += size
    if not images:
        raise ValueError('No PNG representation in Inkflit.icns')
    width = min(images, key=lambda size: (size < 128, abs(size - 128)))
    return 'data:image/png;base64,' + b64encode(images[width]).decode('ascii')


shortcuts = json.loads((root / 'shortcuts.json').read_text())
commands = json.loads((root / 'commands.json').read_text())
translations = json.loads(Path('Resources/Translations.json').read_text())
expected = None
blocks = []
for language in LANGUAGES:
    text = (root / f'{language}.html').read_text()
    labels = json.loads(re.search(r'<script type="application/json">(.*?)</script>', text, re.S).group(1))
    assert set(labels) == {'title', 'tagline', 'label', 'search', 'empty'}, f'{language}: label keys'
    ids = section_ids(text)
    expected = expected or ids
    assert ids == expected, f'{language}: sections {ids} differ from {expected}'
    for placeholder, table in {
        '%SHORTCUTS%': shortcut_table(language, shortcuts),
        '%COMMAND_KEYWORDS%': command_table(language, commands, translations),
    }.items():
        assert text.count(placeholder) == 1, f'{language}: needs one {placeholder} placeholder'
        text = text.replace(placeholder, table)
    blocks.append(f'<template data-lang="{language}">\n{text.strip()}\n</template>')

# The editor and offline help use identical CSS, including before JavaScript loads.
themes = json.loads(Path('Resources/EditorThemes.json').read_text())
rules = []
for i, theme in enumerate(themes):
    # Preview overrides the saved theme, including when previewing the default.
    selector = ':root' if i == 0 else (
        f':root[data-editor-theme="{theme["id"]}"]:not([data-preview-theme]),\n'
        f':root[data-preview-theme="{theme["id"]}"]'
    )
    declarations = [f'  color-scheme: only {theme["appearance"]};']
    for group in ('ui', 'syntax'):
        declarations.extend(f'  --{group}-{key}: {value};' for key, value in theme[group].items())
    for key in ('accent', 'bar'):
        color = theme['ui'][key]
        channels = ','.join(str(int(color[i:i+2], 16)) for i in (1, 3, 5))
        declarations.append(f'  --ui-{key}-rgb: {channels};')
    rules.append(selector + ' {\n' + '\n'.join(declarations) + '\n}')
palette_css = '\n\n'.join(rules) + '\n'
Path('web/palette.css').write_text(palette_css)

page = (root / 'template.html').read_text()
for placeholder, value in {
    '%APP_VERSION%': version,
    '%APP_ICON%': app_icon_url(),
    '%UI_THEME_STYLES%': palette_css,
    '%LANGUAGES%': '\n'.join(blocks),
}.items():
    assert placeholder in page, f'missing {placeholder}'
    page = page.replace(placeholder, value)
assert not re.search(r'%(SHORTCUTS|COMMAND_KEYWORDS)%', page), 'unfilled help table'
Path('Resources/Help.html').write_text(page)
