import React from "react";
import icon from "../../Pitaka/Assets.xcassets/AppIcon.appiconset/mac-512.png";
import { Img } from "remotion";
import { color, useLayout } from "./theme";
import { Rise } from "./motion";

export const AppIcon: React.FC<{ size: number }> = ({ size }) => <Img src={icon} style={{ width: size, height: size, display: "block" }} />;

export const Headline: React.FC<{ children: React.ReactNode; sub?: React.ReactNode; delay?: number; align?: "left" | "center" }> = ({ children, sub, delay = 4, align = "center" }) => {
  const { pick } = useLayout();
  return (
    <div style={{ textAlign: align }}>
      <Rise delay={delay} style={{ fontSize: pick(80, 76), fontWeight: 700, letterSpacing: "-0.028em", lineHeight: 1.06, textWrap: "balance" }}>
        {children}
      </Rise>
      {sub ? (
        <Rise delay={delay + 12} y={16} style={{ marginTop: 20, fontSize: pick(34, 31), color: color.muted, lineHeight: 1.3, textWrap: "balance" }}>
          {sub}
        </Rise>
      ) : null}
    </div>
  );
};

export const Check: React.FC<{ size: number; progress: number; tone?: string }> = ({ size, progress, tone = color.gain }) => (
  <svg width={size} height={size} viewBox="0 0 40 40" style={{ flexShrink: 0 }}>
    <circle cx="20" cy="20" r="19" fill={tone} opacity={0.18 * progress} />
    <path d="M11.5 20.5 L17.5 26.5 L29 14.5" fill="none" stroke={tone} strokeWidth="3.6" strokeLinecap="round" strokeLinejoin="round" pathLength={1} strokeDasharray={1} strokeDashoffset={1 - progress} opacity={progress > 0.01 ? 1 : 0} />
  </svg>
);
