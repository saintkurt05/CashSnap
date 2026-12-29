import { cpSync, existsSync, globSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { Config } from "@remotion/cli/config";

Config.setRspack(true);
Config.setVideoImageFormat("jpeg");
Config.setJpegQuality(95);
Config.setOverwriteOutput(true);

// Remotion's Chrome loads no page when its own path contains "|", as in "05 | PROJECTS".
// Run a copy from the temporary folder there.
if (process.cwd().includes("|")) {
  const [browser] = globSync("node_modules/.remotion/chrome-headless-shell/*/*/*/chrome-headless-shell");
  if (browser) {
    const copy = join(tmpdir(), "cashsnap-video-browser", browser.split("/")[3]);
    if (!existsSync(join(copy, basename(browser)))) cpSync(dirname(browser), copy, { recursive: true });
    Config.setBrowserExecutable(join(copy, basename(browser)));
  }
}
