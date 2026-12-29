# Catalog

It remembers each asset's versions, who may read them, and which one is current.

## In your database

Needs `ecto_sql`.

```elixir
defmodule MyApp.AssetCatalog do
  use ImmAssetStream.Catalog.Ecto, repo: MyApp.Repo
end
```

```elixir
defmodule MyApp.Repo.Migrations.AddAssets do
  use Ecto.Migration

  def up, do: ImmAssetStream.Catalog.Ecto.up()
  def down, do: ImmAssetStream.Catalog.Ecto.down()
end
```

This makes one table, `asset_revisions`. `repo_opts:` passes options to every query, for example `[skip_account_id: true]` for a repo that asks for one.

## Your own

Write the four functions of `ImmAssetStream.Catalog`:

| Function | Does |
|---|---|
| `fetch(id, revision)` | Finds one version, or the current one for `:current` |
| `commit(asset)` | Saves it as the current one and sets `replaced_at` on the one before, together |
| `expired(before)` | Lists versions replaced before that moment |
| `forget(asset)` | Removes one version |
