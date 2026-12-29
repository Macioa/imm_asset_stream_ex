// Save as api/assets/index.js
import { createAssetEdge } from "./asset_edge.js";

export const config = { runtime: "edge" };

export default (request) => createAssetEdge(process.env)(request);
