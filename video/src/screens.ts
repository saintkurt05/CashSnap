import { getStaticFiles } from "remotion";

/** Taken by scripts/capture-screenshots.sh with invented data. */
export const screens = {
  macOverview: "screenshots/mac-overview-dark.png",
  macCrypto: "screenshots/mac-crypto-dark.png",
  phoneOverview: "screenshots/iphone-overview-dark.png",
  phoneCrypto: "screenshots/iphone-crypto-dark.png",
  phoneSync: "screenshots/iphone-sync-dark.png",
} as const;

const warned = new Set<string>();

export const hasScreen = (file: string) => {
  const found = getStaticFiles().some((entry) => entry.name === file);
  if (!found && !warned.has(file)) {
    warned.add(file);
    console.warn(`Using a drawn placeholder. Add docs/${file} before the final render.`);
  }
  return found;
};
