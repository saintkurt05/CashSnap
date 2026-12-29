import React from "react";
import { AbsoluteFill, interpolate, useCurrentFrame } from "remotion";
import { MacBook } from "../devices/MacBook";
import { Phone } from "../devices/Phone";
import { Rise, useProgress, useSettle } from "../motion";
import { screens } from "../screens";
import { color, useLayout } from "../theme";
import { beats } from "../timing";
import { Check, Headline } from "../ui";

/** Pulses that travel both ways between the two devices. */
const Beam: React.FC<{ width: number }> = ({ width }) => {
  const frame = useCurrentFrame();
  const shown = useSettle(beats.sync.beam);
  return (
    <svg width={width} height={90} viewBox={`0 0 ${width} 90`} style={{ opacity: shown, overflow: "visible", display: "block" }}>
      <line x1={0} x2={width} y1={45} y2={45} stroke={color.gain} strokeOpacity={0.3} strokeWidth={4} strokeLinecap="round" strokeDasharray="2 14" />
      {[0, 1, 2, 3].map((i) => {
        const t = ((frame + i * 15) % 60) / 60;
        const x = i % 2 ? width * (1 - t) : width * t;
        return <circle key={i} cx={x} cy={45} r={8} fill={color.gain} opacity={interpolate(t, [0, 0.2, 0.8, 1], [0, 1, 1, 0])} />;
      })}
    </svg>
  );
};

const WiFi: React.FC<{ size: number }> = ({ size }) => {
  const frame = useCurrentFrame();
  return (
    <svg width={size} height={size} viewBox="0 0 48 48" style={{ display: "block" }}>
      <circle cx="24" cy="37" r="3.6" fill={color.gain} />
      {[9, 17, 25].map((r, i) => (
        <path key={r} d={`M ${24 - r * 0.72} ${37 - r * 0.72} A ${r} ${r} 0 0 1 ${24 + r * 0.72} ${37 - r * 0.72}`} fill="none" stroke={color.gain} strokeWidth="4" strokeLinecap="round" opacity={0.35 + 0.65 * Math.max(0, Math.sin((frame / 45) * Math.PI * 2 - i * 0.9))} />
      ))}
    </svg>
  );
};

const Point: React.FC<{ delay: number; children: string }> = ({ delay, children }) => {
  const { pick } = useLayout();
  const drawn = useProgress(delay + beats.sync.check, delay + beats.sync.check + 14);
  return (
    <Rise delay={delay} y={20} style={{ display: "flex", alignItems: "center", gap: pick(24, 16), fontSize: pick(40, 29), whiteSpace: "nowrap", fontWeight: 600, lineHeight: 1.2 }}>
      <Check size={pick(54, 46)} progress={drawn} />
      {children}
    </Rise>
  );
};

export const Sync: React.FC = () => {
  const { pick, wide } = useLayout();
  const mac = useSettle(8, 1.2), phone = useSettle(16, 1.2);
  const gap = pick(76, 170);
  return (
    <AbsoluteFill style={{ alignItems: "center", padding: pick("76px 44px 0", "62px 90px 0") }}>
      <Headline>
        <span style={{ color: color.gain }}>100% Free</span> {wide ? null : <br />}iPhone ↔ Mac Sync.
      </Headline>
      <div style={{ display: "flex", alignItems: "center", marginTop: pick(56, 44) }}>
        <div style={{ opacity: mac, translate: `${(1 - mac) * -90}px 0px` }}>
          <MacBook file={screens.macOverview} width={pick(650, 980)} tilt={5} />
        </div>
        <div style={{ width: gap, margin: pick("0 0 0 -26px", "0 10px 0 -40px"), display: "flex", flexDirection: "column", alignItems: "center" }}>
          <WiFi size={pick(60, 84)} />
          <Beam width={gap} />
        </div>
        <div style={{ opacity: phone, translate: `${(1 - phone) * 90}px 0px`, marginLeft: pick(8, 0) }}>
          <Phone file={screens.phoneSync} width={pick(272, 310)} tilt={-5} />
        </div>
      </div>
      <div style={{ marginTop: pick(74, 54), display: "flex", flexDirection: pick("column", "row"), gap: pick(30, 56), alignSelf: pick("flex-start", "center"), marginLeft: pick(26, 0) }}>
        <Point delay={beats.sync.points[0]}>Zero cloud servers</Point>
        <Point delay={beats.sync.points[1]}>No $99/yr developer account needed</Point>
        <Point delay={beats.sync.points[2]}>Encrypted local Wi-Fi (MultipeerConnectivity)</Point>
      </div>
    </AbsoluteFill>
  );
};
