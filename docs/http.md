# HTTP answers

## POST /assets/grants

```json
{ "asset_id": "report-42", "variant": "original", "revision": "01jga7" }
```

`variant` and `revision` are optional.

```json
{
  "asset_id": "report-42",
  "variant": "original",
  "revision": "01jga7",
  "etag": "\"9b2c\"",
  "size": 1048576,
  "content_type": "application/pdf",
  "resumable": true,
  "via": "s3",
  "url": "https://bucket.s3.amazonaws.com/...",
  "token": "v4.public...",
  "expires_at": "2026-12-29T12:05:00Z"
}
```

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | No `asset_id` |
| 401 | `unauthenticated` | Nobody is signed in, and the asset is not public |
| 404 | `not_found` | Missing, or not for this person |
| 409 | `revision_gone` | That version was pruned |
| 503 | `unavailable` | Storage or signing failed |

## GET /assets/stream

Takes `Authorization: Bearer <token>`, and optionally `Range`, `If-Match` and `If-Range`. `HEAD` works too.

| Status | When |
|---|---|
| 200 | The whole file |
| 206 | One range: `bytes=5-`, `bytes=5-9` or `bytes=-5` |
| 401 | A bad or expired token, or the person lost access |
| 412 | `If-Match` names another version |
| 416 | The range is outside the file |

## POST /assets/verify

For the edge function only, with `Authorization: Bearer <edge_secret>` and `{"token": "..."}`. It answers `{"active": false}`, or `active`, `origin_url`, `etag`, `size` and `content_type`.
