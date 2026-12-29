import { createAssetEdge } from "./asset_edge.js";

export default { fetch: (request, env) => createAssetEdge(env)(request) };
