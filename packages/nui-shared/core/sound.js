// Korte UI-lyde med WebAudio (ingen lydfiler, nui-modulplan 5.1). Lydstyrken kommer fra enhedens tilstand.

let ctx = null;

/** @param {number} volume 0-100 */
export function beep(volume, freq = 880, dur = 0.07) {
  if (!volume) return;
  try {
    ctx = ctx ?? new AudioContext();
    const o = ctx.createOscillator();
    const g = ctx.createGain();
    o.frequency.value = freq;
    o.type = "square";
    g.gain.value = Math.min(1, volume / 100) * 0.15;
    o.connect(g).connect(ctx.destination);
    o.start();
    o.stop(ctx.currentTime + dur);
  } catch {
    // Ingen lyd i miljøet (fx test). Det er ikke en fejl.
  }
}

/** Tænd- og slukkelyd fra V0.10 (stigende og faldende tonerække). */
export function powerSound(volume, on) {
  const f = on ? [523, 659, 784, 1047] : [784, 659, 523, 392];
  f.forEach((x, i) => setTimeout(() => beep(volume, x, on ? 0.09 : 0.08), i * (on ? 110 : 95)));
}
