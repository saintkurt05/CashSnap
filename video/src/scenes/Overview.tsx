import React from "react";
import { AbsoluteFill } from "remotion";
import { Phone } from "../devices/Phone";
import { Rise, useSettle } from "../motion";
import { screens } from "../screens";
import { color, useLayout } from "../theme";
import { beats } from "../timing";
import { Headline } from "../ui";

const Ring: React.FC<{ delay: number; box: [number, number, number, number]; radius: number }> = ({ delay, box: [x, y, w, h], radius }) => {
  const p = useSettle(delay);
  return <div style={{ position: "absolute", left: x - 6, top: y - 6, width: w + 12, height: h + 12, borderRadius: radius, border: `5px solid ${color.gain}`, boxSizing: "border-box", opacity: p, scale: `${1.05 - 0.05 * p}` }} />;
};

const Pill: React.FC<{ delay: number; big: string; label: string; note: string }> = ({ delay, big, label, note }) => {
  const { pick } = useLayout();
  return (
    <Rise delay={delay} x={36} y={0} style={{ background: color.surface, border: `1.5px solid ${color.line}`, borderRadius: 34, padding: pick("28px 32px", "24px 34px"), boxShadow: "0 24px 50px rgba(0,0,0,0.35)" }}>
      <div style={{ fontSize: pick(58, 54), fontWeight: 700, letterSpacing: "-0.025em", lineHeight: 1.05, whiteSpace: "nowrap" }}>{big}</div>
      <div style={{ fontSize: pick(35, 33), fontWeight: 600, color: color.gain, marginTop: 6 }}>{label}</div>
      <div style={{ fontSize: pick(28, 26), color: color.muted, marginTop: 10, lineHeight: 1.25 }}>{note}</div>
    </Rise>
  );
};

export const Overview: React.FC = () => {
  const { pick } = useLayout();
  const { pills } = beats.overview;
  const glide = useSettle(4, 1.4);
  const phoneWidth = pick(490, 440);
  return (
    <AbsoluteFill>
      <div style={{ position: "absolute", top: pick(76, 120), left: pick(60, 960), width: pick(960, 820) }}>
        <Headline align={pick("center", "left")}>{pick("Know today what’s safe to spend.", "Know what’s safe to spend.")}</Headline>
      </div>
      <div style={{ position: "absolute", left: pick(56, 330), top: pick(296, 64), translate: `0px ${(1 - glide) * 900}px`, opacity: Math.min(1, glide * 2) }}>
        <Phone file={screens.phoneOverview} width={phoneWidth} tilt={8 - 4 * glide}>
          <Ring delay={pills[0] + 4} box={[30, 1019, 660, 199]} radius={48} />
          <Ring delay={pills[2] + 4} box={[38, 1404, 645, 115]} radius={70} />
        </Phone>
      </div>
      <div style={{ position: "absolute", left: pick(588, 960), top: pick(386, 330), width: pick(440, 620), display: "flex", flexDirection: "column", gap: pick(34, 26) }}>
        <Pill delay={pills[0]} big="₱680 / day" label="safe to spend" note="Kinsenas 15th/30th payday math" />
        <Pill delay={pills[1]} big="5.4 months" label="survival runway" note="Liquid reserves ÷ real burn, on the Mac" />
        <Pill delay={pills[2]} big="4 tabs" label="Zero bloat." note="Strictly Overview, Accounts, Bills, Activity" />
      </div>
    </AbsoluteFill>
  );
};
