// Synthesizes the CashSnap soundtrack: the music and every effect, from math alone. No samples, no downloads.
// The same code always writes the same sound. Run: npm run generate:audio (Node 22.18 or later).
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { beats, cues, duck, FPS, start } from "../src/timing.ts";

const SR = 48000;
const TAU = Math.PI * 2;
const project = join(dirname(fileURLToPath(import.meta.url)), "..");
const out = join(project, "public/audio");

// ---------------------------------------------------------------- Building blocks

const seconds = (frame) => frame / FPS;
const hz = (midi) => 440 * 2 ** ((midi - 69) / 12);
const db = (gain) => 20 * Math.log10(Math.max(gain, 1e-9));
const gainOf = (decibels) => 10 ** (decibels / 20);
const clamp01 = (x) => Math.min(1, Math.max(0, x));
/** 0 to 1 between two times, with soft ends. */
const smooth = (t, from, to) => {
  const x = clamp01((t - from) / (to - from));
  return x * x * (3 - 2 * x);
};
const random = (seed) => () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};

const stereo = (length) => {
  const n = Math.round(length * SR);
  return { l: new Float64Array(n), r: new Float64Array(n), n };
};
const mix = (into, from, gain = 1) => {
  for (let i = 0; i < Math.min(into.n, from.n); i++) {
    into.l[i] += from.l[i] * gain;
    into.r[i] += from.r[i] * gain;
  }
};
/** Adds a mono voice at `at` seconds. `pan` runs from -1 (left) to 1 (right). */
const voice = (bus, at, length, pan, sample) => {
  const first = Math.round(at * SR);
  const left = Math.cos(((pan + 1) * Math.PI) / 4) * Math.SQRT2;
  const right = Math.sin(((pan + 1) * Math.PI) / 4) * Math.SQRT2;
  const n = Math.round(length * SR);
  const fade = Math.max(0.005 * SR, n * 0.12);
  for (let i = 0; i < n; i++) {
    const at = first + i;
    if (at < 0) continue;
    if (at >= bus.n) break;
    // The end always fades, so no voice stops in a click.
    const s = sample(i / SR, i) * Math.min(1, (n - i) / fade);
    bus.l[at] += s * left;
    bus.r[at] += s * right;
  }
};

/** State-variable filter. Its cutoff can move on every sample without clicking. */
const svf = () => {
  let a = 0;
  let b = 0;
  return (x, cutoff, q = 0.707) => {
    const g = Math.tan((Math.PI * Math.min(cutoff, SR * 0.45)) / SR);
    const k = 1 / q;
    const v1 = (a + g * (x - b)) / (1 + g * (g + k));
    const v2 = b + g * v1;
    a = 2 * v1 - a;
    b = 2 * v2 - b;
    return { low: v2, band: v1 * k, high: x - k * v1 - v2 };
  };
};
const each = (bus, make) => {
  for (const side of [bus.l, bus.r]) {
    const step = make();
    for (let i = 0; i < bus.n; i++) side[i] = step(side[i], i / SR);
  }
  return bus;
};
const pinkNoise = (rand) => {
  let a = 0;
  let b = 0;
  let c = 0;
  return () => {
    const w = rand() * 2 - 1;
    a = 0.99765 * a + w * 0.099046;
    b = 0.963 * b + w * 0.2965164;
    c = 0.57 * c + w * 1.0526913;
    return (a + b + c + w * 0.1848) * 0.22;
  };
};
/** A sawtooth with its aliasing smoothed away. */
const saw = (frequency, phase) => {
  const step = frequency / SR;
  return () => {
    phase += step;
    if (phase >= 1) phase -= 1;
    let y = 2 * phase - 1;
    if (phase < step) y -= 2 * (phase / step) - (phase / step) ** 2 - 1;
    else if (phase > 1 - step) y -= ((phase - 1) / step) ** 2 + 2 * ((phase - 1) / step) + 1;
    return y;
  };
};

/** Eight damped delay lines that feed each other: a smooth, dark room. Returns the wet signal only. */
const reverb = (bus, { time = 1.8, damp = 4200, pre = 0.018, low = 180 } = {}) => {
  const lengths = [1423, 1637, 1811, 1987, 2251, 2473, 2719, 2939];
  const lines = lengths.map((n) => new Float64Array(n));
  const feedback = lengths.map((n) => 10 ** ((-3 * n) / SR / time));
  const smoothing = 1 - Math.exp((-TAU * damp) / SR);
  const held = new Float64Array(8);
  const tap = new Float64Array(8);
  const at = new Int32Array(8);
  const wet = { l: new Float64Array(bus.n), r: new Float64Array(bus.n), n: bus.n };
  const delay = Math.round(pre * SR);
  for (let i = 0; i < bus.n; i++) {
    let sum = 0;
    for (let k = 0; k < 8; k++) {
      held[k] += smoothing * (lines[k][at[k]] - held[k]);
      tap[k] = held[k];
      sum += tap[k];
    }
    const l = i >= delay ? bus.l[i - delay] : 0;
    const r = i >= delay ? bus.r[i - delay] : 0;
    for (let k = 0; k < 8; k++) {
      lines[k][at[k]] = (k % 2 ? r : l) * 0.5 + (tap[k] - sum / 4) * feedback[k];
      at[k] = (at[k] + 1) % lengths[k];
    }
    wet.l[i] = (tap[0] - tap[2] + tap[4] - tap[6]) * 0.6;
    wet.r[i] = (tap[1] - tap[3] + tap[5] - tap[7]) * 0.6;
  }
  return each(wet, () => {
    const f = svf();
    return (x) => f(x, low).high;
  });
};
/** Echoes that bounce from side to side and get darker. */
const pingPong = (bus, time, feedback, tone) => {
  const wet = { l: new Float64Array(bus.n), r: new Float64Array(bus.n), n: bus.n };
  const d = Math.round(time * SR);
  const a = svf();
  const b = svf();
  for (let i = d; i < bus.n; i++) {
    wet.l[i] = a((bus.l[i - d] + bus.r[i - d]) * 0.5 + wet.r[i - d] * feedback, tone).low;
    wet.r[i] = b(wet.l[i - d] * feedback, tone).low;
  }
  return wet;
};
/** Rounds peaks off gently and adds a little warmth. */
const warm = (bus, drive) => each(bus, () => (x) => Math.tanh(x * drive) / drive);

// ---------------------------------------------------------------- Measuring and mastering

/** Integrated loudness, as in ITU-R BS.1770: K-weighting, 400 ms blocks and both gates. */
const loudness = (bus) => {
  const weigh = (x) => {
    const y = new Float64Array(x.length);
    let [x1, x2, y1, y2, u1, u2] = [0, 0, 0, 0, 0, 0];
    for (let i = 0; i < x.length; i++) {
      const s = 1.53512485958697 * x[i] - 2.69169618940638 * x1 + 1.19839281085285 * x2 + 1.69065929318241 * y1 - 0.73248077421585 * y2;
      x2 = x1;
      x1 = x[i];
      const u = s - 2 * y1 + y2 + 1.99004745483398 * u1 - 0.99007225036621 * u2;
      y2 = y1;
      y1 = s;
      u2 = u1;
      u1 = u;
      y[i] = u * u;
    }
    return y;
  };
  const l = weigh(bus.l);
  const r = weigh(bus.r);
  const size = 0.4 * SR;
  const blocks = [];
  for (let from = 0; from + size <= bus.n; from += size / 4) {
    let sum = 0;
    for (let i = from; i < from + size; i++) sum += l[i] + r[i];
    blocks.push(sum / size);
  }
  const level = (list) => -0.691 + 10 * Math.log10(list.reduce((a, b) => a + b, 0) / list.length || 1e-12);
  const heard = blocks.filter((b) => level([b]) > -70);
  const gate = level(heard) - 10;
  return level(heard.filter((b) => level([b]) > gate));
};
/** The highest point between samples too, at four times the rate. */
const truePeak = (bus) => {
  const taps = [1, 2, 3].map((part) =>
    Array.from({ length: 16 }, (_, i) => {
      const x = i - 7 - part / 4;
      return (Math.sin(Math.PI * x) / (Math.PI * x)) * (0.5 + 0.5 * Math.cos((Math.PI * x) / 8.5));
    }),
  );
  let peak = 0;
  for (const side of [bus.l, bus.r])
    for (let i = 0; i < bus.n; i++) {
      peak = Math.max(peak, Math.abs(side[i]));
      if (Math.abs(side[i]) < peak * 0.6) continue;
      for (const tap of taps) {
        let y = 0;
        for (let k = 0; k < 16; k++) y += (side[i + k - 7] ?? 0) * tap[k];
        peak = Math.max(peak, Math.abs(y));
      }
    }
  return peak;
};
/** Looks 4 ms ahead and turns down smoothly before a peak arrives. */
const limit = (bus, ceiling) => {
  const ahead = Math.round(0.004 * SR);
  const need = new Float64Array(bus.n + ahead).fill(1);
  for (let i = 0; i < bus.n; i++) need[i] = Math.min(1, ceiling / Math.max(1e-9, Math.abs(bus.l[i]), Math.abs(bus.r[i])));
  const release = Math.exp(-1 / (0.09 * SR));
  const window = [];
  const lowest = new Float64Array(bus.n);
  for (let i = 0, head = 0; i < bus.n + ahead; i++) {
    while (window.length > head && need[window[window.length - 1]] >= need[i]) window.pop();
    window.push(i);
    if (window[head] < i - ahead) head++;
    if (i >= ahead) lowest[i - ahead] = need[window[head]];
  }
  let held = 1;
  let sum = ahead;
  const recent = new Float64Array(ahead).fill(1);
  for (let i = 0; i < bus.n; i++) {
    held = Math.min(lowest[i], 1 - (1 - held) * release);
    sum += held - recent[i % ahead];
    recent[i % ahead] = held;
    const g = Math.min(sum / ahead, need[i]);
    bus.l[i] *= g;
    bus.r[i] *= g;
  }
  return bus;
};
const scale = (bus, gain) => each(bus, () => (x) => x * gain);
const toPeak = (bus, decibels) => scale(bus, gainOf(decibels) / truePeak(bus));

const wav = (path, bus) => {
  const rand = random(1);
  const bytes = Buffer.alloc(44 + bus.n * 4);
  bytes.write("RIFF", 0);
  bytes.writeUInt32LE(36 + bus.n * 4, 4);
  bytes.write("WAVEfmt ", 8);
  bytes.writeUInt32LE(16, 16);
  bytes.writeUInt16LE(1, 20);
  bytes.writeUInt16LE(2, 22);
  bytes.writeUInt32LE(SR, 24);
  bytes.writeUInt32LE(SR * 4, 28);
  bytes.writeUInt16LE(4, 32);
  bytes.writeUInt16LE(16, 34);
  bytes.write("data", 36);
  bytes.writeUInt32LE(bus.n * 4, 40);
  for (let i = 0; i < bus.n; i++)
    [bus.l[i], bus.r[i]].forEach((x, side) => {
      // Dither keeps the long fades smooth in 16 bits. Silence stays silent.
      const y = x === 0 ? 0 : Math.round(x * 32767 + rand() - rand());
      bytes.writeInt16LE(Math.max(-32768, Math.min(32767, y)), 44 + i * 4 + side * 2);
    });
  writeFileSync(path, bytes);
};

// ---------------------------------------------------------------- Instruments

const kick = (bus, at, level) => {
  let phase = 0;
  voice(bus, at, 0.34, 0, (t) => {
    phase += (47 + 88 * Math.exp(-t / 0.028)) / SR;
    const body = Math.sin(TAU * phase) * Math.exp(-t / 0.1) * Math.min(1, t / 0.0015);
    return Math.tanh(body * 1.7) * 0.62 * level;
  });
};
/** Three tiny bursts a few milliseconds apart, like real fingers, over a soft rim. */
const snap = (bus, at, level, rand) => {
  const f = svf();
  const g = svf();
  const spread = [0, 0.009, 0.019].map((t) => t + rand() * 0.002);
  voice(bus, at - 0.012, 0.22, 0.08, (t) => {
    let burst = 0;
    spread.forEach((s, i) => {
      if (t >= s) burst += Math.exp(-(t - s) / (i === 2 ? 0.032 : 0.004)) * (i === 2 ? 1 : 0.55);
    });
    const noise = g(f((rand() * 2 - 1) * burst, 2300, 1.6).band, 6500).low;
    const rim = t > 0.012 ? Math.sin(TAU * 830 * t) * Math.exp(-(t - 0.012) / 0.011) * 0.18 : 0;
    return (noise + rim) * level;
  });
};
const shaker = (bus, at, level, pan, rand, decay = 0.026) => {
  const f = svf();
  const g = svf();
  voice(bus, at, decay * 6, pan, (t) => {
    const envelope = Math.min(1, t / 0.007) * Math.exp(-Math.max(0, t - 0.007) / decay);
    return g(f((rand() * 2 - 1) * envelope, 6200).high, 11500).low * level;
  });
};
/** An electric piano: a sine whose brightness fades quickly, with a small bell at the front. */
const rhodes = (bus, at, note, length, level, pan) => {
  const f = hz(note);
  const decay = 1.5 - (note - 57) * 0.02;
  voice(bus, at, length + 0.35, pan, (t) => {
    const hold = t < length ? 1 : Math.exp(-(t - length) / 0.09);
    const envelope = Math.min(1, t / 0.004) * Math.exp(-t / decay) * hold;
    const bright = 1.75 * level ** 0.5 * Math.exp(-t / 0.3) + 0.22;
    const tine = Math.sin(TAU * f * 7.0 * t) * Math.exp(-t / 0.05) * 0.13;
    const wobble = 1 + 0.07 * Math.sin(TAU * 4.6 * t + pan * 2);
    return (Math.sin(TAU * f * t + bright * Math.sin(TAU * f * 1.002 * t)) + 0.25 * Math.sin(TAU * f * 0.5 * t) + tine) * envelope * wobble * level * 0.2;
  });
};
const pluck = (bus, at, note, level, pan) => {
  const a = saw(hz(note), 0);
  const b = saw(hz(note) * 1.004, 0.37);
  const f = svf();
  voice(bus, at, 0.42, pan, (t) => {
    const envelope = Math.min(1, t / 0.002) * Math.exp(-t / 0.11);
    return f((a() + b()) * 0.5, 950 + 6200 * Math.exp(-t / 0.05), 0.9).low * envelope * level * 0.3;
  });
};
/** Glass: a few partials that ring for different times. */
const bell = (bus, at, note, length, level, pan, attack = 0.002) => {
  const f = hz(note);
  voice(bus, at, length, pan, (t) => {
    const ring = Math.sin(TAU * f * t) * Math.exp((-t * 4) / length) + 0.32 * Math.sin(TAU * f * 2.003 * t) * Math.exp((-t * 7) / length) + 0.1 * Math.sin(TAU * f * 3.01 * t) * Math.exp((-t * 14) / length);
    return ring * Math.min(1, t / attack) * level;
  });
};
/** A round bass. Its soft overtones keep it audible on a phone speaker. */
const bass = (bus, at, note, length, level) => {
  const f = hz(note);
  voice(bus, at, length + 0.08, 0, (t) => {
    const envelope = Math.min(1, t / 0.006) * (0.55 + 0.45 * Math.exp(-t / 0.2)) * (t < length ? 1 : Math.exp(-(t - length) / 0.02));
    return (Math.tanh(1.9 * Math.sin(TAU * f * t)) * 0.36 + Math.sin(TAU * 2 * f * t) * 0.13 * Math.exp(-t / 0.35)) * envelope * level;
  });
};
/** Slow detuned saws under a low-pass filter. `open` gives the cutoff over the whole song. */
const pad = (bus, from, to, notes, level, open, { attack = 0.25, release = 0.35 } = {}) => {
  notes.forEach((note, i) =>
    [-1, 1].forEach((side) => {
      const a = saw(hz(note) * (1 + side * 0.0028), (i * 0.31 + side * 0.17 + 1) % 1);
      const b = saw(hz(note) * (1 - side * 0.0011), (i * 0.53 + 0.2) % 1);
      const f = svf();
      const g = svf();
      voice(bus, from, to - from + release, side * 0.75, (t) => {
        const envelope = smooth(t, 0, attack) * (1 - smooth(t, to - from, to - from + release));
        const cutoff = open(from + t);
        return g(f((a() + b()) * 0.5, cutoff).low, cutoff * 1.4).low * envelope * level;
      });
    }),
  );
};

// ---------------------------------------------------------------- The music: 118 BPM in D major, 45 seconds

const compose = () => {
  const rand = random(118);
  const length = seconds(start.end);
  const beat = 60 / 118;
  const step = beat / 4;
  const bar = beat * 4;
  const drop = seconds(start.overview);
  const lift = seconds(start.sync);
  const end = seconds(start.outro);
  // Whole bars that fit before the lift and the end card. What is left over becomes the breath before each.
  const grooveBars = Math.floor((lift - drop - 0.4) / bar);
  const breath = drop + grooveBars * bar;
  const liftBars = Math.floor((end - lift) / bar);
  const tail = lift + liftBars * bar;

  const chords = {
    G: { root: 31, notes: [59, 62, 66, 69] }, // Gmaj9
    A: { root: 33, notes: [59, 61, 64, 69] }, // Aadd9
    Fm: { root: 30, notes: [57, 61, 64, 69] }, // F#m7
    Bm: { root: 35, notes: [57, 62, 66, 73] }, // Bm9
    D: { root: 26, notes: [57, 61, 64, 66, 69] }, // Dmaj9
  };
  // [sixteenth, note]: a small tune that answers itself every two bars.
  const tunes = {
    G: [[2, 78], [5, 81], [8, 76], [11, 74]],
    A: [[2, 76], [6, 73], [9, 71], [14, 69]],
    Fm: [[2, 76], [5, 81], [8, 73], [11, 76]],
    Bm: [[2, 78], [6, 74], [9, 73], [12, 69], [14, 71]],
  };
  const groove = ["G", "A", "Fm", "Bm"];
  const rise = ["G", "A", "Bm", "A"];

  const drums = stereo(length);
  const keys = stereo(length); // everything that dips under the kick
  const air = stereo(length); // everything that doesn't
  const room = stereo(length); // into the reverb
  const echo = stereo(length); // into the ping-pong delay
  const kicks = [];
  const hit = (at, level) => {
    kick(drums, at, level);
    kicks.push([at, level]);
  };

  // Hook: a dark pad opens slowly over a heartbeat that already keeps the song's tempo.
  const swell = (t) => 190 + 1500 * smooth(t, 0.2, drop) ** 2;
  pad(keys, 0, drop - 0.06, [47, 54, 57, 62, 66], 0.085, swell, { attack: 2.2, release: 0.05 });
  for (let k = 1; drop - k * 2 * beat > 0; k++) {
    const at = drop - k * 2 * beat;
    const level = 0.62 - k * 0.05;
    if (k === 1) continue; // one missing beat makes room for the riser
    kick(drums, at, level);
    kick(drums, at + beat * 0.55, level * 0.6);
  }
  bell(room, 1.55, 78, 2.6, 0.035, -0.4, 0.05);
  bell(room, 2.8, 81, 2.4, 0.035, 0.4, 0.05);

  /** Air that is sucked in and stops just before `to`. */
  const riser = (from, to, level, top) => {
    [-0.7, 0.7].forEach((pan) => {
      const noise = pinkNoise(rand);
      const f = svf();
      const span = to - from;
      voice(air, from, span, pan, (t) => {
        const x = t / span;
        return f(noise(), 350 + top * x ** 2.4, 1.1).band * x ** 3 * (1 - smooth(x, 0.965, 1)) * level;
      });
    });
  };
  riser(drop - 1.9, drop - 0.02, 0.5, 5200);
  riser(breath, lift - 0.02, 0.34, 6500);
  riser(tail, end - 0.02, 0.2, 4200);

  const bloom = (at, level) => {
    [-0.8, 0.8].forEach((pan) => {
      const f = svf();
      voice(room, at, 1.4, pan, (t) => f(rand() * 2 - 1, 5200).high * Math.exp(-t / 0.3) * Math.min(1, t / 0.004) * level);
    });
  };
  bloom(drop, 0.2);
  bloom(lift, 0.26);
  bloom(end, 0.1);

  const open = (t) => (t < lift ? 1100 + 900 * smooth(t, drop, breath) : 2600 + 4200 * smooth(t, lift, lift + 2.5));

  const playBar = (at, name, index, lifted) => {
    const { root, notes } = chords[name];
    const sixteenth = (n) => at + n * step + (n % 2 ? step * 0.07 : 0);
    // Every fourth bar the kick rests on the last beat, right where the video cuts to a new scene.
    const turn = !lifted && index % 4 === 3;
    [0, 4, 8, 12].forEach((n) => turn && n === 12 ? null : hit(at + n * step, n % 8 ? 0.78 : 0.92));
    if (turn) [13, 14, 15].forEach((n, k) => snap(drums, sixteenth(n), 0.45 + k * 0.25, rand));
    else if (index % 2) hit(sixteenth(14), 0.4);
    [4, 12].forEach((n) => {
      snap(drums, at + n * step, 1.75, rand);
      snap(room, at + n * step, 0.5, rand);
    });
    // The shaker joins in the second bar, so the drop stays clean.
    if (index > 0 || lifted)
      for (let n = 0; n < 16; n++) shaker(drums, sixteenth(n), (n % 4 === 2 ? 0.5 : n % 2 ? 0.2 : 0.3) * (0.88 + rand() * 0.24), n % 2 ? 0.45 : -0.3, rand);
    if (lifted || index >= 8) [2, 6, 10, 14].forEach((n) => shaker(drums, at + n * step, 0.34, 0, rand, 0.07));

    [[0, 5], [6, 2.6], [10, 4]].forEach(([n, held], k) =>
      notes.forEach((note, i) => {
        const when = sixteenth(n) + i * 0.006;
        const level = [0.95, 0.55, 0.7][k] * (0.93 + rand() * 0.14);
        const pan = -0.45 + (0.9 * i) / (notes.length - 1);
        rhodes(keys, when, note, held * step, level, pan);
        rhodes(room, when, note, held * step, level * 0.28, -pan);
      }),
    );
    [[0, 2.6], [3, 1.4], [6, 2.4], [10, 1.6], [13, 1.2]].forEach(([n, held], k) => bass(keys, sixteenth(n), root + (k === 4 ? 12 : 0), held * step, [1, 0.6, 0.85, 0.8, 0.5][k]));
    pad(keys, at, at + bar, notes, lifted ? 0.052 : 0.036, open);

    // The tune waits two bars, then plays.
    if (index > 1 || lifted)
      tunes[name].forEach(([n, note], k) => {
        const pan = k % 2 ? 0.35 : -0.35;
        pluck(keys, sixteenth(n), note, 1.15, pan);
        pluck(echo, sixteenth(n), note, 0.6, pan);
      });
    // From the fifth bar a quiet glass line answers the tune, busier from the ninth, so the groove keeps growing.
    if (!lifted && index >= 4)
      (index >= 8 ? [0, 3, 6, 10, 13] : [6, 13]).forEach((n, k) => {
        bell(air, sixteenth(n), notes[(k + 1) % notes.length] + 12, 0.45, 0.05, k % 2 ? 0.6 : -0.6);
        bell(room, sixteenth(n), notes[(k + 1) % notes.length] + 12, 0.7, 0.05, k % 2 ? -0.6 : 0.6);
      });
    // The lift: glass, an octave above everything.
    if (lifted)
      for (let n = 0; n < 16; n += 2) {
        const note = notes[(n / 2 + index) % notes.length] + (n % 8 === 6 ? 24 : 12);
        bell(air, sixteenth(n), note, 0.5, 0.075, Math.sin(n * 1.3) * 0.7);
        bell(room, sixteenth(n), note, 0.9, 0.09, -Math.sin(n * 1.3) * 0.7);
      }
  };
  for (let i = 0; i < grooveBars; i++) playBar(drop + i * bar, groove[i % 4], i, false);
  for (let i = 0; i < liftBars; i++) playBar(lift + i * bar, rise[i % 4], i, true);

  // The breath before the lift: one chord held, closing down with the filter below.
  chords.A.notes.forEach((note, i) => rhodes(keys, breath, note, 0.5, 0.7, -0.4 + i * 0.27));
  pad(keys, breath, lift - 0.04, chords.A.notes, 0.05, open, { attack: 0.02, release: 0.04 });

  // Before the end card the drums step back over the last beat and a half.
  hit(tail, 0.7);
  for (let n = 0; tail + n * step < end - 0.05; n++) shaker(drums, tail + n * step, 0.28 * (1 - n / 8), n % 2 ? 0.45 : -0.3, rand);
  chords.A.notes.forEach((note, i) => rhodes(keys, tail, note, end - tail - 0.05, 0.75, -0.4 + i * 0.27));
  pad(keys, tail, end - 0.03, chords.A.notes, 0.05, open, { attack: 0.05, release: 0.08 });
  bass(keys, tail, 33, end - tail - 0.06, 0.8);

  // End card: home to D major 9, left to ring.
  hit(end, 0.75);
  chords.D.notes.forEach((note, i) => {
    rhodes(keys, end + i * 0.018, note, 6.5, 1, -0.5 + i * 0.25);
    rhodes(room, end + i * 0.018, note, 5, 0.42, 0.5 - i * 0.25);
  });
  pad(keys, end, length - 0.6, [50, ...chords.D.notes], 0.062, (t) => 2600 - 1700 * smooth(t, end, length - 1), { attack: 0.06, release: 0.3 });
  {
    const f = hz(38);
    voice(keys, end, 7, 0, (t) => (Math.sin(TAU * f * t) * 0.24 + Math.sin(TAU * 2 * f * t) * 0.05) * Math.min(1, t / 0.01) * Math.exp(-t / 1.9));
  }
  [[3, 78], [6, 81], [10, 85], [16, 90]].forEach(([n, note], i) => {
    bell(air, end + n * step, note, 2.6, 0.036, i % 2 ? 0.4 : -0.4, 0.004);
    bell(room, end + n * step, note, 2.6, 0.06, i % 2 ? -0.4 : 0.4, 0.004);
  });

  // The keys breathe with the kick.
  const dip = new Float64Array(keys.n).fill(1);
  kicks.forEach(([at, level]) => {
    const first = Math.round(at * SR);
    for (let i = 0; i < 0.3 * SR && first + i < dip.length; i++) {
      const t = i / SR;
      dip[first + i] = Math.min(dip[first + i], 1 - 0.46 * level * Math.min(1, t / 0.004) * (1 - smooth(t, 0.03, 0.29)));
    }
  });
  for (let i = 0; i < keys.n; i++) {
    keys.l[i] *= dip[i];
    keys.r[i] *= dip[i];
  }

  const song = stereo(length);
  mix(song, keys);
  mix(song, air);
  const delayed = pingPong(echo, step * 3, 0.38, 2600);
  mix(song, delayed, 0.9);
  mix(room, delayed, 0.3);
  mix(song, reverb(room, { time: 2.3, damp: 4600 }), 0.95);

  // The breath: the whole band closes into a low-pass filter, then opens on the lift.
  each(song, () => {
    const f = svf();
    return (x, t) => {
      const closing = smooth(t, breath, lift - 0.08) * (t < lift ? 1 : 0);
      const cutoff = 18000 * (420 / 18000) ** closing;
      const low = f(x, cutoff).low;
      return closing > 0 ? low * (1 - 0.35 * closing) : x;
    };
  });
  mix(song, drums, 0.9);
  // The lift is a step up in level as well as in brightness.
  each(song, () => (x, t) => x * (t < end ? 0.88 + 0.12 * smooth(t, lift - 0.05, lift) : 1));
  each(song, () => {
    const f = svf();
    return (x) => f(x, 30).high;
  });
  warm(song, 1.15);

  // Silent by frame 1340.
  const quiet = seconds(start.end - 10);
  each(song, () => (x, t) => x * Math.cos((Math.PI / 2) * clamp01((t - (quiet - 3.4)) / 3.4)) ** 1.5 * (t < quiet ? 1 : 0));

  // Loud enough to carry, with room left for the effects on top.
  for (let pass = 0; pass < 4; pass++) {
    scale(song, gainOf(-16 - loudness(song)));
    limit(song, gainOf(-4.2));
  }
  return song;
};

// ---------------------------------------------------------------- The effects

/** Dry signal plus its own small room. */
const inRoom = (dry, amount, options) => {
  mix(dry, reverb(dry, options), amount);
  return dry;
};

const whoosh = (length, peak, low, high, q, seed) => {
  const bus = stereo(length);
  [-1, 1].forEach((side) => {
    const noise = pinkNoise(random(seed + side));
    const f = svf();
    const g = svf();
    voice(bus, 0, length, side * 0.8, (t) => {
      const envelope = t < peak ? Math.sin((Math.PI / 2) * (t / peak)) ** 2.4 : Math.cos((Math.PI / 2) * ((t - peak) / (length - peak))) ** 2.2;
      const cutoff = low * (high / low) ** (t < peak ? smooth(t, 0, peak) : 1 - 0.6 * smooth(t, peak, length));
      // It passes from left to right.
      const across = 0.75 + 0.25 * side * (smooth(t, 0, length) * 2 - 1);
      return g(f(noise(), cutoff, q).band, 9000).low * envelope * across;
    });
  });
  return bus;
};

const subReveal = () => {
  const bus = stereo(2.2);
  let phase = 0;
  voice(bus, 0, 1.7, 0, (t) => {
    phase += (43 + 34 * Math.exp(-t / 0.09)) / SR;
    const body = Math.sin(TAU * phase) * Math.min(1, t / 0.008) * Math.exp(-t / 0.42);
    return Math.tanh(body * 1.8) * 0.8 + Math.sin(TAU * phase * 3) * Math.exp(-t / 0.16) * 0.07;
  });
  [-0.8, 0.8].forEach((pan, i) => {
    const rand = random(40 + i);
    const f = svf();
    const g = svf();
    voice(bus, 0, 2.1, pan, (t) => g(f(rand() * 2 - 1, 900 + 3800 * Math.exp(-t / 0.35), 0.8).band, 7000).low * Math.min(1, t / 0.02) * Math.exp(-t / 0.34) * 0.11);
  });
  return inRoom(bus, 0.2, { time: 1.6, damp: 5000, low: 300 });
};

const uiPop = () => {
  const bus = stereo(0.32);
  let phase = 0;
  voice(bus, 0, 0.16, 0, (t) => {
    phase += (hz(86) * (1 + 0.35 * Math.exp(-t / 0.004))) / SR;
    const glass = Math.sin(TAU * phase) * Math.exp(-t / 0.026) + 0.24 * Math.sin(TAU * phase * 2.76) * Math.exp(-t / 0.009);
    const touch = Math.sin(TAU * 294 * t) * Math.exp(-t / 0.014) * 0.55;
    return (glass + touch) * Math.min(1, t / 0.0012);
  });
  return inRoom(bus, 0.13, { time: 0.35, damp: 6500, pre: 0.004, low: 500 });
};

const tick = (bus, at, level, pitch, pan) =>
  voice(bus, at, 0.045, pan, (t) => {
    const ring = Math.sin(TAU * 2350 * pitch * t) * Math.exp(-t / 0.0055) + 0.5 * Math.sin(TAU * 940 * pitch * t) * Math.exp(-t / 0.008);
    return ring * Math.min(1, t / 0.0006) * level;
  });
const uiTick = () => {
  const bus = stereo(0.18);
  tick(bus, 0, 1, 1, 0);
  return inRoom(bus, 0.1, { time: 0.25, damp: 7000, pre: 0.003, low: 600 });
};

/** One soft tick each time the crosshair crosses another 4% of the curve, so the sound moves as it does. */
const chartScrub = () => {
  const { scrub, path } = beats.charts;
  const ease = (t) => (t < 0.5 ? 4 * t ** 3 : 1 - 4 * (1 - t) ** 3);
  const where = (frame) => {
    const i = frame < scrub[1] ? 0 : frame < scrub[2] ? 1 : 2;
    return path[i] + (path[i + 1] - path[i]) * ease(clamp01((frame - scrub[i]) / (scrub[i + 1] - scrub[i])));
  };
  const span = seconds(scrub[3] - scrub[0]);
  const bus = stereo(span + 0.2);
  let mark = Math.floor(path[0] / 0.04);
  let last = -1;
  for (let i = 0; i < span * SR; i += 24) {
    const t = i / SR;
    const place = where(scrub[0] + t * FPS);
    const now = Math.floor(place / 0.04);
    if (now === mark) continue;
    mark = now;
    const gap = Math.min(1, (t - last) / 0.12);
    last = t;
    // Quick ticks are quieter, and the pitch follows the crosshair a little.
    tick(bus, t, 0.55 + 0.45 * gap, 0.9 + place * 0.2, place * 1.2 - 0.6);
  }
  each(bus, () => {
    const f = svf();
    return (x) => f(x, 5200).low;
  });
  return inRoom(bus, 0.08, { time: 0.25, damp: 5000, pre: 0.003, low: 600 });
};

const syncChime = () => {
  const bus = stereo(2.4);
  [[0, 81, 1.3, -0.25], [0.17, 86, 1.9, 0.25]].forEach(([at, note, length, pan]) => {
    bell(bus, at, note, length, 0.6, pan, 0.004);
    bell(bus, at, note - 12, length * 0.8, 0.34, -pan, 0.008);
    bell(bus, at + 0.004, note + 7, length * 0.5, 0.07, pan * 2, 0.006);
  });
  return inRoom(bus, 0.32, { time: 1.7, damp: 5200, low: 300 });
};

const outroShimmer = () => {
  const bus = stereo(3.4);
  const rand = random(9);
  const notes = [74, 78, 81, 85, 88, 90, 93, 97];
  for (let i = 0; i < 26; i++) {
    const x = i / 26;
    const note = notes[Math.min(7, Math.floor(x * 6 + rand() * 2.4))];
    bell(bus, x * 1.15 + rand() * 0.05, note, 1.5, 0.2 * Math.sin(Math.PI * (0.18 + x * 0.7)) * (0.7 + rand() * 0.5), rand() * 1.6 - 0.8, 0.02);
  }
  inRoom(bus, 0.5, { time: 2.2, damp: 7000, low: 400 });
  return each(bus, () => (x, t) => x * smooth(t, 0, 0.3) * (1 - smooth(t, 2.1, 3.35)));
};

// ---------------------------------------------------------------- Write everything

mkdirSync(join(out, "sfx"), { recursive: true });
const effects = {
  "sub-reveal": subReveal(),
  "whoosh-soft": whoosh(0.85, 0.27, 320, 1500, 0.9, 11),
  "whoosh-crisp": whoosh(0.6, 0.23, 700, 4200, 1.0, 21),
  "ui-pop": uiPop(),
  "ui-tick": uiTick(),
  "chart-scrub": chartScrub(),
  "wifi-sync-chime": syncChime(),
  "outro-shimmer": outroShimmer(),
};
for (const [name, bus] of Object.entries(effects)) {
  toPeak(bus, -6);
  wav(join(out, "sfx", `${name}.wav`), bus);
}

const music = compose();
const temporary = mkdtempSync(join(tmpdir(), "cashsnap-audio-"));
wav(join(temporary, "bgm.wav"), music);
execFileSync("npx", ["remotion", "ffmpeg", "-y", "-v", "error", "-i", join(temporary, "bgm.wav"), "-codec:a", "libmp3lame", "-b:a", "256k", join(out, "bgm-cashsnap.mp3")], { cwd: project, stdio: ["ignore", "ignore", "inherit"] });
if (process.argv.includes("--keep-wav")) wav(join(project, "out/bgm-cashsnap.wav"), music);
rmSync(temporary, { recursive: true });

// Put the mix together the way the video does, to catch clipping before a render.
const total = stereo(seconds(start.end));
mix(total, music);
for (let i = Math.round(seconds(duck.from) * SR); i < seconds(duck.from + duck.frames) * SR; i++) {
  total.l[i] *= duck.to;
  total.r[i] *= duck.to;
}
for (const { frame, clip, volume, rate = 1 } of cues) {
  const { l, r, n } = effects[clip];
  const first = Math.round(seconds(frame) * SR);
  for (let i = 0; i * rate < n - 1 && first + i < total.n; i++) {
    const at = Math.floor(i * rate);
    total.l[first + i] += l[at] * volume;
    total.r[first + i] += r[at] * volume;
  }
}

console.log("\nCue sheet\n");
for (const { frame, clip, rate = 1, label } of cues) console.log(`  ${String(frame).padStart(4)}  ${seconds(frame).toFixed(2).padStart(5)}s  ${clip.padEnd(16)} x${rate.toFixed(2)}  ${label}`);
console.log(`\n  Music alone   ${loudness(music).toFixed(1)} LUFS, true peak ${db(truePeak(music)).toFixed(1)} dBTP`);
console.log(`  Full mix      ${loudness(total).toFixed(1)} LUFS, true peak ${db(truePeak(total)).toFixed(1)} dBTP`);
if (db(truePeak(total)) > -1) {
  console.error("\nThe mix peaks above -1 dBTP. Lower a volume in src/timing.ts.");
  process.exit(1);
}
