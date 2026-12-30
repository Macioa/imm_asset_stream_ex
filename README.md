# imm_asset_stream_ex

Private file downloads on [Waffle](https://hexdocs.pm/waffle): short-lived grants, resumable streams and an edge function.

```elixir
{:imm_asset_stream_ex, github: "Macioa/imm_asset_stream_ex", tag: "v1.0.0"}
```

## Set up

```elixir
defmodule MyApp.Assets do
  use ImmAssetStream, otp_app: :my_app
end

defmodule MyApp.AssetFile do
  use Waffle.Definition
  use ImmAssetStream.Definition, prefix: "assets"
end
```

```elixir
config :my_app, MyApp.Assets,
  definition: MyApp.AssetFile,
  auth: MyApp.AssetAuth,
  token: MyApp.AssetToken,
  catalog: MyApp.AssetCatalog
```

You write the last three: [auth](docs/auth.md), [token](docs/tokens.md) and [catalog](docs/catalog.md).

## Decide who may read a file

```elixir
def allowed?(_subject, %Asset{public: true}), do: true
def allowed?(%Subject{id: id}, %Asset{owner: {:user, id}}), do: true
def allowed?(%Subject{data: user}, %Asset{tags: tags}), do: Enum.any?(tags, &(&1 in user.tags))
def allowed?(_subject, _asset), do: false
```

This goes in your auth module. It decides what the owner, tags, groups and `public` below [mean](docs/access.md).

## Add the endpoints

```elixir
forward "/assets/grants", ImmAssetStream.Plug.Grants, assets: MyApp.Assets
forward "/assets/stream", ImmAssetStream.Plug.Stream, assets: MyApp.Assets
forward "/assets/verify", ImmAssetStream.Plug.Verify, assets: MyApp.Assets
```

## Store a file for one user

```elixir
MyApp.Assets.store("report-42", "/tmp/report.pdf", owner: {:user, user.id})
```

## Store a file for part of an account

```elixir
MyApp.Assets.store("report-42", "/tmp/report.pdf",
  owner: {:account, account.id},
  tags: ["reports"],
  groups: ["finance"]
)
```

## Store a file for everyone

```elixir
MyApp.Assets.store("logo", "/tmp/logo.png", public: true)
```

## Replace a file

```elixir
MyApp.Assets.store("report-42", "/tmp/new.pdf", owner: {:user, user.id})
```

Downloads that already started finish with the [old version](docs/revisions.md).

## Grant a download

```bash
curl -X POST https://app.example.com/assets/grants \
  -H "content-type: application/json" -d '{"asset_id": "report-42"}'
```

```json
{ "url": "https://bucket.s3.amazonaws.com/...", "token": "v4.public...", "etag": "\"9b2c\"", "size": 1048576 }
```

Or without HTTP:

```elixir
{:ok, grant} = MyApp.Assets.grant("report-42", subject)
{:error, :not_found} = MyApp.Assets.grant("someone-elses", subject)
```

## Stream from your server instead of S3

```elixir
config :my_app, MyApp.Assets, via: :server
```

```bash
curl https://app.example.com/assets/stream -H "authorization: Bearer $TOKEN" -H "range: bytes=500-"
```

## Check access at the edge

```bash
mix imm_asset_stream.gen.edge --host cloudflare
```

```elixir
config :my_app, MyApp.Assets,
  via: :edge,
  edge_url: "https://assets.example.com",
  edge_secret: System.fetch_env!("EDGE_SECRET")
```

## Check tokens at the edge without your server

```js
import { verify } from "./my_tokens.js";

export default { fetch: (request, env) => createAssetEdge(env, { verify })(request) };
```

[When to use it](docs/edge.md#checking-tokens-without-your-server)

## Delete old versions

```elixir
{:ok, count} = MyApp.Assets.prune()
```

## More

| Page | About |
|---|---|
| [Options](docs/options.md) | Every setting, and telemetry |
| [Auth](docs/auth.md) | Connect your sign-in |
| [Access](docs/access.md) | Who may read an asset |
| [Tokens](docs/tokens.md) | Signing, keys and claims |
| [Catalog](docs/catalog.md) | Where revisions are kept |
| [Revisions](docs/revisions.md) | Replacing, resuming and pruning |
| [Delivery](docs/delivery.md) | S3, edge or server |
| [S3](docs/s3.md) | Packages and CORS |
| [Edge function](docs/edge.md) | Hosts and settings |
| [HTTP answers](docs/http.md) | Fields and status codes |
| [Development](docs/development.md) | Tests and checks |

The browser side is `imm_asset_stream_ts`.
