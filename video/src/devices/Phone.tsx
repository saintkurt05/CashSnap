import React from "react";
import { Img, staticFile } from "remotion";
import { hasScreen } from "../screens";
import { Placeholder } from "./Placeholder";

/** An iPhone 13. `width` is the outer width. Children sit on the screen, in screenshot pixels (720 wide). */
export const Phone: React.FC<{ file: string; width: number; tilt?: number; children?: React.ReactNode }> = ({ file, width, tilt = 0, children }) => {
  const bezel = width * 0.036;
  const screen = width - bezel * 2;
  const height = (screen * 1558) / 720;
  return (
    <div style={{ perspective: width * 4 }}>
      <div
        style={{
          width,
          height: height + bezel * 2,
          borderRadius: width * 0.155,
          background: "#050506",
          border: "1.5px solid #4A4C52",
          boxShadow: "0 50px 90px rgba(0,0,0,0.55), 0 12px 30px rgba(0,0,0,0.4), inset 0 0 0 2px #1D1E22",
          boxSizing: "border-box",
          position: "relative",
          transform: `rotateY(${tilt}deg)`,
        }}
      >
        <div style={{ position: "absolute", left: bezel - 1.5, top: bezel - 1.5, width: screen, height, borderRadius: width * 0.122, overflow: "hidden" }}>
          {hasScreen(file) ? <Img src={staticFile(file)} style={{ width: "100%", height: "100%", display: "block" }} /> : <Placeholder u={screen / 390} />}
          <div style={{ position: "absolute", left: 0, top: 0, width: 720, height: 1558, transformOrigin: "0 0", scale: `${screen / 720}` }}>{children}</div>
          {/* The notch, 41% of the screen's width. */}
          <div style={{ position: "absolute", top: -1, left: "29.5%", width: "41%", height: screen * 0.08, background: "#050506", borderRadius: `0 0 ${screen * 0.05}px ${screen * 0.05}px` }} />
        </div>
      </div>
    </div>
  );
};
