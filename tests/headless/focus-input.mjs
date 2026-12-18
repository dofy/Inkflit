import assert from 'node:assert/strict';

// Check the hit target as well as the layout box. A footer overlay used to
// cover the buttons even though the form and its controls had nonzero sizes.
async function reach(page, id) {
  const element = page.locator('#' + id);
  const reachable = await element.evaluate(node => {
    node.scrollIntoView({ block: 'nearest', behavior: 'instant' });
    const r = node.getBoundingClientRect(), bounds = document.getElementById('note-page').getBoundingClientRect();
    return r.width > 0 && r.height > 0 && r.top >= bounds.top - 1 && r.bottom <= bounds.bottom + 1 &&
      r.left >= 0 && r.right <= innerWidth && node.scrollWidth <= node.clientWidth &&
      node.contains(document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2));
  });
  assert.ok(reachable, id + ' must be reachable');
  return element;
}

export async function checkFormInput(page) {
  for (const bar of ['header', 'footer']) {
    await page.locator(bar).hover();
    const awake = await page.locator(bar).evaluate(node => {
      document.activeElement.blur();
      document.documentElement.classList.add('writing');
      return node.matches(':hover') && getComputedStyle(node).opacity === '1';
    });
    assert.ok(awake, 'hover restores ' + bar);
  }
  for (const language of ['en', 'zh-Hans', 'zh-Hant', 'ja']) {
    for (const action of ['unlock', 'encrypt', 'decrypt']) {
      await page.evaluate(args => window.showProtectionCase(...args), [action, language]);
      const input = await reach(page, 'note-password');
      await input.focus();
      const double = action === 'encrypt';
      if (double) {
        await input.fill('sample');
        await page.keyboard.press('Tab');
        assert.ok(await page.locator('#confirm-password').evaluate(node => node === document.activeElement));
        await page.keyboard.type('different');
      }
      // Empty password or mismatched confirmation stays entirely in the UI.
      await page.keyboard.press('Enter');
      const invalid = page.locator('#note-password-form input[aria-invalid=true]');
      assert.ok(await invalid.evaluate(node => node === document.activeElement));
      assert.equal(await invalid.getAttribute('id'), double ? 'confirm-password' : 'note-password');
      const error = await reach(page, 'protection-error');
      assert.ok((await error.innerText()).length);
      const submit = await reach(page, 'protection-submit');
      await submit.click();
      assert.ok(await invalid.evaluate(node => node === document.activeElement));
      const cancel = page.locator('#protection-cancel');
      assert.equal(await cancel.isVisible(), action !== 'unlock');
      const width = await submit.evaluate(node => node.offsetWidth);
      if (action === 'unlock') {
        assert.equal(width, await submit.evaluate(node => node.parentNode.clientWidth));
        assert.ok(await page.locator('#note-page').evaluate(node => node.scrollHeight <= node.clientHeight));
      } else {
        await reach(page, 'protection-cancel');
        assert.equal(width, await cancel.evaluate(node => node.offsetWidth));
        await cancel.click();
        assert.equal(await page.locator('#note-password-form').isVisible(), action === 'decrypt');
      }
    }
  }
}
