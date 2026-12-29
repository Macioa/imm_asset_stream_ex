# Delivery

| `via` | Bytes come from | Who checks the token | HTTP/2 |
|---|---|---|---|
| `:s3` | The signed S3 URL | Nobody. S3 checks its own signature and expiry | Not from S3. A CDN in front adds it |
| `:edge` | The [edge function](edge.md) | The edge | Yes, on Cloudflare |
| `:server` | `Plug.Stream` | Your server, with access checked again | Yes, over HTTPS with Bandit or Cowboy |

A signed S3 URL works until it expires, even after the person loses access. Use a short `ttl`, the edge or the server when that matters.

Files on local disk always come from the server. Keep their folder out of `Plug.Static`.

`Plug.Stream` sends a file in pieces and doesn't load it whole. In a test with ten 200 MB downloads at once, memory grew by 21 MB from local disk and 3 MB from a local S3 server.

Don't let a proxy compress the files. That would break resuming. Answers carry `Cache-Control: no-transform` to ask for this.
