import React from "react";
import { color } from "../theme";

const accounts = [
  ["Cash", "₱3,250.00", "#3A2F28"],
  ["Landbank", "₱62,480.50", "#163D29"],
  ["Maya", "₱79,069.75", "#1F2421"],
  ["GCash", "₱38,050.00", "#12368C"],
];
const coins = [
  ["BTC", "$49,199.00"],
  ["ETH", "$1,577.95"],
  ["SOL", "$59.88"],
];

/** Stands in for a missing screenshot, with the same demo data. `u` is a point of the screen it fills. */
export const Placeholder: React.FC<{ u: number; wide?: boolean }> = ({ u, wide }) => {
  const row = (name: string, value: string, background: string) => (
    <div key={name} style={{ display: "flex", justifyContent: "space-between", background, borderRadius: 12 * u, padding: `${14 * u}px ${16 * u}px`, fontSize: 16 * u, fontWeight: 600 }}>
      <span>{name}</span>
      <span>{value}</span>
    </div>
  );
  return (
    <div style={{ position: "absolute", inset: 0, background: color.canvas, color: color.ink, padding: `${54 * u}px ${18 * u}px`, display: "flex", flexDirection: "column", gap: 10 * u }}>
      <div style={{ fontSize: 30 * u, fontWeight: 700 }}>CashSnap</div>
      <div style={{ background: color.surface, borderRadius: 18 * u, padding: 18 * u }}>
        <div style={{ color: color.muted, fontSize: 14 * u }}>Until payday</div>
        <div style={{ fontSize: 28 * u, fontWeight: 700 }}>₱680 / day</div>
        <div style={{ color: color.muted, fontSize: 14 * u }}>safe to spend</div>
      </div>
      <div style={{ display: "grid", gridTemplateColumns: wide ? "1fr 1fr" : "1fr", gap: 10 * u }}>
        {accounts.map(([name, value, background]) => row(name, value, background))}
        {coins.map(([name, value]) => row(name, value, color.surface))}
      </div>
    </div>
  );
};
