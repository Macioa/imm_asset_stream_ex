# Edge function

It checks a token close to the user, then sends the file.

```bash
mix imm_asset_stream.gen.edge --host cloudflare --out edge
```

Hosts: `cloudflare`, `deno` (also Supabase), `netlify`, `node` and `vercel`. The core, `asset_edge.js`, has no dependencies and is the same for each. Tests run it on Cloudflare's local runtime, Deno and Node. The Netlify and Vercel wrappers are not tested.

## Settings

| Setting | Values |
|---|---|
| `VERIFY` | `introspect` (default) or `local` |
| `DELIVER` | `proxy` (default) sends the bytes. `url` returns `{"url": ...}`, the signed URL |
| `AUTH_URL` | Your `/assets/verify` address, for `introspect` |
| `EDGE_SECRET` | The same as `edge_secret` in your config, for `introspect` |
| `PASETO_PUBLIC_KEYS` | For `local`: public keys in base64url, separated by commas |
| `ORIGIN_HOSTS` | The only hosts it fetches from, such as `my-bucket.s3.amazonaws.com`, separated by commas |
| `ALLOWED_ORIGINS` | Pages that may use it, separated by commas |
| `BUCKET` | Cloudflare only, for `local`: an R2 binding to read from |

## introspect or local

| | `introspect` | `local` |
|---|---|---|
| Asks your server | For every request | Never |
| After someone loses access | Refused at once | Works until the token expires |
| Finds the file | Your server sends a new signed URL | With an R2 `BUCKET`, or `bind: :url` |

## Changing keys

1. Add the new public key to `PASETO_PUBLIC_KEYS`, next to the old one.
2. Sign with the new key.
3. After one `ttl`, remove the old key.

## Answers

| Status | When |
|---|---|
| 200, 206 | The file |
| 401 | No token, or a bad, expired or withdrawn one |
| 412, 416 | The file changed, or the range is outside it |
| 502 | The host is not in `ORIGIN_HOSTS`, or storage failed |
| 503 | Your server can't be reached, or a setting is missing. No bytes are sent |
