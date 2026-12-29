# Options

```elixir
config :my_app, MyApp.Assets, ttl: 60
```

| Option | Default | Meaning |
|---|---|---|
| `auth` | Required | Your [auth](auth.md) module |
| `token` | Required | Your [token](tokens.md) module |
| `catalog` | Required | Your [catalog](catalog.md) module |
| `definition` | Required | A Waffle definition that uses `ImmAssetStream.Definition` |
| `via` | `:s3` | Where clients get the bytes: `:s3`, `:edge` or `:server` |
| `server_url` | `"/assets/stream"` | Address of `Plug.Stream` |
| `edge_url` | None | Address of the edge function. Needed for `via: :edge` |
| `edge_secret` | None | Shared with the edge function. Without it, `/assets/verify` refuses everyone |
| `bind` | `:key` | What the token carries. `:url` adds the [signed URL](tokens.md#bind) |
| `ttl` | `300` | Seconds a token and a signed URL last |
| `keep_revisions_for` | `{7, :day}` | How long a replaced version can still be downloaded |
| `origin` | From the Waffle storage | Your `ImmAssetStream.Origin` module, for storage other than S3 and local disk |

## Telemetry

`[:imm_asset_stream, :store]`, `:grant`, `:verify` and `:prune` are sent with `%{count: 1}`, and `asset_id` and `result` as metadata. `result` is `:ok` or the reason.
