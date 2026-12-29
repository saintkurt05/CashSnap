import React from "react";
import { AbsoluteFill, interpolate, spring, useCurrentFrame, useVideoConfig } from "remotion";

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

/** Frames two neighbouring scenes share while one dissolves into the next. */
export const OVERLAP = 14;

/** 0 to 1 from `delay`, settling without a bounce. */
export const useSettle = (delay = 0, seconds = 0.9) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();
  return spring({ frame: frame - delay, fps, config: { damping: 200 }, durationInFrames: Math.round(seconds * fps) });
};

export const useProgress = (from: number, to: number) => interpolate(useCurrentFrame(), [from, to], [0, 1], clamp);

export const Rise: React.FC<{ delay?: number; y?: number; x?: number; style?: React.CSSProperties; children: React.ReactNode }> = ({ delay = 0, y = 28, x = 0, style, children }) => {
  const p = useSettle(delay);
  return <div style={{ ...style, opacity: p, translate: `${(1 - p) * x}px ${(1 - p) * y}px` }}>{children}</div>;
};

/** Fades out before the next scene is readable, so two headlines never sit on top of each other. */
export const Scene: React.FC<{ length: number; first?: boolean; last?: boolean; children: React.ReactNode }> = ({ length, first, last, children }) => {
  const frame = useCurrentFrame();
  const shown = first ? 1 : interpolate(frame, [6, OVERLAP + 4], [0, 1], clamp);
  const gone = last ? 0 : interpolate(frame, [length, length + 9], [0, 1], clamp);
  return <AbsoluteFill style={{ opacity: shown * (1 - gone), translate: `0px ${-24 * gone}px` }}>{children}</AbsoluteFill>;
};
