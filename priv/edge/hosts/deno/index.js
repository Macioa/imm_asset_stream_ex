// Deno Deploy and Supabase Edge Functions
import { createAssetEdge } from "./asset_edge.js";

Deno.serve(
  { port: Number(Deno.env.get("PORT") ?? 8000) },
  createAssetEdge(Deno.env.toObject()),
);
