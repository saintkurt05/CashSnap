import React from "react";
import { Img, staticFile } from "remotion";
import { hasScreen } from "../screens";
import { Placeholder } from "./Placeholder";

/** A MacBook with one window open. `width` is the base's width. Children sit on the window, in screenshot pixels (1600 wide). */
export const MacBook: React.FC<{ file: string; width: number; tilt?: number; children?: React.ReactNode }> = ({ file, width, tilt = 0, children }) => {
  const lid = width * 0.88;
  const bezel = lid * 0.014;
  const screen = lid - bezel * 2;
  const screenHeight = screen / 1.547;
  const windowWidth = screen * 0.955;
  return (
    <div style={{ width, perspective: width * 3 }}>
      <div style={{ transform: `rotateY(${tilt}deg)`, filter: "drop-shadow(0 45px 60px rgba(0,0,0,0.5))" }}>
        <div style={{ width: lid, margin: "0 auto", padding: bezel, boxSizing: "border-box", background: "#050506", borderRadius: `${lid * 0.022}px ${lid * 0.022}px 0 0`, boxShadow: "inset 0 0 0 1.5px #3C3E44" }}>
          <div
            style={{
              height: screenHeight,
              borderRadius: `${lid * 0.012}px ${lid * 0.012}px 0 0`,
              background: "linear-gradient(160deg, #23303F 0%, #17202B 55%, #101319 100%)",
              display: "flex",
              alignItems: "center",
              justifyContent: "center",
              overflow: "hidden",
            }}
          >
            <div style={{ position: "relative", width: windowWidth, height: (windowWidth * 1057) / 1600, borderRadius: windowWidth * 0.012, overflow: "hidden" }}>
              {hasScreen(file) ? <Img src={staticFile(file)} style={{ width: "100%", display: "block" }} /> : <Placeholder u={windowWidth / 1000} wide />}
              <div style={{ position: "absolute", left: 0, top: 0, width: 1600, height: 1057, transformOrigin: "0 0", scale: `${windowWidth / 1600}` }}>{children}</div>
            </div>
          </div>
        </div>
        <div style={{ height: width * 0.018, background: "linear-gradient(#6A6D74, #2B2D32)", borderRadius: `2px 2px ${width * 0.02}px ${width * 0.02}px`, position: "relative" }}>
          <div style={{ position: "absolute", left: "43%", width: "14%", height: "45%", background: "#3A3C42", borderRadius: "0 0 8px 8px" }} />
        </div>
      </div>
    </div>
  );
};
