import React from "react";
import { Audio } from "@remotion/media";
import { AbsoluteFill, interpolate, Sequence, staticFile } from "remotion";
import { Phone } from "./devices/Phone";
import { OVERLAP, Rise, Scene, useProgress, useSettle } from "./motion";
import { screens } from "./screens";
import { color, font } from "./theme";
import { start as demo, type Cue } from "./timing";
import { AppIcon } from "./ui";

// The 15-second vertical ad (1080 × 1920). TikTok and Reels cover the top 270 px, the bottom 480 px
// and the right 140 px, so everything that must be read stays inside those.

const at = { hook: 0, question: 75, reveal: 135, vault: 255, end: 345, stop: 450 };
export const adDuration = at.stop;

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;
const SAFE_TOP = 270;

const Big: React.FC<{ size?: number; children: React.ReactNode }> = ({ size = 124, children }) => (
  <div style={{ fontSize: size, fontWeight: 700, letterSpacing: "-0.03em", lineHeight: 1.04, textWrap: "balance" }}>{children}</div>
);

const Sample: React.FC = () => <div style={{ fontSize: 34, color: color.muted }}>Sample data</div>;

/** Centered on what the apps leave uncovered, not on the whole frame. */
const Middle: React.FC<{ children: React.ReactNode }> = ({ children }) => (
  <AbsoluteFill style={{ padding: `${SAFE_TOP}px 140px 480px`, alignItems: "center", justifyContent: "center", textAlign: "center" }}>{children}</AbsoluteFill>
);

/** The headline is on screen from the first frame, which is also the thumbnail. */
const Hook: React.FC = () => {
  const settle = useSettle(0, 0.5);
  return (
    <Middle>
      <div style={{ scale: `${1.06 - 0.06 * settle}` }}>
        <Big size={168}>Petsa de peligro.</Big>
      </div>
      <Rise delay={16} style={{ marginTop: 52, fontSize: 68, color: color.muted }}>
        Payday is tomorrow.
      </Rise>
    </Middle>
  );
};

const Question: React.FC = () => (
  <Middle>
    <Rise delay={2} y={36}>
      <Big size={128}>How much can you still spend today?</Big>
    </Rise>
  </Middle>
);

const PHONE = 820;
const FIRST_TOP = 720;
/** Brings the payday card, 1019 px down the screenshot, under the number. */
const LAST_TOP = -60;

const Reveal: React.FC = () => {
  const enter = useSettle(0, 0.7);
  const glide = useSettle(20, 0.9);
  const ring = useSettle(44, 0.5);
  const top = FIRST_TOP + (LAST_TOP - FIRST_TOP) * glide + (1 - enter) * 700;
  return (
    <AbsoluteFill>
      <AbsoluteFill style={{ maskImage: "linear-gradient(to bottom, transparent 690px, black 850px)" }}>
        <div style={{ position: "absolute", left: (1080 - PHONE) / 2, top }}>
          <Phone file={screens.phoneOverview} width={PHONE}>
            <div style={{ position: "absolute", left: 24, top: 1013, width: 672, height: 211, borderRadius: 50, border: `6px solid ${color.gain}`, boxSizing: "border-box", opacity: ring, scale: `${1.05 - 0.05 * ring}` }} />
          </Phone>
        </div>
      </AbsoluteFill>
      <div style={{ position: "absolute", top: SAFE_TOP, left: 140, right: 140, textAlign: "center" }}>
        <Rise delay={0} y={40}>
          <Big size={230}>₱680</Big>
        </Rise>
        <Rise delay={8} y={16} style={{ marginTop: 8, fontSize: 62, fontWeight: 600, color: color.gain }}>
          safe to spend today
        </Rise>
        <Rise delay={14} y={0} style={{ marginTop: 18 }}>
          <Sample />
        </Rise>
      </div>
    </AbsoluteFill>
  );
};

const Vault: React.FC = () => {
  const drawn = useProgress(22, 52);
  return (
    <Middle>
      <Rise delay={2} y={36}>
        <Big size={112}>
          Tempted?
          <br />
          Pause it
          <br />
          for 48 hours.
        </Big>
      </Rise>
      <Rise delay={14} y={70} style={{ marginTop: 72, width: "100%", boxSizing: "border-box", background: color.surface, border: `2px solid ${color.line}`, borderRadius: 56, padding: "56px 48px", boxShadow: "0 30px 60px rgba(0,0,0,0.35)" }}>
        <div style={{ position: "relative", width: 230, height: 230, margin: "0 auto" }}>
          <svg width={230} height={230} viewBox="0 0 100 100" style={{ rotate: "-90deg", display: "block" }}>
            <circle cx="50" cy="50" r="45" fill="none" stroke={color.fill} strokeWidth="8" />
            <circle cx="50" cy="50" r="45" fill="none" stroke={color.amber} strokeWidth="8" strokeLinecap="round" pathLength={1} strokeDasharray={1} strokeDashoffset={1 - drawn} opacity={drawn > 0.01 ? 1 : 0} />
          </svg>
          <div style={{ position: "absolute", inset: 0, display: "flex", alignItems: "center", justifyContent: "center", fontSize: 72, fontWeight: 700 }}>48h</div>
        </div>
        <div style={{ marginTop: 40, fontSize: 52, fontWeight: 600 }}>Wireless earbuds</div>
        <div style={{ marginTop: 8, fontSize: 46, color: color.muted }}>₱2,490.00</div>
      </Rise>
      <Rise delay={24} y={0} style={{ marginTop: 28 }}>
        <Sample />
      </Rise>
    </Middle>
  );
};

/** Settled about two seconds before the end. */
const EndCard: React.FC = () => (
  <Middle>
    <Rise delay={2} y={20}>
      <AppIcon size={210} />
    </Rise>
    <Rise delay={5} style={{ marginTop: 20 }}>
      <Big size={140}>CashSnap</Big>
    </Rise>
    <Rise delay={10} style={{ marginTop: 36, fontSize: 66, fontWeight: 600, letterSpacing: "-0.02em", lineHeight: 1.15, textWrap: "balance" }}>
      Know your number before payday.
    </Rise>
    <Rise delay={16} style={{ marginTop: 76, border: `3px solid ${color.gain}`, background: "rgba(97,209,148,0.10)", color: color.gain, borderRadius: 99, padding: "28px 64px", fontSize: 56, fontWeight: 700 }}>
      Free on GitHub
    </Rise>
    <Rise delay={20} y={16} style={{ marginTop: 32, fontSize: 42, color: color.muted }}>
      Build it with your Mac
    </Rise>
  </Middle>
);

const scenes = [
  { name: "1 Hook", from: at.hook, to: at.question, body: Hook },
  { name: "2 Question", from: at.question, to: at.reveal, body: Question },
  { name: "3 Reveal", from: at.reveal, to: at.vault, body: Reveal },
  { name: "4 Vault", from: at.vault, to: at.end, body: Vault },
  { name: "5 End card", from: at.end, to: at.stop, body: EndCard },
];

const cues: Cue[] = [
  { frame: at.hook, clip: "sub-reveal", volume: 0.7, label: "Petsa de peligro" },
  { frame: at.question - 6, clip: "whoosh-soft", volume: 0.5, label: "Cut to the question" },
  { frame: at.reveal - 6, clip: "whoosh-crisp", volume: 0.45, label: "Cut to the reveal" },
  { frame: at.reveal + 46, clip: "ui-pop", volume: 0.5, label: "Ring on the payday card" },
  { frame: at.vault - 6, clip: "whoosh-soft", volume: 0.5, label: "Cut to the vault" },
  { frame: at.vault + 16, clip: "ui-pop", volume: 0.5, rate: 1.04, label: "Vault card" },
  { frame: at.end - 6, clip: "whoosh-soft", volume: 0.45, label: "Cut to the end card" },
  { frame: at.end + 5, clip: "outro-shimmer", volume: 0.5, label: "CashSnap" },
];

/** The demo's music drops as its second scene starts. Starting late puts that drop on the reveal. */
const MUSIC_SKIP = demo.overview - at.reveal;

export const Ad: React.FC = () => (
  <AbsoluteFill
    style={{
      background: `radial-gradient(90% 60% at 50% 0%, rgba(74,104,140,0.20), transparent 70%), radial-gradient(70% 45% at 50% 100%, rgba(97,209,148,0.06), transparent 70%), ${color.background}`,
      color: color.ink,
      fontFamily: font,
      fontVariantNumeric: "tabular-nums",
      WebkitFontSmoothing: "antialiased",
    }}
  >
    {scenes.map(({ name, from, to, body: Body }, index) => {
      const last = index === scenes.length - 1;
      return (
        <Sequence key={name} name={name} from={from} durationInFrames={to - from + (last ? 0 : OVERLAP)}>
          <Scene length={to - from} first={index === 0} last={last}>
            <Body />
          </Scene>
        </Sequence>
      );
    })}
    <Audio name="Music" src={staticFile("audio/bgm-cashsnap.mp3")} trimBefore={MUSIC_SKIP} volume={(frame) => interpolate(frame, [0, 6, at.stop - 45, at.stop - 1], [0, 1, 1, 0], clamp)} />
    {cues.map(({ frame, clip, volume, rate = 1, label }) => (
      <Sequence key={`${frame}-${clip}`} name={`${clip}: ${label}`} from={frame} layout="none">
        <Audio src={staticFile(`audio/sfx/${clip}.wav`)} volume={volume} playbackRate={rate} />
      </Sequence>
    ))}
  </AbsoluteFill>
);
