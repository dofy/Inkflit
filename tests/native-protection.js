// L4 only. Advance just the pair sampled at 40% by the protection test.
// No document-wide animation flush (in particular, leave password shakes alone).
export function finishProtectionTurn(page, outgoing, enter, exit) {
  const slide = (node, animation, count) => {
    const effect = animation?.effect;
    if (!node || effect?.target !== node) return false;
    const timing = effect.getTiming();
    const frames = effect.getKeyframes();
    const animations = node.getAnimations();
    return timing.fill === 'both' && timing.duration === 280 &&
      frames.length === count && frames.every(frame => frame.transform) &&
      animations.length === 1 && animations[0] === animation;
  };
  const complete = enter?.onfinish;
  if (!slide(page, enter, 4) || !slide(outgoing, exit, 3) ||
      !outgoing.classList.contains('note-page-outgoing') ||
      outgoing.parentElement !== page.parentElement || typeof complete !== 'function') {
    throw Error('Unexpected page slide');
  }

  // fill:both keeps both effects attached at the end. A hidden document
  // may never dispatch finish events. Drive the original, identity-guarded
  // handler in page-slide.js, which alone cancels the effects and removes the clone.
  exit.finish();
  enter.finish();
  if (outgoing.isConnected) {
    // An inactive timeline can have no start time. Check the actual end
    // positions, independent of whether the browser reports "finished".
    for (const animation of [enter, exit]) {
      if (animation.currentTime !== animation.effect.getTiming().duration) throw Error('Incomplete page slide');
    }
    complete.call(enter);
  }
  if (outgoing.isConnected || enter.playState !== 'idle' || exit.playState !== 'idle') {
    throw Error('Page slide callback did not clean up');
  }
}
