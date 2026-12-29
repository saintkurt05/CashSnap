// Every frame the scenes and the soundtrack share. Plain data: scripts/generate-audio.mjs reads this file too.

export const FPS = 30;

/** First frame of each scene, and the end of the video. */
export const start = { hook: 0, overview: 150, realLife: 390, charts: 630, sync: 840, outro: 1110, end: 1350 };

/** When things start to move, in frames from the start of their scene. */
export const beats = {
  hook: { reveal: 46, badge: 84, chips: 96 },
  overview: { pills: [46, 96, 146] },
  realLife: { cards: [14, 74, 134] },
  /** The crosshair sweeps to the right, rests, and sweeps back. `path` is its place along the curve, 0 to 1. */
  charts: { scrub: [58, 128, 146, 190], path: [0.04, 0.86, 0.86, 0.4] },
  /** Each checkmark is drawn `check` frames after its line appears. */
  sync: { beam: 34, points: [74, 106, 138], check: 6 },
  outro: { title: 12, teaser: 66 },
};

export type Cue = { frame: number; clip: string; volume: number; rate?: number; label: string };

/** Transitions start before the cut, so the movement feels quick. */
const LEAD = 6;
const { hook, overview, realLife, charts, sync, outro } = beats;

/** Every sound effect. `rate` shifts its pitch a little, so repeated pops never sound copied. */
export const cues: Cue[] = [
  { frame: start.hook + hook.reveal, clip: "sub-reveal", volume: 0.8, label: "Headline: a calm, open-source alternative" },
  { frame: start.hook + hook.badge, clip: "ui-tick", volume: 0.5, label: "CashSnap badge" },
  { frame: start.hook + hook.chips, clip: "ui-tick", volume: 0.4, rate: 1.06, label: "SwiftUI, SwiftData, iPhone + MacBook" },

  { frame: start.overview - LEAD, clip: "whoosh-soft", volume: 0.5, label: "Cut to Overview" },
  { frame: start.overview + overview.pills[0], clip: "ui-pop", volume: 0.5, rate: 0.98, label: "₱680 / day" },
  { frame: start.overview + overview.pills[1], clip: "ui-pop", volume: 0.5, rate: 1.02, label: "5.4 months" },
  { frame: start.overview + overview.pills[2], clip: "ui-pop", volume: 0.5, rate: 1.06, label: "4 tabs" },

  { frame: start.realLife - LEAD, clip: "whoosh-crisp", volume: 0.45, label: "Cut to Built for real life" },
  { frame: start.realLife + realLife.cards[0], clip: "ui-pop", volume: 0.5, rate: 0.98, label: "3-bucket net worth" },
  { frame: start.realLife + realLife.cards[1], clip: "ui-pop", volume: 0.5, rate: 1.02, label: "People who owe me (pautang)" },
  { frame: start.realLife + realLife.cards[2], clip: "ui-pop", volume: 0.5, rate: 1.06, label: "48-hour cool-off vault" },

  { frame: start.charts - LEAD, clip: "whoosh-soft", volume: 0.5, label: "Cut to Charts" },
  { frame: start.charts + charts.scrub[0], clip: "chart-scrub", volume: 0.4, label: "Crosshair sweeps along the chart and back" },

  { frame: start.sync - LEAD, clip: "whoosh-crisp", volume: 0.45, label: "Cut to Sync" },
  { frame: start.sync + sync.beam, clip: "wifi-sync-chime", volume: 0.6, label: "iPhone and MacBook connect" },
  { frame: start.sync + sync.points[0] + sync.check, clip: "ui-pop", volume: 0.45, rate: 0.98, label: "Zero cloud servers" },
  { frame: start.sync + sync.points[1] + sync.check, clip: "ui-pop", volume: 0.45, rate: 1.02, label: "No $99/yr developer account needed" },
  { frame: start.sync + sync.points[2] + sync.check, clip: "ui-pop", volume: 0.45, rate: 1.06, label: "Encrypted local Wi-Fi" },

  { frame: start.outro - LEAD, clip: "whoosh-soft", volume: 0.45, label: "Cut to the end card" },
  { frame: start.outro + outro.title, clip: "outro-shimmer", volume: 0.35, label: "CashSnap" },
  { frame: start.outro + outro.teaser, clip: "outro-shimmer", volume: 0.55, rate: 1.0, label: "More updates to come" },
];

/** The music dips for this long under the connection chime. */
export const duck = { from: start.sync + sync.beam, frames: 15, to: 0.75 };
