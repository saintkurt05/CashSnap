import { useVideoConfig } from "remotion";

/** The app's dark colors, on the video's deeper background. */
export const color = {
  background: "#0A0A0C",
  canvas: "#111214",
  surface: "#1C1D20",
  fill: "#2C2E32",
  line: "rgba(255,255,255,0.12)",
  ink: "#F3F2EF",
  muted: "#AEB0BA",
  action: "#296BBF",
  tint: "#7DB3F5",
  gain: "#61D194",
  amber: "#FCBA59",
};

export const font = 'system-ui, -apple-system, "SF Pro Display", "SF Pro Text", Inter, "Helvetica Neue", Arial, sans-serif';

/** Both cuts share every scene. Only sizes and directions differ. */
export const useLayout = () => {
  const { width, height } = useVideoConfig();
  const wide = width > height;
  return { width, height, wide, pick: <T,>(portrait: T, landscape: T): T => (wide ? landscape : portrait) };
};
