import { createServer } from "node:http";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { createAssetEdge } from "./asset_edge.js";

const respond = createAssetEdge(process.env);

const handle = async (incoming, outgoing) => {
  const { method, url, headers } = incoming,
    aborter = new AbortController(),
    request = new Request(new URL(url, "http://localhost"), {
      method,
      headers,
      signal: aborter.signal,
    });

  outgoing.once("close", () => aborter.abort());
  const response = await respond(request);
  outgoing.writeHead(response.status, Object.fromEntries(response.headers));
  if (!response.body) return outgoing.end();
  // The client leaving halfway is not an error
  await pipeline(Readable.fromWeb(response.body), outgoing).catch(() => undefined);
};

createServer(handle).listen(Number(process.env.PORT ?? 8000));
