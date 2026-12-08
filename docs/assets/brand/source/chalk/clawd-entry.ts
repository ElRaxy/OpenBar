// Exposes the app's own Clawd sprite code to the pages (bundled by build.sh into
// pages/clawd.js, which is not committed): the same sprites the island draws.
import { seed } from "../../../../../windows/src/sessions/clawd/costume";
import { basePose, grid, pose } from "../../../../../windows/src/sessions/clawd/sprite";

(window as unknown as { Clawd: unknown }).Clawd = { grid, pose, basePose, seed };
