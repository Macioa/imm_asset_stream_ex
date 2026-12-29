# Revisions

Each `store` writes to a new folder, `assets/<id>/<revision>/<variant>/`, so a file is never overwritten. This works on any storage, also without bucket versioning.

```elixir
{:ok, asset} = MyApp.Assets.store("report-42", "/tmp/report.pdf", owner: {:user, user.id})
asset.revision
asset.files["original"].etag
```

A failed upload changes nothing: the version before stays current.

An id has up to 200 letters, digits, `.`, `_` and `-`, and doesn't start with a dot.

## Variants

```elixir
defmodule MyApp.AssetFile do
  use Waffle.Definition
  use ImmAssetStream.Definition, prefix: "assets"

  @versions [:original, :thumb]
end

MyApp.Assets.grant("photo-7", subject, variant: "thumb")
```

## Resuming

A client that resumes names the version it started with:

```elixir
MyApp.Assets.grant("report-42", subject, revision: "01jga7")
```

| Case | Result |
|---|---|
| A new version was stored meanwhile | The old one is still granted, and finishes intact |
| The old version was pruned | `{:error, :revision_gone}`, or 409. The client starts again with the current one |
| The stored file was changed by something else | 412, because of `If-Match` |

## Pruning

`prune/0` deletes versions replaced longer ago than `keep_revisions_for`. The current version always stays. Run it on a schedule, for example with Oban:

```elixir
defmodule MyApp.PruneAssets do
  use Oban.Worker

  @impl true
  def perform(_job) do
    {:ok, _count} = MyApp.Assets.prune()
    :ok
  end
end
```
