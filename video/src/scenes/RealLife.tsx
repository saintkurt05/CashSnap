import React from "react";
import { AbsoluteFill, interpolate, useCurrentFrame } from "remotion";
import { Rise, useProgress } from "../motion";
import { color, useLayout } from "../theme";
import { beats } from "../timing";
import { Check, Headline } from "../ui";

const Card: React.FC<{ delay: number; title: React.ReactNode; note: string; children: React.ReactNode }> = ({ delay, title, note, children }) => {
  const { pick, wide } = useLayout();
  return (
    <Rise delay={delay} y={60} style={{ flex: 1, background: color.surface, border: `1.5px solid ${color.line}`, borderRadius: 38, padding: pick("30px 36px", "38px 36px"), display: "flex", flexDirection: "column", boxShadow: "0 30px 60px rgba(0,0,0,0.35)" }}>
      <div style={{ fontSize: pick(42, 39), whiteSpace: "nowrap", fontWeight: 700, letterSpacing: "-0.02em" }}>{title}</div>
      <div style={{ fontSize: pick(29, 27), color: color.muted, marginTop: 8, lineHeight: 1.3, minHeight: wide ? 106 : undefined }}>{note}</div>
      <div style={{ marginTop: wide ? 26 : 20, flex: 1, display: "flex", flexDirection: "column", justifyContent: "center" }}>{children}</div>
    </Rise>
  );
};

const Line: React.FC<{ left: React.ReactNode; right: React.ReactNode; strong?: boolean }> = ({ left, right, strong }) => {
  const { pick } = useLayout();
  return (
    <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: pick(33, 31), fontWeight: strong ? 600 : 400, minHeight: pick(48, 66) }}>
      <span>{left}</span>
      <span>{right}</span>
    </div>
  );
};

/** The app's Privacy Mode: a bar of fixed width in place of the amount. */
const Amount: React.FC<{ hidden: number; checked?: boolean; children: string }> = ({ hidden, checked, children }) => (
  <span style={{ display: "inline-flex", alignItems: "center", gap: 14 }}>
    <span style={{ position: "relative" }}>
      <span style={{ opacity: 1 - hidden, filter: `blur(${hidden * 8}px)` }}>{children}</span>
      <span style={{ position: "absolute", right: 0, top: "18%", width: 150, height: "64%", borderRadius: 99, background: "rgba(243,242,239,0.22)", opacity: hidden }} />
    </span>
    {checked ? <Check size={34} progress={1} tone={color.tint} /> : <span style={{ width: 34 }} />}
  </span>
);

const Button: React.FC<{ children: string; filled?: boolean }> = ({ children, filled }) => {
  const { pick } = useLayout();
  return <div style={{ background: filled ? color.action : color.fill, borderRadius: 99, padding: "13px 30px", fontSize: pick(28, 26), fontWeight: 600 }}>{children}</div>;
};

export const RealLife: React.FC = () => {
  const { pick } = useLayout();
  const frame = useCurrentFrame();
  const { cards } = beats.realLife;
  const hidden = interpolate(frame, [66, 74, 100, 108], [0, 1, 1, 0], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  const repaid = useProgress(112, 142);
  const cooling = useProgress(160, 200);
  const paid = Math.round(repaid * 1000);
  const peso = (n: number) => `₱${n.toLocaleString("en-US", { minimumFractionDigits: 2 })}`;
  const ring = pick(104, 128);
  return (
    <AbsoluteFill style={{ padding: pick("76px 60px 70px", "0 80px"), gap: pick(40, 70), justifyContent: "center" }}>
      <Headline>Built for real life.</Headline>
      <div style={{ flex: pick("1", "none"), minHeight: pick(0, 520), display: "flex", flexDirection: pick("column", "row"), gap: pick(26, 30) }}>
        <Card delay={cards[0]} title="3-bucket net worth" note="Cash • Landbank • Maya • GCash. One tap hides crypto or every amount.">
          <Line left="Cash and banks" right={<Amount hidden={hidden}>₱182,850.25</Amount>} />
          <Line left="Stablecoins" right={<Amount hidden={hidden} checked>₱16,013.78</Amount>} />
          <Line left="Crypto" right={<Amount hidden={hidden} checked>₱74,899.47</Amount>} />
        </Card>
        <Card delay={cards[1]} title={<>People who owe me <span style={{ color: color.muted, fontWeight: 500, fontStyle: "italic" }}>(pautang)</span></>} note="Track part payments. Safe to spend stays honest.">
          <Line strong left="Ate Mia" right={`${peso(2450 - paid)} left`} />
          <div style={{ height: 14, borderRadius: 99, background: color.fill, margin: "10px 0 12px", overflow: "hidden" }}>
            <div style={{ height: "100%", width: `${(paid / 2450) * 100}%`, background: color.gain, borderRadius: 99 }} />
          </div>
          <div style={{ fontSize: pick(28, 26), color: color.muted }}>Concert ticket, {peso(paid)} of ₱2,450.00 paid back</div>
        </Card>
        <Card delay={cards[2]} title="48-hour cool-off vault" note="Pause impulse buys before money leaves your wallet.">
          <div style={{ display: "flex", alignItems: "center", gap: 30 }}>
            <div style={{ position: "relative", width: ring, height: ring, flexShrink: 0 }}>
              <svg width={ring} height={ring} viewBox="0 0 100 100" style={{ rotate: "-90deg" }}>
                <circle cx="50" cy="50" r="44" fill="none" stroke={color.fill} strokeWidth="9" />
                <circle cx="50" cy="50" r="44" fill="none" stroke={color.amber} strokeWidth="9" strokeLinecap="round" pathLength={1} strokeDasharray={1} strokeDashoffset={(cooling * 17) / 48} />
              </svg>
              <div style={{ position: "absolute", inset: 0, display: "flex", alignItems: "center", justifyContent: "center", fontSize: pick(33, 38), fontWeight: 700 }}>{48 - Math.round(cooling * 17)}h</div>
            </div>
            <div style={{ flex: 1 }}>
              <Line strong left="Wireless earbuds" right="₱2,490.00" />
              <div style={{ display: pick("flex", "none"), gap: 14, marginTop: 10 }}>
                <Button filled>Skip &amp; keep</Button>
                <Button>Review</Button>
              </div>
            </div>
          </div>
          <div style={{ display: pick("none", "flex"), gap: 14, marginTop: 28 }}>
            <Button filled>Skip &amp; keep</Button>
            <Button>Review</Button>
          </div>
        </Card>
      </div>
    </AbsoluteFill>
  );
};
