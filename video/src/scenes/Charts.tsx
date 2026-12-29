import React from "react";
import { AbsoluteFill, Easing, interpolate, useCurrentFrame } from "remotion";
import { macCurve, phoneCurve, phonePrice, Point, yAt } from "../curves";
import { MacBook } from "../devices/MacBook";
import { Phone } from "../devices/Phone";
import { useSettle } from "../motion";
import { hasScreen, screens } from "../screens";
import { color, useLayout } from "../theme";
import { beats } from "../timing";
import { Headline } from "../ui";

/** Follows the line that is really in the screenshot. */
const Crosshair: React.FC<{ curve: Point[]; at: number; opacity: number; top: number; bottom: number; size: number; price?: boolean }> = ({ curve, at, opacity, top, bottom, size, price }) => {
  const from = curve[0][0], to = curve[curve.length - 1][0];
  const x = from + (to - from) * at, y = yAt(curve, x);
  const label = Math.min(Math.max(x, from + 100), to - 60);
  return (
    <div style={{ opacity }}>
      <div style={{ position: "absolute", left: x - size / 10, top, width: size / 5, height: bottom - top, background: color.ink, opacity: 0.75, borderRadius: 9 }} />
      <div style={{ position: "absolute", left: x - size / 2, top: y - size / 2, width: size, height: size, borderRadius: 99, background: color.ink, boxShadow: `0 0 0 ${size / 3}px rgba(243,242,239,0.22)` }} />
      {price ? (
        <div style={{ position: "absolute", left: label, top: top - 58, translate: "-50% 0", background: color.ink, color: "#111214", borderRadius: 14, padding: "7px 18px", fontSize: 34, fontWeight: 700, whiteSpace: "nowrap" }}>
          ${Math.round(phonePrice(y)).toLocaleString("en-US")}
        </div>
      ) : null}
    </div>
  );
};

export const Charts: React.FC = () => {
  const { pick } = useLayout();
  const frame = useCurrentFrame();
  const mac = useSettle(6, 1.2), phone = useSettle(18, 1.2);
  const at = interpolate(frame, beats.charts.scrub, beats.charts.path, { extrapolateLeft: "clamp", extrapolateRight: "clamp", easing: Easing.inOut(Easing.cubic) });
  const shown = interpolate(frame, [beats.charts.scrub[0] - 10, beats.charts.scrub[0]], [0, 1], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  return (
    <AbsoluteFill>
      <div style={{ position: "absolute", top: pick(76, 58), left: pick(60, 160), right: pick(60, 160) }}>
        <Headline sub="7-day sparklines • 1-finger scrub • 2-finger range compare">Apple Stocks‑grade crypto charts.</Headline>
      </div>
      <div style={{ position: "absolute", left: pick(70, 520), top: pick(420, 300), opacity: mac, translate: `${(1 - mac) * 70}px 0px` }}>
        <MacBook file={screens.macCrypto} width={pick(1050, 1180)} tilt={-7 + 3 * mac}>
          {hasScreen(screens.macCrypto) ? <Crosshair curve={macCurve} at={at} opacity={shown} top={272} bottom={730} size={22} /> : null}
        </MacBook>
      </div>
      <div style={{ position: "absolute", left: pick(56, 220), top: pick(470, 292), opacity: phone, translate: `0px ${(1 - phone) * 260}px` }}>
        <Phone file={screens.phoneCrypto} width={pick(470, 400)} tilt={7 - 3 * phone}>
          {hasScreen(screens.phoneCrypto) ? <Crosshair curve={phoneCurve} at={at} opacity={shown} top={514} bottom={896} size={24} price /> : null}
        </Phone>
      </div>
    </AbsoluteFill>
  );
};
