import React from "react";
import { Audio } from "@remotion/media";
import { getStaticFiles, interpolate, Sequence, staticFile } from "remotion";
import { cues, duck, start } from "../timing";

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;
const custom = "audio/custom-bgm.mp3";

/** Fades in, dips under the connection chime, and fades out over the last 35 frames. */
const musicVolume = (frame: number) =>
  interpolate(frame, [0, 10], [0, 1], clamp) *
  interpolate(frame, [duck.from - 5, duck.from, duck.from + duck.frames, duck.from + duck.frames + 15], [1, duck.to, duck.to, 1], clamp) *
  interpolate(frame, [start.end - 35, start.end - 1], [1, 0], clamp);

/**
 * The whole soundtrack, on the frames in timing.ts. Mount it once at the top of a composition.
 * A song at public/audio/custom-bgm.mp3 replaces the music and keeps every effect.
 */
export const CashSnapAudioTrack: React.FC = () => {
  const hasCustom = getStaticFiles().some((file) => file.name === custom);
  // Released songs are mastered about 7 dB louder than the generated music.
  const level = hasCustom ? 0.45 : 1;
  return (
    <>
      <Audio name="Music" src={staticFile(hasCustom ? custom : "audio/bgm-cashsnap.mp3")} volume={(frame) => level * musicVolume(frame)} />
      {cues.map(({ frame, clip, volume, rate = 1, label }) => (
        <Sequence key={`${frame}-${clip}`} name={`${clip}: ${label}`} from={frame} layout="none">
          <Audio src={staticFile(`audio/sfx/${clip}.wav`)} volume={volume} playbackRate={rate} />
        </Sequence>
      ))}
    </>
  );
};
