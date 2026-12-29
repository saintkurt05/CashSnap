import React from "react";
import { Composition } from "remotion";
import { Ad, adDuration } from "./Ad";
import { Demo, duration } from "./Demo";
import { FLOW_FPS, FlowAd, flowDuration } from "./FlowAd";
import { LAUNCH_FPS, LaunchAd, launchDuration } from "./LaunchAd";
import { FPS } from "./timing";

export const RemotionRoot: React.FC = () => (
  <>
    <Composition id="LinkedInFeed4x5" component={Demo} width={1080} height={1350} fps={FPS} durationInFrames={duration} />
    <Composition id="LinkedInWide16x9" component={Demo} width={1920} height={1080} fps={FPS} durationInFrames={duration} />
    <Composition id="VerticalAd9x16" component={Ad} width={1080} height={1920} fps={FPS} durationInFrames={adDuration} />
    <Composition id="FlowAd9x16" component={FlowAd} width={1080} height={1920} fps={FLOW_FPS} durationInFrames={flowDuration} />
    <Composition id="LaunchAd9x16" component={LaunchAd} width={1080} height={1920} fps={LAUNCH_FPS} durationInFrames={launchDuration} />
  </>
);
