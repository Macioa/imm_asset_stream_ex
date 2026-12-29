// Save as netlify/edge-functions/asset_edge/index.js
import { createAssetEdge } from "./asset_edge.js";

export default (request) => createAssetEdge(Netlify.env.toObject())(request);

export const config = { path: "/assets" };
