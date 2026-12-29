import React from "react";
import { AbsoluteFill, interpolate, useCurrentFrame } from "remotion";
import { Rise } from "../motion";
import { color, useLayout } from "../theme";
import { beats } from "../timing";
import { AppIcon } from "../ui";

/** Everything has settled 2.5 seconds before the end, so the replay overlay never cuts anything off. */
export const Outro: React.FC = () => {
  const { pick, wide } = useLayout();
  const frame = useCurrentFrame();
  const shimmer = interpolate(frame, [98, 160], [-40, 140], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", textAlign: "center", padding: pick("0 60px", "0 160px") }}>
      <Rise delay={6} y={20}>
        <AppIcon size={pick(190, 150)} />
      </Rise>
      <Rise delay={beats.outro.title} style={{ marginTop: pick(20, 10), fontSize: pick(132, 118), fontWeight: 700, letterSpacing: "-0.04em", lineHeight: 1 }}>
        CashSnap
      </Rise>
      <Rise delay={26} style={{ marginTop: pick(28, 22), fontSize: pick(58, 52), fontWeight: 600, letterSpacing: "-0.02em" }}>
        Open-Source on GitHub
      </Rise>
      <Rise delay={38} y={16} style={{ marginTop: 16, fontSize: pick(36, 32), color: color.muted }}>
        Fork it &amp; customize with your own Claude
      </Rise>
      <Rise
        delay={beats.outro.teaser}
        style={{
          marginTop: pick(84, 60),
          position: "relative",
          overflow: "hidden",
          borderRadius: pick(48, 99),
          border: `2px solid ${color.gain}`,
          background: "rgba(97,209,148,0.10)",
          padding: pick("32px 48px", "26px 54px"),
          fontSize: pick(48, 42),
          fontWeight: 700,
          letterSpacing: "-0.015em",
          lineHeight: 1.22,
        }}
      >
        <div style={{ position: "absolute", inset: 0, background: `linear-gradient(105deg, transparent ${shimmer - 18}%, rgba(255,255,255,0.20) ${shimmer}%, transparent ${shimmer + 18}%)` }} />
        More updates to come — {wide ? null : <br />}
        <span style={{ color: color.gain }}>v1.0 is just the start.</span>
      </Rise>
      <Rise delay={104} y={16} style={{ marginTop: pick(64, 44), fontSize: pick(33, 30), color: color.muted, lineHeight: 1.6 }}>
        <span style={{ color: color.ink, fontWeight: 600 }}>Next up:</span> {wide ? null : <br />}
        Installment Horizons • Subscription Price-Creep Alerts {wide ? "• " : <br />}Custom Themes
      </Rise>
    </AbsoluteFill>
  );
};
