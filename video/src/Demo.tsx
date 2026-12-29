import React from "react";
import { AbsoluteFill, Sequence } from "remotion";
import { OVERLAP, Scene } from "./motion";
import { Charts } from "./scenes/Charts";
import { Hook } from "./scenes/Hook";
import { Outro } from "./scenes/Outro";
import { Overview } from "./scenes/Overview";
import { RealLife } from "./scenes/RealLife";
import { Sync } from "./scenes/Sync";
import { color, font } from "./theme";
import { start } from "./timing";
import { CashSnapAudioTrack } from "./components/CashSnapAudioTrack";

/** The storyboard. Its frames are in timing.ts. */
export const scenes = [
  { name: "1 Hook", from: start.hook, to: start.overview, body: Hook },
  { name: "2 Overview", from: start.overview, to: start.realLife, body: Overview },
  { name: "3 Real life", from: start.realLife, to: start.charts, body: RealLife },
  { name: "4 Charts", from: start.charts, to: start.sync, body: Charts },
  { name: "5 Sync", from: start.sync, to: start.outro, body: Sync },
  { name: "6 Outro", from: start.outro, to: start.end, body: Outro },
];
export const duration = start.end;

export const Demo: React.FC = () => (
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
    <CashSnapAudioTrack />
  </AbsoluteFill>
);
