# Edge function

It asks your server about a token, then sends the file from close to the user.

```bash
mix imm_asset_stream.gen.edge --host cloudflare --out edge
```

Hosts: `cloudflare`, `deno` (also Supabase), `netlify`, `node` and `vercel`. The core, `asset_edge.js`, has no dependencies and is the same for each. Tests run it on Cloudflare's local runtime, Deno and Node. The Netlify and Vercel wrappers are not tested.

## Settings

| Setting | Values |
|---|---|
| `DELIVER` | `proxy` (default) sends the bytes. `url` returns `{"url": ...}`, the signed URL |
| `AUTH_URL` | Your `/assets/verify` address |
| `EDGE_SECRET` | The same as `edge_secret` in your config |
| `ORIGIN_HOSTS` | The only hosts it fetches from, such as `my-bucket.s3.amazonaws.com`, separated by commas |
| `ALLOWED_ORIGINS` | Pages that may use it, separated by commas |
| `BUCKET` | Cloudflare only, with a `verify` adapter: an R2 binding to read from |

## Checking tokens without your server

Pass a `verify` adapter, which reads the tokens your app signs:

```js
import { createAssetEdge } from "./asset_edge.js";
import { verify } from "./my_tokens.js";

export default { fetch: (request, env) => createAssetEdge(env, { verify })(request) };
```

`verify(token, env)` returns the [claims](tokens.md#claims) of a token that is genuine and has not expired, and `undefined` for any other. It may be async. If it throws, the edge answers 503. The edge doesn't check the expiry again.

| | Your server | A `verify` adapter |
|---|---|---|
| Requests to your server | One for each request | None |
| After someone loses access | Refused at once | Works until the token expires |
| Finds the file | Your server sends a new signed URL | With an R2 `BUCKET`, or `bind: :url` |

`test/edge/verify_paseto.js` is the PASETO `v4.public` adapter the tests use. It takes several public keys, so a key can be changed without refusing the tokens already given out.

## Answers

| Status | When |
|---|---|
| 200, 206 | The file |
| 401 | No token, or a bad, expired or withdrawn one |
| 412, 416 | The file changed, or the range is outside it |
| 502 | The host is not in `ORIGIN_HOSTS`, or storage failed |
| 503 | Your server can't be reached, a setting is missing, or `verify` threw. No bytes are sent |
