import React from "react";
import { Composition } from "remotion";
import { Demo, duration } from "./Demo";
import { FPS } from "./timing";

export const RemotionRoot: React.FC = () => (
  <>
    <Composition id="LinkedInFeed4x5" component={Demo} width={1080} height={1350} fps={FPS} durationInFrames={duration} />
    <Composition id="LinkedInWide16x9" component={Demo} width={1920} height={1080} fps={FPS} durationInFrames={duration} />
  </>
);
