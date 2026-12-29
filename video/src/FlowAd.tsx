import React from "react";
import { Audio } from "@remotion/media";
import { AbsoluteFill, Easing, random, Sequence, staticFile, useCurrentFrame, useVideoConfig } from "remotion";
import { Phone } from "./devices/Phone";
import { screens } from "./screens";
import { color, font } from "./theme";
import { AppIcon } from "./ui";

// The animated vertical ad (1080 × 1920, 60 fps). One peso coin carries the story without a hard cut.
// Everything is a function of the time in seconds. What must be read stays inside x 140-940, y 270-1440.

export const FLOW_FPS = 60;
const END = 22;
export const flowDuration = END * FLOW_FPS;

const BAR = (60 / 118) * 4;
/** Scene starts, on the bars of the music. `app` is where the music lifts, `logo` its last chord. */
const T = { bites: BAR, broke: BAR * 3, swarm: BAR * 4, app: 10.8, tempt: 10.8 + BAR * 1.5, logo: 10.8 + BAR * 3 };
const BITES = [T.bites + 0.85, T.bites + 2.2, T.bites + 3.5];

/** When the 48-hour ring lands on the earbuds. */
const PAUSE = T.tempt + 1.25;

const cream = "#F8F1E4";
const night = "#0A0A0C";
const inkDark = "#17181C";

// ---------------------------------------------------------------- Motion

type Ease = (x: number) => number;
type Key = [time: number, value: number, ease?: Ease];
const inOut = Easing.bezier(0.65, 0, 0.25, 1);
const out = Easing.bezier(0.16, 1, 0.3, 1);
const fall = Easing.in(Easing.quad);
const rise = Easing.out(Easing.quad);
const back = Easing.out(Easing.back(1.8));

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
/** A bump that starts at `at` and dies away, for squashes and shakes. */
const wobble = (t: number, at: number, speed = 24, decay = 7) => (t < at ? 0 : Math.sin((t - at) * speed) * Math.exp(-(t - at) * decay));

// ---------------------------------------------------------------- Words

const Words: React.FC<{ text: string; from: number; to: number; y: number; size?: number; tone?: string; accent?: string; accentTone?: string }> = ({ text, from, to, y, size = 128, tone = color.ink, accent, accentTone = color.amber }) => {
  const t = useTime();
  if (t < from || t > to + 0.35) return null;
  return (
    <div style={{ position: "absolute", left: 120, right: 120, top: y, textAlign: "center", fontSize: size, fontWeight: 800, letterSpacing: "-0.035em", lineHeight: 1.02, color: tone, textWrap: "balance" }}>
      {text.split(" ").map((word, i) => {
        const p = ramp(t, from + i * 0.07, 0.5, back);
        const seen = ramp(t, from + i * 0.07, 0.18);
        const gone = ramp(t, to + i * 0.025, 0.24, Easing.in(Easing.cubic));
        return (
          <React.Fragment key={i}>
            <span style={{ display: "inline-block", opacity: seen * (1 - gone), translate: `0px ${(1 - p) * 90 - gone * 110}px`, rotate: `${(1 - p) * 9}deg`, filter: `blur(${(1 - seen) * 14 + gone * 12}px)`, color: accent === word ? accentTone : undefined }}>{word}</span>{" "}
          </React.Fragment>
        );
      })}
    </div>
  );
};

// ---------------------------------------------------------------- Faces

type EyeMode = "open" | "dizzy" | "love" | "asleep";
const Eyes: React.FC<{ x?: number; y?: number; gap?: number; r?: number; look?: [number, number]; mode?: EyeMode; seed?: number }> = ({ x = 0, y = 0, gap = 58, r = 27, look = [0, 0], mode = "open", seed = 0 }) => {
  const t = useTime();
  const phase = (t + seed * 0.7) % 2.3;
  const lid = phase > 2.16 ? 0.12 : 1;
  return (
    <g transform={`translate(${x} ${y})`}>
      {[-1, 1].map((side) => (
        <g key={side} transform={`translate(${(side * gap) / 2} 0)`}>
          {mode === "asleep" ? (
            <path d={`M${-r * 0.8} 0 Q0 ${r * 0.8} ${r * 0.8} 0`} fill="none" stroke={inkDark} strokeWidth={7} strokeLinecap="round" />
          ) : mode === "love" ? (
            <path transform={`scale(${(r / 24) * (1 + 0.12 * Math.sin(t * 14))})`} d="M0 20 C-34 -4 -20 -26 0 -10 C20 -26 34 -4 0 20Z" fill="#E5484D" />
          ) : (
            <g transform={`scale(1 ${mode === "dizzy" ? 1 : lid})`}>
              <circle r={r} fill="#fff" />
              {mode === "dizzy" ? (
                <path transform={`rotate(${t * 540 * side})`} d={`M0 0 C${r * 0.3} ${-r * 0.4} ${r * 0.7} 0 ${r * 0.3} ${r * 0.45} C${-r * 0.3} ${r * 0.8} ${-r * 0.9} ${r * 0.2} ${-r * 0.6} ${-r * 0.4}`} fill="none" stroke={inkDark} strokeWidth={5} strokeLinecap="round" />
              ) : (
                <>
                  <circle cx={look[0] * r * 0.42} cy={look[1] * r * 0.42} r={r * 0.56} fill={inkDark} />
                  <circle cx={look[0] * r * 0.42 + r * 0.18} cy={look[1] * r * 0.42 - r * 0.2} r={r * 0.17} fill="#fff" />
                </>
              )}
            </g>
          )}
        </g>
      ))}
    </g>
  );
};

/** `smile` runs from -1 (worried) to 1 (happy). `open` turns it into a round mouth. */
const Mouth: React.FC<{ y: number; smile: number; open: number; w?: number }> = ({ y, smile, open, w = 30 }) =>
  open > 0.08 ? <ellipse cx={0} cy={y} rx={w * 0.62} ry={w * 0.95 * open} fill={inkDark} /> : <path d={`M${-w} ${y - smile * 7} Q0 ${y + smile * 26} ${w} ${y - smile * 7}`} fill="none" stroke={inkDark} strokeWidth={9} strokeLinecap="round" />;

const teeth = (w: number, y: number, dir: 1 | -1) => `M${-w} ${y} ${Array.from({ length: 5 }, (_, i) => `L${-w + ((i + 0.5) * 2 * w) / 5} ${y + dir * 24} L${-w + ((i + 1) * 2 * w) / 5} ${y}`).join(" ")}Z`;

const Jaws: React.FC<{ y: number; open: number; w?: number }> = ({ y, open, w = 74 }) => {
  const h = 10 + 54 * open;
  return (
    <g transform={`translate(0 ${y})`}>
      <rect x={-w} y={-h} width={w * 2} height={h * 2} rx={Math.min(h, 30)} fill="#3A1420" />
      <path d={teeth(w - 10, -h + 2, 1)} fill="#fff" />
      <path d={teeth(w - 10, h - 2, -1)} fill="#fff" />
    </g>
  );
};

// ---------------------------------------------------------------- The coin

const coinX = (t: number) =>
  kf(t, [
    [0, 540], [BITES[0] - 0.25, 540], [BITES[0] + 0.12, 600, out], [BITES[1] - 0.25, 540], [BITES[1] + 0.12, 480, out], [BITES[2] - 0.25, 540], [BITES[2] + 0.12, 595, out], [T.broke + 0.3, 540],
    [T.app + 0.25, 540], [T.app + 0.85, 800], [T.tempt - 0.05, 800], [T.tempt + 0.5, 300], [T.logo - 0.4, 300], [T.logo + 0.15, 540],
  ]);
const coinY = (t: number) =>
  kf(t, [
    [0, 880], [0.2, 985, fall], [0.55, 880, rise], [0.9, 985, fall], [1.12, 940, rise], [1.34, 985, fall], [T.bites - 0.1, 985], [T.bites + 0.4, 930],
    [T.broke, 930], [T.broke + 0.24, 815, rise], [T.broke + 0.55, 960, fall], [T.broke + 0.72, 915, rise], [T.broke + 0.9, 960, fall],
    [T.swarm, 960], [T.app - 0.5, 960], [T.app - 0.08, 900], [T.app + 0.25, 900], [T.app + 0.5, 690, rise], [T.app + 0.92, 912, fall], [T.app + 1.08, 875, rise], [T.app + 1.24, 912, fall],
    [T.app + 1.85, 912], [T.app + 2.07, 800, rise], [T.app + 2.29, 912, fall], [T.app + 2.45, 870, rise], [T.app + 2.61, 912, fall],
    [T.tempt - 0.05, 912], [T.tempt + 0.2, 720, rise], [T.tempt + 0.55, 1010, fall], [T.tempt + 0.72, 960, rise], [T.tempt + 0.9, 1010, fall],
    [T.logo - 0.4, 1010], [T.logo + 0.15, 560, rise],
  ]);
const coinR = (t: number) =>
  kf(t, [
    [0, 192], [T.bites, 192], [T.bites + 0.4, 212], [BITES[0], 212], [BITES[0] + 0.3, 196, back], [BITES[1], 196], [BITES[1] + 0.3, 178, back], [BITES[2], 178], [BITES[2] + 0.3, 160, back],
    [T.broke, 160], [T.broke + 0.5, 118], [T.swarm + 0.2, 118], [T.app - 0.5, 128], [T.app - 0.08, 210, fall], [T.app + 0.35, 78, out], [T.tempt, 78], [T.tempt + 0.5, 138], [T.logo - 0.4, 138], [T.logo + 0.15, 120],
  ]);
const LANDINGS = [0.2, 0.9, T.broke + 0.55, T.app + 0.92, T.app + 2.29, T.tempt + 0.55];
/** Half turns while the coin flips into the app icon. */
const flip = (t: number) => kf(t, [[T.logo - 0.4, 0], [T.logo + 0.35, 3, out]]);

const biteSpots: [number, number, number][] = [[-142, -8, 66], [142, 14, 62], [-88, 116, 62]];

const Coin: React.FC = () => {
  const t = useTime();
  if (t > T.logo + 0.08) return null;
  const x = coinX(t);
  const y = coinY(t);
  const scale = coinR(t) / 150;
  // Stretch along the direction of travel, then squash on every landing.
  const vx = (coinX(t + 0.012) - coinX(t - 0.012)) / 0.024;
  const vy = (coinY(t + 0.012) - coinY(t - 0.012)) / 0.024;
  const stretch = Math.min(0.2, Math.hypot(vx, vy) / 9000);
  const angle = (Math.atan2(vy, vx) * 180) / Math.PI;
  const squash = LANDINGS.reduce((sum, at) => sum + 0.2 * wobble(t, at, 22, 9), 0) + BITES.reduce((sum, at) => sum + 0.13 * wobble(t, at, 30, 8), 0);
  const breathe = 0.018 * Math.sin(t * 5);
  const worried = t > BITES[0] - 0.4 && t < T.app;
  const shiver = t > T.broke + 0.9 && t < T.swarm ? Math.sin(t * 75) * 4 : 0;
  const inSwarm = t > T.swarm + 0.35 && t < T.app - 0.05;
  const love = t > T.tempt + 0.75 && t < PAUSE;
  const near = BITES.find((at) => t > at - 0.65 && t < at + 0.3);
  const side = near === undefined ? 0 : near === BITES[1] ? 1 : -1;
  const look: [number, number] = side ? [side, 0.1] : t < 1.6 ? [0, -0.5] : t < T.broke ? [0, 0.7] : t < T.app ? [Math.sin(t * 3), 0.5] : t < T.tempt ? [-0.6, 0.9] : [1, 0];
  const gasp = near === undefined ? (t > T.app - 0.5 && t < T.app + 0.3 ? 1 : 0) : ramp(t, near - 0.45, 0.2);
  const smile = worried ? -0.9 : 1;
  const turn = Math.cos(flip(t) * Math.PI);
  return (
    <svg viewBox="-200 -200 400 400" style={{ position: "absolute", left: x - 200 + shiver, top: y - 200, width: 400, height: 400, overflow: "visible", scale: `${scale}` }}>
      <defs>
        <mask id="bites">
          <rect x={-200} y={-200} width={400} height={400} fill="#fff" />
          {biteSpots.map(([bx, by, br], i) => {
            const size = kf(t, [[BITES[i], 0], [BITES[i] + 0.07, 1, out], [T.broke, 1], [T.broke + 0.4, 0]]);
            return size > 0 ? (
              <g key={i} fill="#000">
                {[-0.75, 0, 0.75].map((k) => (
                  <circle key={k} cx={bx + (Math.abs(bx) > 120 ? 0 : k * br * 0.6)} cy={by + (Math.abs(bx) > 120 ? k * br * 0.8 : k * br * 0.35)} r={br * 0.62 * size} />
                ))}
              </g>
            ) : null;
          })}
        </mask>
      </defs>
      <g transform={`rotate(${angle}) scale(${1 + stretch} ${1 - stretch}) rotate(${-angle}) scale(${(1 + squash + breathe) * turn} ${1 - squash - breathe})`}>
        <g mask="url(#bites)">
          <circle cy={9} r={150} fill="#C97B1E" />
          <circle r={150} fill="#F5A93B" />
          <circle r={124} fill={color.amber} stroke="#E8962C" strokeWidth={6} />
          <text y={64} textAnchor="middle" fontSize={190} fontWeight={800} fill="#F2A63A" opacity={0.75}>₱</text>
          <path d="M-104 -62 A121 121 0 0 1 -28 -118" fill="none" stroke="#FFE3AE" strokeWidth={13} strokeLinecap="round" />
        </g>
        <Eyes y={-22} gap={82} r={31} look={look} mode={inSwarm ? "dizzy" : love ? "love" : "open"} />
        <Mouth y={42} smile={smile} open={inSwarm ? 0.7 : gasp} />
        {worried && t > T.broke + 0.5 ? <path transform={`translate(104 ${-80 + ((t * 70) % 60)})`} d="M0 -22 C16 0 16 16 0 18 C-16 16 -16 0 0 -22Z" fill="#7DB3F5" opacity={1 - ((t * 70) % 60) / 60} /> : null}
      </g>
    </svg>
  );
};

// ---------------------------------------------------------------- Who eats the coin

const biters = [
  { at: BITES[0], from: -1, x: 285, y: 905, words: "Rent took a bite.", accent: "Rent", tone: "#D9483B", cost: 7500 },
  { at: BITES[1], from: 1, x: 795, y: 925, words: "Bills took a bite.", accent: "Bills", tone: "#6A54D8", cost: 3320 },
  { at: BITES[2], from: -1, x: 330, y: 1015, words: "Food delivery, too.", accent: "delivery,", tone: "#1E8A57", cost: 3500 },
];
const peso = (n: number) => `₱${Math.round(n).toLocaleString("en-US")}`;

const Body: React.FC<{ kind: number }> = ({ kind }) =>
  kind === 0 ? (
    <g strokeLinejoin="round">
      <rect x={62} y={-172} width={34} height={70} rx={6} fill="#A93227" />
      <path d="M-116 -30 H116 V136 H-116Z" fill="#F0705F" stroke="#F0705F" strokeWidth={22} />
      <path d="M-140 -36 L0 -152 L140 -36Z" fill="#C93D30" stroke="#C93D30" strokeWidth={26} />
    </g>
  ) : kind === 1 ? (
    <g strokeLinejoin="round">
      <path d="M-104 -160 H104 V140 L69 112 L35 140 L0 112 L-35 140 L-69 112 L-104 140Z" fill="#8E7BF0" stroke="#8E7BF0" strokeWidth={18} />
      <path d="M-70 -128 H34 M-70 -104 H70" stroke="#C9BFFB" strokeWidth={11} strokeLinecap="round" />
    </g>
  ) : (
    <g strokeLinejoin="round">
      <path d="M-46 -118 C-46 -186 46 -186 46 -118" fill="none" stroke="#1E8A57" strokeWidth={17} />
      <path d="M-112 -112 H112 L126 136 H-126Z" fill="#3DB87A" stroke="#3DB87A" strokeWidth={22} />
      <path d="M-116 -84 H116" stroke="#1E8A57" strokeWidth={11} />
    </g>
  );

const Biter: React.FC<{ index: number }> = ({ index }) => {
  const t = useTime();
  const { at, from, x, y, cost, tone } = biters[index];
  if (t < at - 0.75 || t > at + 1) return null;
  const away = from * 700;
  const px = x + kf(t, [[at - 0.75, away], [at - 0.3, from * 95, out], [at - 0.14, from * 135], [at, 0, fall], [at + 0.2, from * 40, out], [at + 0.6, from * 60], [at + 0.95, away, fall]]);
  const hop = -Math.abs(Math.sin((t - at) * 13)) * (t < at - 0.3 || t > at + 0.55 ? 42 : 0);
  const open = kf(t, [[at - 0.5, 0.1], [at - 0.15, 1.15, back], [at, 0.05, fall], [at + 0.12, 0.4], [at + 0.24, 0.05], [at + 0.36, 0.35], [at + 0.48, 0.05]]);
  const lean = kf(t, [[at - 0.3, 0], [at - 0.14, from * 13], [at, -from * 14, fall], [at + 0.3, 0, out]]);
  const tag = ramp(t, at + 0.05, 0.4, back);
  const tagGone = ramp(t, at + 0.62, 0.2);
  return (
    <>
      <svg viewBox="-200 -200 400 400" style={{ position: "absolute", left: px - 200, top: y - 200 + hop, width: 400, height: 400, overflow: "visible", rotate: `${lean}deg`, scale: "0.92" }}>
        <g transform={`scale(${1 - 0.08 * wobble(t, at, 26, 6)} ${1 + 0.1 * wobble(t, at, 26, 6)})`}>
          <Body kind={index} />
          <Eyes y={-42} gap={84} r={29} look={[-from, 0.2]} seed={index + 1} />
          <Jaws y={56} open={open} />
        </g>
      </svg>
      <div style={{ position: "absolute", left: 540 + from * 210 - 220, width: 440, top: (index === 2 ? 655 : 595) - 30 * ramp(t, at, 0.9), textAlign: "center", fontSize: 88, fontWeight: 800, letterSpacing: "-0.03em", color: tone, scale: `${tag}`, rotate: `${from * 5}deg`, opacity: 1 - tagGone }}>−{peso(cost)}</div>
    </>
  );
};

const Crumbs: React.FC = () => {
  const t = useTime();
  return (
    <>
      {BITES.flatMap((at, b) => {
        const age = t - at;
        if (age < 0 || age > 0.9) return [];
        const s = coinR(at) / 150;
        const ox = coinX(at) + biteSpots[b][0] * s;
        const oy = coinY(at) + biteSpots[b][1] * s;
        return Array.from({ length: 18 }, (_, i) => {
          const r = (k: string) => random(`crumb${b}${i}${k}`);
          const px = ox + (r("x") - 0.5) * 900 * age;
          const py = oy - (240 + r("y") * 640) * age + 1700 * age * age;
          const size = 12 + r("s") * 24;
          return <div key={`${b}-${i}`} style={{ position: "absolute", left: px, top: py, width: size, height: size, borderRadius: "38%", background: i % 3 ? color.amber : "#E8962C", rotate: `${r("r") * 720 * age}deg`, opacity: 1 - age / 0.9 }} />;
        });
      })}
    </>
  );
};

/** One number for the whole story: it falls with every bite, then flies up to become the answer. */
const Counter: React.FC = () => {
  const t = useTime();
  if (t > T.tempt + 0.3) return null;
  const amount = kf(t, [[0, 9000], [0.75, 15000, out], [BITES[0], 15000], [BITES[0] + 0.4, 7500, out], [BITES[1], 7500], [BITES[1] + 0.4, 4180, out], [BITES[2], 4180], [BITES[2] + 0.4, 680, out]]);
  const y = kf(t, [[0, 1235], [T.bites, 1235], [T.bites + 0.4, 1200], [T.broke, 1200], [T.broke + 0.5, 1150], [T.swarm + 0.1, 1150], [T.app, 1000], [T.app + 0.55, 1000], [T.app + 1.1, 265, out]]);
  const size = kf(t, [[0, 0.92], [0.35, 1, back], [T.broke, 1], [T.broke + 0.4, 0.82], [T.swarm, 0.82], [T.swarm + 0.35, 0], [T.app + 0.55, 0], [T.app + 1.1, 1.62, out], [T.tempt, 1.62], [T.tempt + 0.25, 0, fall]]);
  const kick = BITES.reduce((sum, at) => sum + 14 * wobble(t, at, 40, 8), 0);
  const tone = t < T.bites + 0.15 || t > T.broke + 0.15 ? color.ink : inkDark;
  return <div style={{ position: "absolute", left: 0, right: 0, top: y, textAlign: "center", fontSize: 140, fontWeight: 800, letterSpacing: "-0.04em", lineHeight: 1, color: tone, scale: `${size}`, translate: `${kick}px 0px` }}>{peso(amount)}</div>;
};

// ---------------------------------------------------------------- Everything your money is spread over

const papers = ["GCash ₱420", "Maya ₱180", "Landbank ₱80", "Load ₱299", "Electricity", "Wi-Fi", "Loan", "Grab ₱185", "Due today", "Rent", "Groceries", "Receipt", "Water", "Lunch ₱140", "Payday?", "Transfer fee"];
const paperTones = ["#F3F2EF", "#7DB3F5", "#FCBA59", "#61D194", "#B4A6FF", "#FF9D8F"];

const Swarm: React.FC = () => {
  const t = useTime();
  if (t < T.swarm - 0.1 || t > T.app + 0.1) return null;
  const pull = ramp(t, T.app - 0.95, 0.88, Easing.in(Easing.cubic));
  return (
    <>
      {Array.from({ length: 44 }, (_, i) => {
        const r = (k: string) => random(`paper${i}${k}`);
        const enter = ramp(t, T.swarm - 0.05 + r("d") * 0.7, 0.9);
        const depth = 0.55 + r("z") * 0.85;
        const spin = (t - T.swarm) * (0.9 + (1 - r("z")) * 0.7) + pull * 2.6;
        const angle = r("a") * Math.PI * 2 + spin;
        const reach = (1500 - 1500 * enter + 300 + r("q") * 560) * (1 - pull);
        const x = 540 + Math.cos(angle) * reach * 0.82;
        const y = 950 + Math.sin(angle) * reach * 1.05;
        const size = depth * (1 - pull * 0.88);
        const blur = depth > 1.2 ? (depth - 1.2) * 14 : depth < 0.75 ? (0.75 - depth) * 14 : 0;
        return (
          <div key={i} style={{ position: "absolute", left: x - 150, top: y - 46, width: 300, height: 92, borderRadius: 24, background: paperTones[i % 6], color: inkDark, fontSize: 38, fontWeight: 700, letterSpacing: "-0.02em", display: "flex", alignItems: "center", justifyContent: "center", scale: `${size}`, rotate: `${(r("t") - 0.5) * 44 + Math.sin(t * 3 + i) * 7 + pull * 200}deg`, opacity: enter * (y < 680 && pull < 0.3 ? 0.13 : 1), filter: `blur(${blur}px)`, zIndex: Math.round(depth * 10) }}>
            {papers[i % papers.length]}
          </div>
        );
      })}
    </>
  );
};

// ---------------------------------------------------------------- The app

const AppReveal: React.FC = () => {
  const t = useTime();
  if (t < T.app - 0.08 || t > T.tempt + 0.6) return null;
  const width = 820;
  const enter = ramp(t, T.app - 0.05, 0.75, out);
  const glide = kf(t, [[T.app + 0.25, 0], [T.app + 1.05, 1]]);
  const drift = (t - T.app) * 9;
  const ring = ramp(t, T.app + 1, 0.55);
  const top = 420 - 480 * glide - drift;
  const leave = ramp(t, T.tempt - 0.12, 0.42, fall);
  return (
    <AbsoluteFill style={{ translate: `0px ${leave * 1500}px`, maskImage: glide > 0.4 ? "linear-gradient(to bottom, transparent 640px, black 800px)" : undefined }}>
      <div style={{ position: "absolute", left: 130, top, scale: `${0.12 + 0.88 * enter + 0.05 * ramp(t, T.app + 1.1, 1.9, inOut)}`, rotate: `${(1 - enter) * -24 + Math.sin(t * 1.6) * 1.1 + leave * 14}deg`, transformOrigin: "50% 28%" }}>
        <Phone file={screens.phoneOverview} width={width} tilt={(1 - enter) * 70 + Math.sin(t * 1.7) * 7}>
          <svg viewBox="0 0 684 223" style={{ position: "absolute", left: 18, top: 1007, width: 684, height: 223, overflow: "visible" }}>
            <rect x={3} y={3} width={678} height={217} rx={52} fill="none" stroke={color.gain} strokeWidth={8 + 5 * Math.abs(wobble(t, T.app + 2.29, 14, 4))} pathLength={1} strokeDasharray={1} strokeDashoffset={1 - ring} strokeLinecap="round" opacity={ring > 0.01 ? 1 : 0} />
          </svg>
        </Phone>
      </div>
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------- The temptation

const Earbuds: React.FC = () => {
  const t = useTime();
  if (t < T.tempt + 0.3 || t > T.logo + 0.2) return null;
  const at = PAUSE;
  const x = kf(t, [[T.tempt + 0.3, 1400], [T.tempt + 0.85, 740, out], [T.logo - 0.35, 740], [T.logo, 1400, fall]]);
  const asleep = t > at;
  const shimmy = asleep ? 0 : Math.sin(t * 15) * 7;
  const stamp = ramp(t, at - 0.12, 0.4, back);
  const drain = ramp(t, at + 0.1, 1.2, inOut);
  const nap = asleep ? Math.sin((t - at) * 3) * 0.02 : 0;
  return (
    <>
      <svg viewBox="-200 -220 400 440" style={{ position: "absolute", left: x - 200, top: 770, width: 400, height: 440, overflow: "visible", rotate: `${shimmy}deg` }}>
        <g transform={`scale(${1 - nap} ${1 + nap - 0.12 * wobble(t, at, 26, 7)})`}>
          <g transform={`translate(0 ${asleep ? kf(t, [[at, 0], [at + 0.15, 46, fall]]) : Math.sin(t * 15) * 5})`}>
            {[-1, 1].map((s) => (
              <g key={s} transform={`translate(${s * 42} -86)`}>
                <rect x={-13} y={0} width={26} height={80} rx={13} fill="#E4E6EC" />
                <circle r={31} fill="#fff" />
                <circle cx={-s * 8} r={11} fill="#C3C7D2" />
              </g>
            ))}
          </g>
          <rect x={-112} y={-46} width={224} height={164} rx={62} fill="#fff" />
          <path d="M-112 4 H112" stroke="#D5D8E0" strokeWidth={5} />
          <Eyes y={36} gap={76} r={23} look={[-1, 0]} mode={asleep ? "asleep" : "open"} seed={5} />
          <Mouth y={76} smile={1} open={asleep ? 0.3 : 0} w={19} />
        </g>
        {stamp > 0 ? (
          <g transform={`scale(${2 - stamp}) rotate(-90)`} opacity={Math.min(1, stamp)}>
            <circle r={188} fill="none" stroke="rgba(23,24,28,0.16)" strokeWidth={26} />
            <circle r={188} fill="none" stroke={inkDark} strokeWidth={26} strokeLinecap="round" pathLength={1} strokeDasharray={1} strokeDashoffset={drain * 0.3} />
          </g>
        ) : null}
      </svg>
      {!asleep ? <div style={{ position: "absolute", left: x - 130, top: 1205, width: 260, textAlign: "center", fontSize: 58, fontWeight: 800, color: inkDark, rotate: `${-shimmy / 2}deg` }}>₱2,490</div> : null}
      {asleep ? <div style={{ position: "absolute", left: x - 130, top: 1205, width: 260, textAlign: "center", fontSize: 72, fontWeight: 800, letterSpacing: "-0.03em", color: inkDark, scale: `${stamp}` }}>{48 - Math.round(drain * 14)}h</div> : null}
      {asleep ? [0, 1, 2].map((i) => {
        const p = ((t - at) * 0.8 + i / 3) % 1;
        return <div key={i} style={{ position: "absolute", left: 830 + p * 60 + Math.sin(p * 8) * 14, top: 800 - p * 130, fontSize: 40 + p * 36, fontWeight: 800, color: inkDark, opacity: Math.sin(p * Math.PI) * ramp(t, at + 0.2, 0.3) * (1 - ramp(t, T.logo - 0.4, 0.2)) }}>z</div>;
      }) : null}
    </>
  );
};

// ---------------------------------------------------------------- The end card

const Logo: React.FC = () => {
  const t = useTime();
  if (t < T.logo + 0.08) return null;
  const turn = Math.abs(Math.cos(flip(t) * Math.PI));
  const float = Math.sin((t - T.logo) * 2.4) * 9 * ramp(t, T.logo + 0.6, 0.6);
  const peek = kf(t, [[T.logo + 1.15, 0], [T.logo + 1.6, 1, back]]);
  const pill = ramp(t, T.logo + 2.75, 0.55, back);
  const beat = t - T.logo - 1.9;
  const hop = beat > 0 ? Math.abs(Math.sin((beat * Math.PI) / (BAR / 4))) * (Math.floor(beat / (BAR / 2)) % 2 ? 0 : 1) : 0;
  const shine = ((t - T.logo) * 62) % 170;
  const burst = ramp(t, T.logo + 0.3, 0.9);
  return (
    <>
      {Array.from({ length: 22 }, (_, i) => {
        const a = (i / 22) * Math.PI * 2 + random(`b${i}`) * 0.3;
        const d = burst * (260 + random(`d${i}`) * 420);
        const s = 14 + random(`s${i}`) * 22;
        return <div key={i} style={{ position: "absolute", left: 540 + Math.cos(a) * d - s / 2, top: 560 + Math.sin(a) * d + burst * burst * 160 - s / 2, width: s, height: s, borderRadius: i % 2 ? 99 : 6, rotate: `${burst * 400}deg`, background: [color.amber, color.gain, color.tint][i % 3], opacity: burst > 0 ? 1 - burst : 0 }} />;
      })}
      <svg viewBox="-100 -100 200 200" style={{ position: "absolute", left: 462 + peek * 92, top: 480 - peek * 143 + float * 1.6 - hop * 70, width: 150, height: 150, overflow: "visible", rotate: `${12 + Math.sin(t * 4) * 7}deg` }}>
        <circle r={92} fill="#F5A93B" />
        <circle r={75} fill={color.amber} stroke="#E8962C" strokeWidth={5} />
        <Eyes y={-24} gap={56} r={21} look={[Math.sin(t * 1.7), 0.6]} />
      </svg>
      <div style={{ position: "absolute", left: 410, top: 430 + float, scale: `${turn} 1` }}>
        <AppIcon size={260} />
      </div>
      <Words text="CashSnap" from={T.logo + 0.3} to={99} y={735} size={158} />
      <Words text="Know your number before payday." from={T.logo + 0.95} to={99} y={925} size={70} accent="number" />
      <div style={{ position: "absolute", left: 0, right: 0, top: 1140, display: "flex", justifyContent: "center", scale: `${pill * (1 + 0.018 * Math.sin(t * 5))}` }}>
        <div style={{ position: "relative", overflow: "hidden", background: color.gain, color: "#0C2A1A", borderRadius: 99, padding: "30px 70px", fontSize: 60, fontWeight: 800, letterSpacing: "-0.02em" }}>
          <div style={{ position: "absolute", inset: 0, background: `linear-gradient(105deg, transparent ${shine - 22}%, rgba(255,255,255,0.45) ${shine}%, transparent ${shine + 22}%)` }} />
          Free on GitHub
        </div>
      </div>
      <Words text="Build it with your Mac" from={T.logo + 3} to={99} y={1300} size={44} tone={color.muted} />
    </>
  );
};

// ---------------------------------------------------------------- Color, dust and camera

const wipes: { at: number; tone: string; x: number; y: number }[] = [
  { at: T.bites - 0.12, tone: cream, x: 540, y: 930 },
  { at: T.broke - 0.02, tone: night, x: 540, y: 930 },
  { at: T.tempt, tone: "#6FDBA0", x: 800, y: 900 },
  { at: T.logo - 0.05, tone: night, x: 540, y: 650 },
];

const Backdrop: React.FC = () => {
  const t = useTime();
  const light = (t > T.bites && t < T.broke) || (t > T.tempt && t < T.logo);
  const glow = ramp(t, T.app, 0.5) * (1 - ramp(t, T.tempt, 0.4));
  return (
    <>
      <AbsoluteFill style={{ background: color.action }} />
      {wipes.map(({ at, tone, x, y }) => {
        const p = ramp(t, at, 0.62, inOut);
        return p > 0 ? <AbsoluteFill key={at} style={{ background: tone, clipPath: `circle(${p * 1500}px at ${x}px ${y}px)` }} /> : null;
      })}
      <AbsoluteFill style={{ opacity: glow, background: `radial-gradient(60% 40% at 50% 48%, rgba(97,209,148,0.24), transparent 70%)` }} />
      {Array.from({ length: 20 }, (_, i) => {
        const r = (k: string) => random(`dust${i}${k}`);
        const size = 14 + r("s") * 46;
        const party = t < T.bites ? 5 : 1;
        const y = (((r("y") * 2100 + t * (50 + r("v") * 90) * party) % 2100) + 2100) % 2100;
        return <div key={i} style={{ position: "absolute", left: r("x") * 1080 + Math.sin(t * 1.3 + i) * 36, top: y - 90, width: size, height: size, borderRadius: 99, background: light ? "#F2A63A" : color.amber, opacity: (t < T.bites ? 0.8 : light ? 0.3 : 0.16) * (0.4 + r("o") * 0.6) }} />;
      })}
    </>
  );
};

const Camera: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const t = useTime();
  const hit = [...BITES, PAUSE].reduce((sum, at) => sum + wobble(t, at, 48, 9), 0) + 0.7 * wobble(t, T.app, 40, 7);
  const push = kf(t, [[0, 1.08], [0.7, 1, out], [T.bites, 1], [T.broke, 1.05], [T.broke + 0.5, 1, out], [T.swarm, 1.03], [T.app - 0.1, 1.12, fall], [T.app + 0.4, 1, out]]);
  return <AbsoluteFill style={{ scale: `${push + Math.abs(hit) * 0.02}`, translate: `${hit * 16 + Math.sin(t * 0.9) * 6}px ${hit * 10 + Math.cos(t * 1.1) * 7}px`, rotate: `${hit * 0.7}deg` }}>{children}</AbsoluteFill>;
};

const Sample: React.FC = () => {
  const t = useTime();
  const seen = ramp(t, T.app + 1, 0.3) * (1 - ramp(t, T.logo - 0.3, 0.2));
  const light = t > T.tempt + 0.2;
  return <div style={{ position: "absolute", left: 0, right: 0, top: light ? 1350 : 575, textAlign: "center", fontSize: 34, fontWeight: 500, color: light ? "#1D4A33" : color.muted, opacity: seen * (Math.abs(t - T.tempt - 0.2) < 0.2 ? 0 : 1) }}>Sample data</div>;
};

// ---------------------------------------------------------------- Sound

const cues: [time: number, clip: string, volume: number, rate?: number][] = [
  [0.16, "sub-reveal", 0.6], [0.2, "ui-pop", 0.5, 0.8], [0.9, "ui-pop", 0.35, 0.95],
  [T.bites - 0.14, "whoosh-soft", 0.45],
  ...BITES.flatMap((at, i): [number, string, number, number?][] => [[at - 0.62, "whoosh-crisp", 0.35, 0.95 + i * 0.06], [at, "ui-pop", 0.9, 0.55 + i * 0.05], [at + 0.13, "ui-tick", 0.6, 0.7], [at + 0.36, "ui-tick", 0.45, 0.8]]),
  [T.broke - 0.05, "whoosh-soft", 0.55, 0.8], [T.broke + 0.55, "ui-pop", 0.45, 0.7],
  [T.swarm, "whoosh-soft", 0.4], [T.swarm + 0.5, "whoosh-crisp", 0.25], [T.swarm + 1, "whoosh-crisp", 0.25, 1.1], [T.app - 0.6, "whoosh-soft", 0.6, 1.15],
  [T.app, "sub-reveal", 0.8], [T.app + 0.92, "ui-pop", 0.5, 1.05], [T.app + 1.05, "wifi-sync-chime", 0.4],
  [T.tempt - 0.05, "whoosh-crisp", 0.5], [T.tempt + 0.55, "ui-pop", 0.5, 0.9], [T.tempt + 0.8, "ui-tick", 0.5, 1.2], [PAUSE - 0.03, "ui-pop", 0.8, 0.65],
  [T.logo - 0.4, "whoosh-crisp", 0.5, 1.1], [T.logo + 0.15, "outro-shimmer", 0.5], [T.logo + 1.2, "ui-pop", 0.35, 1.25], [T.logo + 2.78, "ui-pop", 0.45, 1.05],
];

/** Each spoken line: when it plays, and where it sits in public/audio/voice/flow-ad-english.mp3 (ElevenLabs, voice "Jepoy"). */
const voice: [time: number, from: number, to: number, line: string][] = [
  [0.15, 0.02, 1.28, "It's payday!"],
  [2.15, 1.94, 3.04, "Rent took a bite."],
  [3.58, 3.62, 4.64, "Bills took a bite."],
  [4.85, 5.21, 6.47, "Food delivery, too."],
  [6.2, 7.05, 7.4, "(sigh)"],
  [6.65, 7.66, 8.94, "And you're broke again."],
  [8.32, 9.55, 11.75, "Money here, bills there..."],
  [11.15, 12.23, 14.32, "CashSnap shows what's safe to spend today."],
  [14.1, 14.78, 15.45, "Tempted?"],
  [PAUSE - 0.05, 15.87, 17.43, "Pause it for 48 hours."],
  [T.logo + 0.3, 17.81, 18.3, "CashSnap."],
  [T.logo + 1, 18.68, 20.3, "Know your number before payday."],
  [T.logo + 2.8, 20.76, 21.68, "Free on GitHub."],
];
/** The generated music is as loud as the voice, so it plays low throughout and lower still under each line. */
const MUSIC = 0.3;
/** The music steps back while someone is talking. */
const underVoice = (t: number) => MUSIC * (1 - 0.55 * Math.max(...voice.map(([at, from, to]) => Math.min(ramp(t, at - 0.15, 0.15, inOut), 1 - ramp(t, at + to - from, 0.3, inOut)))));

/** The demo's music from its groove, so its lift (28 s in) lands on the app. Three bars later it jumps to its last chord (37 s in). */
const Sound: React.FC = () => {
  const f = (s: number) => Math.round(s * FLOW_FPS);
  const music = staticFile("audio/bgm-cashsnap.mp3");
  return (
    <>
      <Sequence name="Music" durationInFrames={f(T.logo)} layout="none">
        <Audio src={music} trimBefore={f(28 - T.app)} volume={(n) => underVoice(n / FLOW_FPS) * Math.min(1, n / 6, (f(T.logo) - n) / 3)} />
      </Sequence>
      <Sequence name="Music: last chord" from={f(T.logo)} layout="none">
        <Audio src={music} trimBefore={f(37)} volume={(n) => underVoice(T.logo + n / FLOW_FPS) * Math.min(1, Math.max(0, (f(END - T.logo) - 1 - n) / 60))} />
      </Sequence>
      {cues.map(([time, clip, volume, rate = 1], i) => (
        <Sequence key={i} name={clip} from={f(time)} layout="none">
          <Audio src={staticFile(`audio/sfx/${clip}.wav`)} volume={volume * 0.45} playbackRate={rate} />
        </Sequence>
      ))}
      {voice.map(([time, from, to, line]) => (
        <Sequence key={line} name={`Voice: ${line}`} from={f(time - 0.04)} durationInFrames={f(to - from + 0.28)} layout="none">
          <Audio src={staticFile("audio/voice/flow-ad-english.mp3")} trimBefore={f(from - 0.04)} volume={(n) => 0.95 * Math.min(1, n / 2, (f(to - from + 0.28) - n) / 6)} />
        </Sequence>
      ))}
    </>
  );
};

export const FlowAd: React.FC = () => (
  <AbsoluteFill style={{ background: night, color: color.ink, fontFamily: font, fontVariantNumeric: "tabular-nums", WebkitFontSmoothing: "antialiased", overflow: "hidden" }}>
    <Camera>
      <Backdrop />
      <Words text="It's payday!" from={-1} to={T.bites - 0.2} y={285} size={170} accent="payday!" />
      {biters.map(({ at, words, accent, tone }, i) => (
        <Words key={words} text={words} from={i ? at - 0.62 : T.bites + 0.15} to={i === 2 ? T.broke - 0.2 : BITES[i + 1] - 0.88} y={340} size={122} tone={inkDark} accent={accent} accentTone={tone} />
      ))}
      <Words text="And you're broke again." from={T.broke + 0.25} to={T.swarm - 0.1} y={360} size={128} accent="broke" />
      <AbsoluteFill style={{ isolation: "isolate" }}>
        <Swarm />
      </AbsoluteFill>
      <Words text="Money here. Bills there." from={T.swarm + 0.25} to={T.app - 0.7} y={340} size={128} />
      <AppReveal />
      <Counter />
      <Words text="safe to spend today" from={T.app + 0.85} to={T.tempt - 0.2} y={478} size={72} tone={color.gain} />
      <Words text="Tempted?" from={T.tempt + 0.3} to={PAUSE - 0.3} y={420} size={170} tone={inkDark} />
      <Words text="Pause it for 48 hours." from={PAUSE - 0.05} to={T.logo - 0.4} y={370} size={140} tone={inkDark} />
      <Earbuds />
      {biters.map((_, i) => <Biter key={i} index={i} />)}
      <Coin />
      <Crumbs />
      <Logo />
      <Sample />
    </Camera>
    <Sound />
  </AbsoluteFill>
);
