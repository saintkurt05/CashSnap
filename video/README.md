# CashSnap demo video

The 45-second LinkedIn demo, made with [Remotion](https://remotion.dev). It is separate from the Xcode project.

```bash
npm install
npm run studio            # preview and edit
npm run generate:audio    # writes the music and effects; run it once before the studio
npm run render:linkedin   # writes out/linkedin-4x5.mp4 and out/linkedin-16x9.mp4
npm run typecheck
```

- `LinkedInFeed4x5` (1080 × 1350) is the one to post. `LinkedInWide16x9` (1920 × 1080) shares its scenes.
- The scenes are in `src/scenes`, and their timing is in `src/timing.ts`.
- Screenshots come straight from `../docs/screenshots`, through a link in `public/`. If one is missing, a drawn placeholder takes its place and the log names the file to add.
- The crosshair in the chart scene follows the line in the screenshots. After retaking the crypto screenshots, trace the line again in `src/curves.ts`.
- The caption is in [LINKEDIN_POST.md](LINKEDIN_POST.md).

## Sound

`scripts/generate-audio.mjs` synthesizes the music and every effect, so nothing needs a license. Each cue and its volume is listed in `src/timing.ts`, on the same frames as the animations: move a scene there and its sounds move with it.

To use your own song, save it as `public/audio/custom-bgm.mp3` and run `npm run render:linkedin`. The effects stay. It plays from its first second, so trim it first if you want another part, and use one of at least 45 seconds. Delete the file to get the original music back.

`node_modules/`, `out/`, `public/audio/` and Remotion's agent skills stay out of git. To get the skills back, run `npx remotion skills add`.

Remotion is free for individuals and small teams. Larger companies need a [license](https://remotion.dev/license).
