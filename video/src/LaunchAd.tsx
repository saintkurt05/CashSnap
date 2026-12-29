import React, { useLayoutEffect, useRef } from "react";
import { Audio } from "@remotion/media";
import { AbsoluteFill, Easing, random, Sequence, staticFile, useCurrentFrame, useVideoConfig } from "remotion";
import { phoneCurve } from "./curves";
import { MacBook } from "./devices/MacBook";
import { Phone } from "./devices/Phone";
import { screens } from "./screens";
import { color, font } from "./theme";
import { AppIcon } from "./ui";

// The launch-film ad (1080 × 1920, 60 fps): light streaks, then the camera flies through the app's own screens.
// Screens are redrawn here from the app's dark mode so close-ups stay sharp. Every amount is invented.
// Everything is a function of the time in seconds. What must be read stays inside x 90-960, y 230-1480.

export const LAUNCH_FPS = 60;
export const BEAT = 60 / 112;
const BAR = BEAT * 4;
const END = 13 * BAR;
export const launchDuration = Math.round(END * LAUNCH_FPS);

/** Scene starts, all on bars. */
const T = { type: 2 * BAR, rows: 4 * BAR, home: 6 * BAR, chart: 8 * BAR, desk: 9 * BAR, logo: 11 * BAR };

// ---------------------------------------------------------------- Motion

type Ease = (x: number) => number;
type Key = [time: number, value: number, ease?: Ease];
const inOut = Easing.bezier(0.7, 0, 0.16, 1);
const out = Easing.bezier(0.16, 1, 0.3, 1);
const into = Easing.in(Easing.cubic);
const drift = Easing.bezier(0.3, 0.2, 0.7, 0.9);

/** Keyframes. Each ease shapes the way into its own key. */
const kf = (t: number, keys: Key[]) => {
  if (t <= keys[0][0]) return keys[0][1];
  for (let i = 1; i < keys.length; i++) {
    const [t1, v1, ease = inOut] = keys[i];
    const [t0, v0] = keys[i - 1];
    if (t < t1) return v0 + (v1 - v0) * ease((t - t0) / (t1 - t0));
  }
  return keys[keys.length - 1][1];
};
const ramp = (t: number, from: number, seconds: number, ease: Ease = out) => kf(t, [[from, 0], [from + seconds, 1, ease]]);
const useTime = () => useCurrentFrame() / useVideoConfig().fps;

// ---------------------------------------------------------------- The camera

/** Where the camera looks (a point on the plane), how close it is, and how the plane leans. */
type Shot = { x: number; y: number; z: number; rx: number; ry: number; rz: number };
type ShotKey = [time: number, shot: Shot, ease?: Ease];
const AXES = ["x", "y", "z", "rx", "ry", "rz"] as const;
const shotAt = (t: number, keys: ShotKey[]): Shot =>
  Object.fromEntries(AXES.map((axis) => [axis, kf(t, keys.map(([time, shot, ease]): Key => [time, shot[axis], ease]))])) as Shot;

/** A plane in 3D. Fast moves smear in the direction they travel, like a real shutter. */
const Plane: React.FC<{ id: string; keys: ShotKey[]; width: number; height: number; children: React.ReactNode }> = ({ id, keys, width, height, children }) => {
  const t = useTime();
  const s = shotAt(t, keys);
  const step = 1 / 120;
  const a = shotAt(t - step, keys), b = shotAt(t + step, keys);
  const zoom = Math.abs(b.z - a.z) * 520;
  const smearX = Math.min(46, Math.abs(b.x - a.x) * s.z * 0.34 + zoom * 0.3 + Math.abs(b.ry - a.ry) * 2);
  const smearY = Math.min(46, Math.abs(b.y - a.y) * s.z * 0.34 + zoom * 0.3 + Math.abs(b.rx - a.rx) * 2);
  const moving = smearX > 0.7 || smearY > 0.7;
  return (
    <AbsoluteFill style={{ filter: moving ? `url(#smear-${id})` : undefined }}>
      <svg width={0} height={0} style={{ position: "absolute" }}>
        <filter id={`smear-${id}`} x="-10%" y="-10%" width="120%" height="120%" colorInterpolationFilters="sRGB">
          <feGaussianBlur stdDeviation={`${smearX} ${smearY}`} />
        </filter>
      </svg>
      <AbsoluteFill style={{ perspective: 2200 }}>
        <div style={{ position: "absolute", left: 540 - s.x, top: 960 - s.y, width, height, transformOrigin: `${s.x}px ${s.y}px`, transform: `scale(${s.z}) rotateX(${s.rx}deg) rotateY(${s.ry}deg) rotateZ(${s.rz}deg)` }}>{children}</div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------- Silk ribbons of light

type Ribbon = { y: number; amp: number; phase: number; width: number; lean: number; speed: number; glow: number };
const RIBBONS: Ribbon[] = [
  { y: 1560, amp: 170, phase: 0.2, width: 520, lean: -0.42, speed: 0.55, glow: 1 },
  { y: 1740, amp: 120, phase: 2.1, width: 420, lean: -0.2, speed: -0.4, glow: 0.8 },
  { y: 250, amp: 150, phase: 3.6, width: 440, lean: -0.36, speed: 0.45, glow: 0.7 },
  { y: 90, amp: 90, phase: 5, width: 320, lean: -0.15, speed: -0.5, glow: 0.55 },
];

/** Fine strands between two moving curves. Where they bunch up, the fold catches the light. `open` pushes them off the centre. */
const Silk: React.FC<{ open: number; light: number }> = ({ open, light }) => {
  const ref = useRef<HTMLCanvasElement>(null);
  const t = useTime();
  useLayoutEffect(() => {
    const ctx = ref.current?.getContext("2d");
    if (!ctx) return;
    ctx.clearRect(0, 0, 1080, 1920);
    ctx.globalCompositeOperation = "lighter";
    for (const r of RIBBONS) {
      const base = 960 + (r.y - 960) * open;
      for (let i = 0; i < 170; i++) {
        const k = i / 169;
        const fold = Math.pow(Math.sin(k * Math.PI * 1.7 + r.phase + t * r.speed), 2);
        ctx.strokeStyle = `rgba(${176 + fold * 60},${194 + fold * 46},${232 + fold * 23},${(0.028 + 0.17 * Math.pow(fold, 3)) * r.glow * light})`;
        ctx.lineWidth = 1.6 + fold * 2.2;
        ctx.beginPath();
        for (let x = -40; x <= 1120; x += 40) {
          const u = x / 1080;
          const pinch = 0.16 + 0.84 * Math.pow(Math.sin(u * 2.4 + r.phase + t * r.speed * 0.5), 2);
          const y = base + (x - 540) * r.lean + Math.sin(u * 3.4 + r.phase + t * r.speed) * r.amp + (k - 0.5) * r.width * pinch + Math.sin(u * 6 + k * 3 + t * r.speed) * 16;
          if (x === -40) ctx.moveTo(x, y);
          else ctx.lineTo(x, y);
        }
        ctx.stroke();
      }
    }
  });
  return (
    <AbsoluteFill>
      <canvas ref={ref} width={1080} height={1920} style={{ position: "absolute", filter: "blur(0.6px)" }} />
      <AbsoluteFill style={{ background: "radial-gradient(ellipse 60% 26% at 50% 47%, rgba(4,5,9,0.92) 30%, transparent 100%)" }} />
    </AbsoluteFill>
  );
};

/** A horizontal flash of light that hides a cut. */
const Streak: React.FC<{ at: number; y?: number; power?: number }> = ({ at, y = 900, power = 1 }) => {
  const t = useTime();
  if (t < at - 0.16 || t > at + 0.75) return null;
  const p = kf(t, [[at - 0.16, 0], [at, 1, into], [at + 0.75, 0, Easing.out(Easing.quad)]]) * power;
  const thin = kf(t, [[at - 0.16, 0.25], [at, 1, into], [at + 0.75, 0.03, Easing.out(Easing.quad)]]);
  return (
    <AbsoluteFill style={{ mixBlendMode: "screen", opacity: p }}>
      <div style={{ position: "absolute", left: -300, right: -300, top: y - 360 * thin, height: 720 * thin, background: "radial-gradient(ellipse 50% 50% at 50% 50%, #FFFFFF 0%, rgba(176,200,255,0.75) 24%, rgba(80,110,200,0.22) 58%, transparent 100%)" }} />
      <div style={{ position: "absolute", left: -100, right: -100, top: y - 5, height: 10, background: "linear-gradient(90deg, transparent, #FFFFFF 30%, #FFFFFF 70%, transparent)", filter: "blur(3px)" }} />
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------- Words

/** Words rise out of a blur one after another, then leave the same way. */
const Words: React.FC<{ text: string; from: number; to: number; y: number; size?: number; tone?: string; weight?: number; gap?: number }> = ({ text, from, to, y, size = 84, tone = "#FFFFFF", weight = 600, gap = 0.06 }) => {
  const t = useTime();
  if (t < from || t > to + 0.4) return null;
  const gone = ramp(t, to, 0.3, into);
  return (
    <div style={{ position: "absolute", left: 90, right: 90, top: y, textAlign: "center", fontSize: size, fontWeight: weight, letterSpacing: "-0.035em", lineHeight: 1.06, color: tone, textWrap: "balance", opacity: 1 - gone, translate: `0px ${-40 * gone}px`, filter: gone > 0 ? `blur(${gone * 12}px)` : undefined, textShadow: "0 4px 40px rgba(0,0,0,0.8)" }}>
      {text.split(" ").map((word, i) => {
        const p = ramp(t, from + i * gap, 0.6);
        return (
          <React.Fragment key={i}>
            <span style={{ display: "inline-block", opacity: p, translate: `0px ${(1 - p) * 56}px`, filter: p < 0.98 ? `blur(${(1 - p) * 16}px)` : undefined }}>{word}</span>{" "}
          </React.Fragment>
        );
      })}
    </div>
  );
};

const Sample: React.FC<{ from: number; to: number }> = ({ from, to }) => {
  const t = useTime();
  return <div style={{ position: "absolute", left: 0, right: 0, top: 246, textAlign: "center", fontSize: 28, color: color.muted, opacity: 0.8 * ramp(t, from, 0.4) * (1 - ramp(t, to, 0.3)) }}>Sample data</div>;
};

/** A fingertip: it glides, presses, and leaves a ring. */
const Touch: React.FC<{ path: [time: number, x: number, y: number][]; taps: number[]; from: number; to: number }> = ({ path, taps, from, to }) => {
  const t = useTime();
  if (t < from || t > to) return null;
  const x = kf(t, path.map(([time, px]): Key => [time, px]));
  const y = kf(t, path.map(([time, , py]): Key => [time, py]));
  const press = Math.max(0, ...taps.map((at) => kf(t, [[at - 0.1, 0], [at, 1, into], [at + 0.22, 0, out]])));
  const seen = ramp(t, from, 0.2) * (1 - ramp(t, to - 0.2, 0.2));
  return (
    <div style={{ position: "absolute", left: x, top: y, opacity: seen }}>
      {taps.map((at) => {
        const ring = ramp(t, at, 0.55);
        return ring > 0 && ring < 1 ? <div key={at} style={{ position: "absolute", width: 420 * ring, height: 420 * ring, left: -210 * ring, top: -210 * ring, borderRadius: "50%", border: "6px solid #FFFFFF", opacity: (1 - ring) * 0.7, boxSizing: "border-box" }} /> : null;
      })}
      <div style={{ position: "absolute", width: 116, height: 116, left: -58, top: -58, borderRadius: "50%", background: "rgba(255,255,255,0.32)", border: "4px solid rgba(255,255,255,0.75)", boxSizing: "border-box", scale: `${1 - 0.24 * press}`, boxShadow: "0 16px 40px rgba(0,0,0,0.5)" }} />
    </div>
  );
};

// ---------------------------------------------------------------- Drawn icons (24-unit grid)

const ICONS = {
  bus: "M6 4h12a2 2 0 0 1 2 2v11H4V6a2 2 0 0 1 2-2zM4 12h16M7 17v3M17 17v3M8 14.7h.01M16 14.7h.01",
  food: "M8 3v18M5 3v5a3 3 0 0 0 6 0V3M17 21v-7M17 14c-2 0-2.6-2-2.6-5S15.500 3 17 3z",
  cart: "M3 4h2.500l2.500 11h10l2.300-8H7M9.500 19.500h.01M16.500 19.500h.01",
  swap: "M20 8H5M8.500 4.500 5 8l3.500 3.500M4 16h15M15.500 12.500 19 16l-3.500 3.500",
  cap: "M2 9.500 12 5l10 4.500L12 14zM6.500 11.800V16c3 2.600 8 2.600 11 0v-4.200M22 9.500V15",
  chevron: "M9 5l7 7-7 7",
  check: "M7 12.500l3.500 3.500L17.500 8.500",
  hourglass: "M7 3h10M7 21h10M8 3c0 5 8 5.500 8 9s-8 4-8 9M16 3c0 5-8 5.500-8 9s8 4 8 9",
} as const;
const Icon: React.FC<{ name: keyof typeof ICONS; size: number; tone?: string; weight?: number }> = ({ name, size, tone = color.muted, weight = 1.7 }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke={tone} strokeWidth={weight} strokeLinecap="round" strokeLinejoin="round" style={{ display: "block", flexShrink: 0 }}>
    <path d={ICONS[name]} />
  </svg>
);

// ---------------------------------------------------------------- Screen 1: Brain dump, on a 1560-wide plane (4 px per point)

const TYPED = "300 grab, 200 lunch gcash, 60 snack cash, 1.5k groceries maya, 500 gcash to maya 15 fee, 5k stipend landbank";
const TYPE_FROM = T.type + 0.62;
const TYPE_TO = T.rows - BEAT * 1.5;
const PARSE = T.rows - BEAT / 2;
const SAVE = T.home - BEAT / 2;

const ENTRIES: { icon: keyof typeof ICONS; name: string; detail: string; amount: string; note?: string; gain?: boolean }[] = [
  { icon: "bus", name: "Grab", detail: "Transport, Cash", amount: "₱300.00" },
  { icon: "food", name: "Lunch", detail: "Food, GCash Wallet", amount: "₱200.00" },
  { icon: "food", name: "Snack", detail: "Food, Cash", amount: "₱60.00" },
  { icon: "cart", name: "Groceries", detail: "Groceries, Maya Wallet", amount: "₱1,500.00" },
  { icon: "swap", name: "Transfer", detail: "GCash Wallet to Maya Wallet", amount: "₱500.00", note: "₱15.00 fee" },
  { icon: "cap", name: "Stipend", detail: "Stipend, Landbank", amount: "+₱5,000.00", gain: true },
];
const rowAt = (i: number) => T.rows - 0.08 + i * BEAT * 0.75;

const Glass: React.FC<{ children: React.ReactNode }> = ({ children }) => (
  <div style={{ height: 176, padding: "0 66px", borderRadius: 99, background: color.surface, border: `2px solid ${color.line}`, display: "flex", alignItems: "center", fontSize: 68, fontWeight: 500, boxSizing: "border-box" }}>{children}</div>
);

const BrainDump: React.FC = () => {
  const t = useTime();
  const typed = TYPED.slice(0, Math.floor(TYPED.length * kf(t, [[TYPE_FROM, 0], [TYPE_TO, 1, (x) => x]])));
  const review = t >= PARSE + 0.16;
  const turn = ramp(t, PARSE + 0.16, 0.5);
  const pressed = Math.max(...[PARSE, SAVE].map((at) => kf(t, [[at - 0.1, 0], [at, 1, into], [at + 0.25, 0, out]])));
  return (
    <div style={{ position: "absolute", inset: 0, borderRadius: 150, background: color.canvas, border: `3px solid ${color.line}`, boxSizing: "border-box", boxShadow: "0 0 240px rgba(70,110,200,0.16), 0 60px 160px rgba(0,0,0,0.8)" }}>
      <div style={{ position: "absolute", left: 64, right: 64, top: 64, display: "flex", justifyContent: "space-between", alignItems: "center" }}>
        <Glass>Cancel</Glass>
        <div style={{ fontSize: 72, fontWeight: 650 }}>Brain dump</div>
        <Glass>One entry</Glass>
      </div>
      {!review ? (
        <>
          <div style={{ position: "absolute", left: 64, right: 64, top: 330, height: 580, borderRadius: 96, background: color.surface, border: `3px solid rgba(125,179,245,${0.25 + 0.2 * Math.sin(t * 6)})`, boxSizing: "border-box", padding: "62px 66px", fontSize: 76, lineHeight: 1.24, letterSpacing: "-0.01em" }}>
            {typed}
            <span style={{ display: "inline-block", width: 7, height: 82, margin: "0 0 -14px 5px", background: color.tint, opacity: t < TYPE_TO || Math.sin(t * 12) > 0 ? 1 : 0 }} />
          </div>
          <div style={{ position: "absolute", left: 70, right: 90, top: 950, fontSize: 54, lineHeight: 1.35, color: color.muted }}>Type, dictate or paste a bank alert. Nothing is saved until you check it.</div>
        </>
      ) : (
        <div style={{ position: "absolute", left: 64, right: 64, top: 330, borderRadius: 100, background: color.surface, padding: "20px 80px 20px", opacity: turn }}>
          {ENTRIES.map((entry, i) => {
            const p = ramp(t, rowAt(i), 0.55);
            const lit = kf(t, [[rowAt(i), 0], [rowAt(i) + 0.12, 1], [rowAt(i) + 0.9, 0]]);
            return (
              <div key={entry.name} style={{ height: 292, display: "flex", alignItems: "center", gap: 64, borderTop: i ? `2px solid ${color.line}` : undefined, opacity: p, transform: `translate(${(1 - p) * 420}px, 0px)`, filter: p < 0.97 ? `blur(${(1 - p) * 20}px)` : undefined, background: `linear-gradient(90deg, transparent, rgba(125,179,245,${0.13 * lit}), transparent)` }}>
                <Icon name={entry.icon} size={92} />
                <div style={{ flex: 1 }}>
                  <div style={{ fontSize: 74 }}>{entry.name}</div>
                  <div style={{ fontSize: 54, color: color.muted, marginTop: 8 }}>{entry.detail}</div>
                </div>
                <div style={{ textAlign: "right" }}>
                  <div style={{ fontSize: 76, fontWeight: 650, color: entry.gain ? color.gain : undefined, fontVariantNumeric: "tabular-nums" }}>{entry.amount}</div>
                  {entry.note ? <div style={{ fontSize: 54, color: color.muted, marginTop: 8 }}>{entry.note}</div> : null}
                </div>
              </div>
            );
          })}
        </div>
      )}
      <div style={{ position: "absolute", left: 64, right: 64, top: review ? 2290 : 1190, height: 200, borderRadius: 100, background: color.action, display: "flex", alignItems: "center", justifyContent: "center", fontSize: 76, fontWeight: 650, scale: `${1 - 0.04 * pressed}`, filter: `brightness(${1 + 0.45 * pressed})`, boxShadow: `0 0 ${40 + 180 * pressed}px rgba(60,130,230,${0.25 + 0.6 * pressed})` }}>{review ? "Save 6 entries" : "Parse"}</div>
    </div>
  );
};

const dumpShots: ShotKey[] = [
  [T.type - 0.1, { x: 780, y: 152, z: 2.3, rx: 0, ry: 0, rz: 0 }],
  [T.type + 0.75, { x: 730, y: 600, z: 0.8, rx: 12, ry: 15, rz: -3.5 }, out],
  [TYPE_TO, { x: 780, y: 640, z: 0.72, rx: 8, ry: -13, rz: 3 }, drift],
  [PARSE - 0.02, { x: 780, y: 1150, z: 0.98, rx: 16, ry: -7, rz: 2 }],
  [T.rows + 0.42, { x: 780, y: 560, z: 0.72, rx: 12, ry: 17, rz: -4 }],
  [rowAt(3), { x: 780, y: 1000, z: 0.74, rx: 5, ry: 9, rz: -2 }, drift],
  [rowAt(5) + 0.1, { x: 780, y: 1620, z: 0.74, rx: -6, ry: -13, rz: 3 }],
  [SAVE - 0.02, { x: 780, y: 2160, z: 0.78, rx: 13, ry: -5, rz: 1.5 }],
  [T.home + 0.12, { x: 780, y: 2390, z: 3.4, rx: 0, ry: 0, rz: 0 }, into],
];

// ---------------------------------------------------------------- Screen 2: Overview

const money = (value: number) => `₱${value.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const DAY = T.home + BAR;

const Overview: React.FC = () => {
  const t = useTime();
  const count = ramp(t, T.home + 0.1, 1.2);
  const card: React.CSSProperties = { position: "absolute", left: 64, right: 64, borderRadius: 100, background: color.surface, boxSizing: "border-box", padding: "0 80px" };
  const glow = kf(t, [[DAY, 0], [DAY + 0.35, 1, out], [T.chart, 0.75]]);
  const sum = [["Cash and banks", 182850.25], ["Stablecoins", 16013.78], ["Crypto", 74899.47]] as const;
  return (
    <div style={{ position: "absolute", inset: 0, borderRadius: 150, background: color.canvas, border: `3px solid ${color.line}`, boxSizing: "border-box", boxShadow: "0 0 240px rgba(70,110,200,0.16), 0 60px 160px rgba(0,0,0,0.8)" }}>
      <div style={{ position: "absolute", left: 66, top: 80, fontSize: 140, fontWeight: 750, letterSpacing: "-0.02em" }}>Overview</div>
      <div style={{ ...card, top: 300, height: 1050 }}>
        <div style={{ paddingTop: 90, fontSize: 58, color: color.muted }}>Net worth</div>
        <div style={{ marginTop: 10, marginBottom: 74, fontSize: 142, fontWeight: 650, letterSpacing: "-0.02em", fontVariantNumeric: "tabular-nums" }}>{money(273763.5 * count)}</div>
        {sum.map(([name, value], i) => (
          <div key={name} style={{ height: 206, borderTop: `2px solid ${color.line}`, display: "flex", alignItems: "center", fontSize: 70, opacity: ramp(t, T.home + 0.35 + i * 0.12, 0.4), translate: `${(1 - ramp(t, T.home + 0.35 + i * 0.12, 0.6)) * 160}px 0px` }}>
            <div style={{ flex: 1 }}>{name}</div>
            <div style={{ fontVariantNumeric: "tabular-nums" }}>{money(value * count)}</div>
            {i ? <div style={{ marginLeft: 34, width: 68, height: 68, borderRadius: "50%", background: color.tint }}><Icon name="check" size={68} tone={color.canvas} weight={2.4} /></div> : null}
          </div>
        ))}
      </div>
      <div style={{ ...card, top: 1430, height: 206, display: "flex", alignItems: "center", fontSize: 60, color: color.muted }}>
        <div style={{ flex: 1 }}>Owed to you, 2 people</div>₱3,450.00
        <div style={{ marginLeft: 30 }}><Icon name="chevron" size={64} /></div>
      </div>
      <div style={{ ...card, top: 1716, height: 470, boxShadow: `0 0 ${150 * glow}px rgba(97,209,148,${0.4 * glow}), inset 0 0 0 ${5 * glow}px rgba(97,209,148,${0.85 * glow})`, scale: `${1 + 0.025 * glow}` }}>
        <div style={{ paddingTop: 76, fontSize: 60, color: color.muted }}>Until payday, Dec 30</div>
        <div style={{ marginTop: 6, fontSize: 100, fontWeight: 650, fontVariantNumeric: "tabular-nums" }}>{money(680 * count)}</div>
        <div style={{ marginTop: 14, fontSize: 60, color: color.muted }}><b style={{ color: color.ink, fontWeight: 650 }}>₱680 / day</b> safe to spend • 1 day left</div>
        <div style={{ position: "absolute", right: 72, top: 200 }}><Icon name="chevron" size={72} /></div>
      </div>
      <div style={{ ...card, top: 2266, height: 220, display: "flex", alignItems: "center", gap: 36, fontSize: 60, color: color.muted }}><Icon name="hourglass" size={64} />1 cooling off</div>
    </div>
  );
};

const homeShots: ShotKey[] = [
  [T.home - 0.05, { x: 560, y: 560, z: 2.6, rx: 0, ry: 0, rz: 0 }],
  [T.home + 0.6, { x: 760, y: 700, z: 0.74, rx: 12, ry: -17, rz: 4 }, out],
  [DAY - 0.42, { x: 780, y: 780, z: 0.71, rx: 9, ry: -9, rz: 2.5 }, drift],
  [DAY + 0.3, { x: 660, y: 1900, z: 0.92, rx: 12, ry: 15, rz: -3.5 }],
  [T.chart - 0.3, { x: 740, y: 1930, z: 0.76, rx: 7, ry: -8, rz: 1.5 }, drift],
  [T.chart + 0.12, { x: 2600, y: 1930, z: 0.9, rx: 5, ry: -30, rz: 0 }, into],
];

// ---------------------------------------------------------------- Screen 3: the Bitcoin chart, traced from the app

const red = "#FF8A80";
const Chart: React.FC = () => {
  const t = useTime();
  const p = kf(t, [[T.chart + 0.05, 0.04], [T.desk - 0.25, 1, Easing.bezier(0.4, 0.1, 0.4, 1)]]);
  const at = Math.max(1, p * (phoneCurve.length - 1));
  const shown = phoneCurve.filter((_, i) => i <= at);
  const px = (v: number) => v * 2.166, py = (v: number) => (v - 460) * 2.166 + 560;
  const [hx, hy] = shown[shown.length - 1];
  const line = shown.map(([x, y], i) => `${i ? "L" : "M"}${px(x)} ${py(y)}`).join("");
  return (
    <div style={{ position: "absolute", inset: 0, borderRadius: 150, background: color.canvas, border: `3px solid ${color.line}`, boxSizing: "border-box", boxShadow: "0 0 240px rgba(200,90,90,0.14)" }}>
      <div style={{ position: "absolute", left: 80, top: 90, display: "flex", alignItems: "baseline", gap: 34 }}>
        <span style={{ fontSize: 92, fontWeight: 700 }}>BTC</span>
        <span style={{ fontSize: 62, color: color.muted }}>Bitcoin</span>
        <span style={{ fontSize: 50, color: color.tint, background: "rgba(41,107,191,0.28)", padding: "8px 26px", borderRadius: 22 }}>Owned</span>
      </div>
      <div style={{ position: "absolute", left: 80, top: 225, fontSize: 138, fontWeight: 700, letterSpacing: "-0.02em" }}>$49,199.00</div>
      <div style={{ position: "absolute", left: 80, top: 400, fontSize: 60, color: red }}>-$1,967.96 (-3.85%) <span style={{ color: color.muted }}>• Past week</span></div>
      <svg width={1560} height={1600} style={{ position: "absolute", left: 0, top: 0 }}>
        <defs>
          <linearGradient id="under" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor={red} stopOpacity="0.34" /><stop offset="1" stopColor={red} stopOpacity="0" /></linearGradient>
        </defs>
        {[160, 318, 476].map((x) => <line key={x} x1={px(x)} x2={px(x)} y1={600} y2={1500} stroke={color.line} strokeWidth={3} strokeDasharray="6 10" />)}
        <line x1={px(36)} x2={px(588)} y1={py(593)} y2={py(593)} stroke={color.muted} strokeWidth={3} strokeDasharray="12 14" opacity={0.7} />
        <path d={`${line}L${px(hx)} 1500L${px(shown[0][0])} 1500Z`} fill="url(#under)" />
        <path d={line} fill="none" stroke={red} strokeWidth={9} strokeLinejoin="round" strokeLinecap="round" />
        <circle cx={px(hx)} cy={py(hy)} r={34 + 8 * Math.sin(t * 18)} fill={red} opacity={0.25} />
        <circle cx={px(hx)} cy={py(hy)} r={15} fill="#FFFFFF" />
      </svg>
      {(["$52,028", "$49,869", "$47,709"] as const).map((label, i) => <div key={label} style={{ position: "absolute", left: 1298, top: py([523, 699, 875][i]) - 28, fontSize: 48, color: color.muted }}>{label}</div>)}
      {(["Thu", "Sat", "Mon"] as const).map((label, i) => <div key={label} style={{ position: "absolute", left: px([168, 326, 484][i]), top: 1520, fontSize: 48, color: color.muted }}>{label}</div>)}
    </div>
  );
};

const chartShots: ShotKey[] = [
  [T.chart - 0.12, { x: -900, y: 720, z: 0.9, rx: 6, ry: 34, rz: 0 }],
  [T.chart + 0.4, { x: 590, y: 640, z: 0.86, rx: 12, ry: 18, rz: -3.5 }, out],
  [T.desk - 0.3, { x: 850, y: 700, z: 0.76, rx: 8, ry: -14, rz: 3 }, drift],
  [T.desk + 0.14, { x: 800, y: 800, z: 0.3, rx: 4, ry: -4, rz: 0 }, into],
];

// ---------------------------------------------------------------- The desk at night

const LIGHTS = Array.from({ length: 74 }, (_, i) => ({ x: random(`lx${i}`) * 1500 - 210, y: 420 + Math.pow(random(`ly${i}`), 0.7) * 700, r: 12 + random(`lr${i}`) * 46, tone: ["#FFC37A", "#FF9E5E", "#8FB4FF", "#FFE0B0", "#7D8FE0"][Math.floor(random(`lt${i}`) * 5)], a: 0.2 + random(`la${i}`) * 0.5 }));
const DESK_Y = 1240;

const Devices: React.FC = () => {
  const t = useTime();
  const phoneIn = ramp(t, T.desk + 0.35, 0.9);
  return (
    <>
      <div style={{ position: "absolute", left: 60, top: 636 }}><MacBook file={screens.macOverview} width={960} tilt={kf(t, [[T.desk, 26], [T.desk + 1.1, 9, out], [T.logo, 2, drift]])} /></div>
      <div style={{ position: "absolute", left: 716, top: 654 + (1 - phoneIn) * 240, opacity: phoneIn }}><Phone file={screens.phoneOverview} width={270} tilt={kf(t, [[T.desk + 0.35, -40], [T.desk + 1.4, -14, out], [T.logo, -4, drift]])} /></div>
    </>
  );
};

const Desk: React.FC = () => {
  const t = useTime();
  const sync = T.desk + BAR;
  const push = kf(t, [[T.desk - 0.05, 1.5], [T.desk + 1, 1.06, out], [T.desk + BAR - 0.2, 1, drift], [T.logo, 1.2, drift]]);
  const pan = kf(t, [[T.desk, -70], [T.logo, 50, drift]]);
  const beam = kf(t, [[sync - 0.1, 0], [sync + 0.7, 1]]);
  return (
    <AbsoluteFill style={{ background: "linear-gradient(#05060B 0%, #0B1020 42%, #17131A 64%, #050506 66%)" }}>
      <AbsoluteFill style={{ translate: `${pan * 0.7}px 0px`, scale: `${1 + (push - 1) * 0.35}` }}>
        {LIGHTS.map((l, i) => <div key={i} style={{ position: "absolute", left: l.x, top: l.y, width: l.r * 2, height: l.r * 2, borderRadius: "50%", background: l.tone, opacity: l.a * (0.75 + 0.25 * Math.sin(t * 2 + i)), filter: "blur(5px)" }} />)}
      </AbsoluteFill>
      <AbsoluteFill style={{ transformOrigin: `540px ${DESK_Y}px`, scale: `${push}`, translate: `${pan * 0.25}px 0px` }}>
        <div style={{ position: "absolute", left: -400, right: -400, top: DESK_Y - 60, height: 1200, background: "radial-gradient(ellipse 46% 40% at 50% 6%, #4A3B33 0%, #211A19 45%, #0A090A 100%)" }} />
        <div style={{ position: "absolute", inset: 0, transformOrigin: `540px ${DESK_Y + 6}px`, transform: "scaleY(-1)", opacity: 0.22, filter: "blur(9px)", maskImage: `linear-gradient(transparent ${DESK_Y - 420}px, #000 ${DESK_Y}px)` }}><Devices /></div>
        <Devices />
        <svg width={1080} height={1920} style={{ position: "absolute", overflow: "visible" }}>
          {[0, 1, 2].map((i) => {
            const p = kf(t, [[sync + i * 0.2, 0], [sync + 0.9 + i * 0.2, 1, out]]);
            return p > 0 && p < 1 ? <circle key={i} cx={867} cy={960} r={60 + p * 420} fill="none" stroke={color.tint} strokeWidth={6 * (1 - p) + 1} opacity={(1 - p) * 0.9} /> : null;
          })}
        </svg>
      </AbsoluteFill>
      <div style={{ position: "absolute", left: 0, right: 0, top: 1390, display: "flex", justifyContent: "center", opacity: beam * (1 - ramp(t, T.logo - 0.3, 0.25)), translate: `0px ${(1 - beam) * 50}px` }}>
        <div style={{ display: "flex", alignItems: "center", gap: 20, padding: "22px 40px 22px 26px", borderRadius: 60, background: "rgba(16,17,20,0.92)", border: `2px solid ${color.line}`, fontSize: 36, fontWeight: 600 }}>
          <div style={{ width: 48, height: 48, borderRadius: "50%", background: color.gain }}><Icon name="check" size={48} tone={color.canvas} weight={2.6} /></div>Synced over your own Wi-Fi
        </div>
      </div>
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------- Opening and ending

const Opening: React.FC = () => {
  const t = useTime();
  if (t > T.type + 0.2) return null;
  // The icon spins until it is a sliver of light, and the name opens out of it.
  const flip = BAR * 0.5;
  const icon = kf(t, [[0.16, 0.7], [0.7, 1, out], [flip - 0.3, 1.03, drift], [flip, 0, into]]);
  const name = kf(t, [[flip, 0], [flip + 0.7, 1, out]]);
  const lift = kf(t, [[BAR - 0.1, 0], [BAR + 0.45, 1]]);
  const dive = kf(t, [[T.type - 0.42, 0], [T.type + 0.1, 1, into]]);
  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ opacity: 1 - dive }}><Silk open={kf(t, [[0, 0.1], [1.1, 1, out], [T.type, 1.12, drift]])} light={kf(t, [[0, 2.6], [0.9, 1, out]])} /></AbsoluteFill>
      <AbsoluteFill style={{ transformOrigin: "540px 870px", scale: `${1 + t * 0.016 + dive * 2.2}`, opacity: 1 - ramp(t, T.type - 0.05, 0.16), filter: dive > 0.05 ? `blur(${dive * 10}px)` : undefined }}>
        {t < flip + 0.02 ? <div style={{ position: "absolute", left: 410, top: 740, scale: `${icon} ${t < 0.7 ? icon : 1}`, opacity: ramp(t, 0.12, 0.2) }}><AppIcon size={260} /></div> : null}
        {t >= flip ? (
          <div style={{ position: "absolute", left: 0, right: 0, top: 870 - 76 - lift * 210, display: "flex", justifyContent: "center", alignItems: "center", gap: 26, scale: `${name * (1 - 0.48 * lift)} ${1 - 0.48 * lift}`, filter: name < 0.97 ? `blur(${(1 - name) * 14}px)` : undefined }}>
            <AppIcon size={132} />
            <span style={{ fontSize: 134, fontWeight: 650, letterSpacing: "-0.04em" }}>CashSnap</span>
          </div>
        ) : null}
        {t < flip + 0.35 && t > flip - 0.12 ? <div style={{ position: "absolute", left: 534, top: 690, width: 12, height: 360, borderRadius: 9, background: "#FFFFFF", boxShadow: "0 0 70px 22px rgba(150,185,255,0.9)", opacity: kf(t, [[flip - 0.12, 0], [flip, 1], [flip + 0.35, 0, out]]) }} /> : null}
        <Words text="Brain dump" from={BAR + 0.12} to={99} y={770} size={176} />
        <Words text="Your spending, typed the way you think it" from={BAR + 0.5} to={99} y={985} size={42} weight={450} tone={color.muted} gap={0.035} />
      </AbsoluteFill>
      <Streak at={0.02} y={870} power={1.2} />
    </AbsoluteFill>
  );
};

const Ending: React.FC = () => {
  const t = useTime();
  if (t < T.logo - 0.02) return null;
  const s = t - T.logo;
  const icon = ramp(s, 0.05, 0.8);
  const pill = ramp(s, BEAT * 3, 0.7);
  const shine = kf(s, [[BEAT * 4, -40], [BEAT * 6, 140]]);
  return (
    <AbsoluteFill style={{ background: "#040509" }}>
      <Silk open={kf(s, [[0, 0.1], [1.2, 1, out], [5, 1.08, drift]])} light={kf(s, [[0, 2.6], [1, 1, out]])} />
      <AbsoluteFill style={{ scale: `${1 + s * 0.008}`, transformOrigin: "540px 880px" }}>
        <div style={{ position: "absolute", left: 430, top: 520, opacity: icon, scale: `${0.7 + 0.3 * icon}`, filter: icon < 0.97 ? `blur(${(1 - icon) * 18}px)` : undefined }}><AppIcon size={220} /></div>
        <Words text="CashSnap" from={T.logo + 0.18} to={99} y={775} size={158} weight={650} />
        <Words text="Know your number before payday." from={T.logo + BEAT * 1.5} to={99} y={970} size={54} weight={450} tone={color.muted} />
        <div style={{ position: "absolute", left: 0, right: 0, top: 1100, display: "flex", justifyContent: "center", opacity: pill, translate: `0px ${(1 - pill) * 50}px`, filter: pill < 0.97 ? `blur(${(1 - pill) * 12}px)` : undefined }}>
          <div style={{ position: "relative", overflow: "hidden", padding: "30px 64px", borderRadius: 80, background: "#FFFFFF", color: "#0A0A0C", fontSize: 50, fontWeight: 650, letterSpacing: "-0.02em" }}>
            Free on GitHub
            <div style={{ position: "absolute", top: 0, bottom: 0, left: `${shine}%`, width: 90, background: "linear-gradient(90deg, transparent, rgba(110,160,255,0.6), transparent)", transform: "skewX(-20deg)" }} />
          </div>
        </div>
        <Words text="Build it with your Mac" from={T.logo + BEAT * 4} to={99} y={1250} size={36} weight={450} tone={color.muted} gap={0.04} />
      </AbsoluteFill>
      <Streak at={T.logo + 0.04} y={870} power={1.2} />
      <AbsoluteFill style={{ background: "#000000", opacity: ramp(t, END - 0.4, 0.38, into) }} />
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------- Sound

type Cue = [time: number, file: string, volume: number, rate?: number];
const cues: Cue[] = [
  [T.type - 0.3, "whoosh-crisp", 0.5],
  ...Array.from({ length: 26 }, (_, i): Cue => [TYPE_FROM + ((TYPE_TO - TYPE_FROM) * i) / 26, "ui-tick", 0.2 + random(`k${i}`) * 0.12, 0.9 + random(`r${i}`) * 0.35]),
  [PARSE, "ui-pop", 0.6, 0.8],
  [PARSE + 0.12, "whoosh-soft", 0.5],
  ...ENTRIES.map((_, i): Cue => [rowAt(i), "ui-pop", 0.32, 1 + i * 0.08]),
  [SAVE, "ui-pop", 0.6, 0.8],
  [SAVE + 0.05, "whoosh-crisp", 0.5],
  [DAY - 0.35, "whoosh-soft", 0.5],
  [DAY + 0.2, "sub-reveal", 0.45],
  [T.chart - 0.25, "whoosh-crisp", 0.5],
  [T.chart + 0.1, "chart-scrub", 0.4],
  [T.desk - 0.25, "whoosh-crisp", 0.5],
  [T.desk + BAR, "wifi-sync-chime", 0.5],
  [T.logo + 0.3, "outro-shimmer", 0.35],
];
const f = (time: number) => Math.max(0, Math.round(time * LAUNCH_FPS));

/** The generated track (112 BPM) is slow to start, so its bars are re-cut: the beat from the first frame, its last hit under the logo, then its opening pad. */
const score: [bar: number, source: number, bars: number][] = [[0, 5, 8], [8, 9, 2], [10, 12, 1], [11, 13, 1], [12, 1, 1]];

const Sound: React.FC = () => (
  <>
    {score.map(([bar, source, bars]) => {
      const from = f(bar * BAR), length = Math.min(f((bar + bars) * BAR), launchDuration) - from;
      return (
        <Sequence key={bar} name={`Music: bar ${source}`} from={from} durationInFrames={length} layout="none">
          <Audio src={staticFile("audio/bgm-launch.mp3")} trimBefore={f(source * BAR)} volume={(n) => 0.72 * Math.min(1, (length - n) / 2, (launchDuration - from - n) / 30)} />
        </Sequence>
      );
    })}
    {cues.map(([time, file, volume, rate = 1], i) => (
      <Sequence key={i} name={file} from={f(time)} durationInFrames={Math.min(150, launchDuration - f(time))} layout="none">
        <Audio src={staticFile(`audio/sfx/${file}.wav`)} volume={volume * 0.7} playbackRate={rate} />
      </Sequence>
    ))}
  </>
);

// ---------------------------------------------------------------- The film

/** Shows its children only between two times. */
const During: React.FC<{ from: number; to: number; children: React.ReactNode }> = ({ from, to, children }) => {
  const t = useTime();
  return t >= from && t < to ? <AbsoluteFill>{children}</AbsoluteFill> : null;
};

export const LaunchAd: React.FC = () => {
  const t = useTime();
  return (
    <AbsoluteFill style={{ background: "#040509", color: color.ink, fontFamily: font, overflow: "hidden" }}>
      <AbsoluteFill style={{ background: `radial-gradient(ellipse 80% 45% at ${50 + 18 * Math.sin(t * 0.7)}% 46%, #111A30 0%, transparent 100%)`, opacity: ramp(t, T.type - 0.2, 0.5) }} />
      <During from={T.type - 0.1} to={T.home + 0.12}>
        <AbsoluteFill style={{ opacity: ramp(t, T.type - 0.1, 0.2) }}>
          <Plane id="dump" keys={dumpShots} width={1560} height={2560}>
            <BrainDump />
            <Touch from={TYPE_TO} to={T.rows + 0.1} taps={[PARSE]} path={[[TYPE_TO, 1300, 1700], [PARSE - 0.12, 860, 1300]]} />
            <Touch from={SAVE - 0.6} to={T.home + 0.1} taps={[SAVE]} path={[[SAVE - 0.6, 1350, 2700], [SAVE - 0.12, 860, 2400]]} />
          </Plane>
        </AbsoluteFill>
      </During>
      <During from={T.home - 0.02} to={T.chart + 0.12}><Plane id="home" keys={homeShots} width={1560} height={2560}><Overview /></Plane></During>
      <During from={T.chart - 0.12} to={T.desk + 0.02}><Plane id="chart" keys={chartShots} width={1560} height={1640}><Chart /></Plane></During>
      <During from={T.desk} to={T.logo}><Desk /></During>
      {/* Keeps the captions readable over the moving screens. */}
      <During from={T.type} to={T.desk}><AbsoluteFill style={{ background: "linear-gradient(#040509 0%, #040509 22.5%, transparent 31%, transparent 82%, rgba(4,5,9,0.8) 100%)", opacity: ramp(t, T.type + 0.1, 0.4) }} /></During>
      <Words text="Type it messy." from={T.type + 0.45} to={PARSE - 0.3} y={300} size={100} />
      <Words text="Get it sorted." from={T.rows + 0.2} to={SAVE - 0.3} y={300} size={100} />
      <Words text="See it all." from={T.home + 0.3} to={DAY - 0.45} y={300} size={100} />
      <Words text="Safe to spend today." from={DAY + 0.05} to={T.chart - 0.4} y={300} size={96} tone={color.gain} />
      <Words text="Track your crypto." from={T.chart + 0.2} to={T.desk - 0.3} y={300} size={100} />
      <Words text={"iPhone\u00a0+\u00a0Mac. No\u00a0cloud."} from={T.desk + 0.35} to={T.logo - 0.35} y={300} size={100} />
      <Sample from={T.type + 0.5} to={T.logo - 0.35} />
      <Opening />
      <Streak at={T.home + 0.06} power={0.9} />
      <Streak at={T.desk + 0.02} power={0.9} />
      <Ending />
      <Sound />
    </AbsoluteFill>
  );
};
