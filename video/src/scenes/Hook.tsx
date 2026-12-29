import React from "react";
import { AbsoluteFill } from "remotion";
import { Rise } from "../motion";
import { color, useLayout } from "../theme";
import { beats } from "../timing";
import { AppIcon } from "../ui";

export const Hook: React.FC = () => {
  const { pick } = useLayout();
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", textAlign: "center", padding: pick("0 80px", "0 200px") }}>
      <Rise delay={2} y={14} style={{ fontSize: pick(50, 48), color: color.muted, lineHeight: 1.25, textWrap: "balance" }}>
        Most money apps charge $100/year to judge your past.
      </Rise>
      <Rise delay={beats.hook.reveal} y={44} style={{ marginTop: pick(56, 44), fontSize: pick(98, 96), fontWeight: 700, letterSpacing: "-0.03em", lineHeight: 1.04, textWrap: "balance" }}>
        I built a calm, open‑source alternative.
      </Rise>
      <Rise delay={beats.hook.badge} y={14} style={{ marginTop: pick(84, 60), display: "flex", alignItems: "center", gap: 18, fontSize: pick(46, 42), fontWeight: 600 }}>
        <AppIcon size={pick(84, 76)} />
        CashSnap
      </Rise>
      <Rise delay={beats.hook.chips} y={14} style={{ marginTop: 28, display: "flex", gap: 14 }}>
        {["SwiftUI", "SwiftData", "iPhone + MacBook"].map((label) => (
          <div key={label} style={{ fontSize: pick(31, 28), color: color.muted, border: `1.5px solid ${color.line}`, borderRadius: 99, padding: "12px 26px" }}>
            {label}
          </div>
        ))}
      </Rise>
    </AbsoluteFill>
  );
};
