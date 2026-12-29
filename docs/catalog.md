# Catalog

It connects the place where you keep each asset's versions, normally a schema and context of your own.

| Function | Does |
|---|---|
| `fetch(id, revision)` | Finds one version, or the current one for `:current`. `{:ok, asset}` or `:error` |
| `commit(asset)` | Saves it as the current one and sets `replaced_at` on the one before |
| `expired(before)` | Lists versions replaced before that moment |
| `forget(asset)` | Removes one version |

```elixir
defmodule MyApp.AssetCatalog do
  @behaviour ImmAssetStream.Catalog
  alias MyApp.Files

  @impl true
  def fetch(id, :current), do: id |> Files.current() |> found()
  def fetch(id, revision), do: id |> Files.get(revision) |> found()

  @impl true
  def commit(asset), do: Files.replace_current(asset)

  @impl true
  def expired(before), do: before |> Files.replaced_before() |> Enum.map(&Files.to_asset/1)

  @impl true
  def forget(asset), do: Files.delete(asset.revision)

  defp found(nil), do: :error
  defp found(row), do: {:ok, Files.to_asset(row)}
end
```

## What to store

Every field of `ImmAssetStream.Asset`: `id`, `revision`, `bucket`, `files`, `owner`, `tags`, `groups`, `public` and `replaced_at`. `files` is a map by variant, with atom keys inside: `key`, `etag`, `size`, `content_type` and `encoding`.

## What to get right

- `revision` is unique.
- An asset has one current version, the one without `replaced_at`. A unique index on the id where `replaced_at` is null makes sure of it.
- `commit` does both of its steps in one transaction, or neither. It answers `{:ok, asset}` or `{:error, reason}`.
- `expired` never lists a current version, because those files are deleted.
