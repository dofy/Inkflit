import assert from 'node:assert/strict';

// Only Playwright's isolated page receives pointer events.
export async function dragNote(page) {
  const first = page.locator('.search-result[data-id=first]');
  const second = page.locator('.search-result[data-id=second]');
  const target = await first.boundingBox();
  const start = await second.boundingBox();
  await page.mouse.move(start.x + 30, start.y + 12);
  await page.mouse.down();
  try {
    await page.mouse.move(target.x + 30, target.y + 27);
    assert.equal(await first.getAttribute('data-drop'), 'before');
    const shadow = await first.evaluate(row => getComputedStyle(row).boxShadow);
    assert.match(shadow, /2\.5px.* 2px /, 'selection and insertion indicators coexist');
  } finally {
    await page.mouse.up();
  }
  assert.equal(await page.evaluate(() => JSON.parse(window.exportNotesJSON()).notes[0].id), 'second');
  assert.equal(await page.locator('[data-drop]').count(), 0);
}
