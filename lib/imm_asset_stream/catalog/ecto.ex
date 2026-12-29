if Code.ensure_loaded?(Ecto.Schema) and Code.ensure_loaded?(Ecto.Migration) do
  defmodule ImmAssetStream.Catalog.Ecto do
    @moduledoc """
    A catalog in your own database, one row for each revision.

    Options: `:repo`, and `:repo_opts`, passed to every query, for a repo that needs some.

    ## Examples

        defmodule MyApp.AssetCatalog do
          use ImmAssetStream.Catalog.Ecto, repo: MyApp.Repo
        end

        defmodule MyApp.Repo.Migrations.AddAssets do
          use Ecto.Migration
          def up, do: ImmAssetStream.Catalog.Ecto.up()
          def down, do: ImmAssetStream.Catalog.Ecto.down()
        end
    """
    import Ecto.Query

    alias ImmAssetStream.Asset
    alias ImmAssetStream.Catalog.Ecto.Revision

    @table :asset_revisions

    @doc false
    defmacro __using__(opts) do
      quote bind_quoted: [opts: opts] do
        @behaviour ImmAssetStream.Catalog
        @repo Keyword.fetch!(opts, :repo)
        @repo_opts Keyword.get(opts, :repo_opts, [])

        @impl true
        def fetch(id, revision), do: ImmAssetStream.Catalog.Ecto.fetch({@repo, @repo_opts}, id, revision)
        @impl true
        def commit(asset), do: ImmAssetStream.Catalog.Ecto.commit({@repo, @repo_opts}, asset)
        @impl true
        def expired(before), do: ImmAssetStream.Catalog.Ecto.expired({@repo, @repo_opts}, before)
        @impl true
        def forget(asset), do: ImmAssetStream.Catalog.Ecto.forget({@repo, @repo_opts}, asset)
      end
    end

    @doc "Creates the table. Call it from a migration."
    def up do
      import Ecto.Migration

      create table(@table, primary_key: false) do
        add(:revision, :string, primary_key: true)
        add(:asset_id, :string, null: false)
        add(:bucket, :string)
        add(:owner_type, :string)
        add(:owner_id, :string)
        add(:public, :boolean, null: false, default: false)
        add(:access, :map, null: false)
        add(:files, :map, null: false)
        add(:replaced_at, :utc_datetime_usec)
        timestamps(type: :utc_datetime_usec, updated_at: false)
      end

      create(index(@table, [:asset_id]))
      create(index(@table, [:replaced_at]))
      # Only one revision of an asset can be the current one
      create(unique_index(@table, [:asset_id], where: "replaced_at IS NULL", name: :asset_revisions_current_index))
    end

    @doc "Drops the table."
    def down do
      import Ecto.Migration
      drop(table(@table))
    end

    @doc false
    def fetch({repo, opts}, id, revision) do
      case Revision |> where(asset_id: ^id) |> which(revision) |> repo.one(opts) do
        nil -> :error
        row -> {:ok, Revision.to_asset(row)}
      end
    end

    defp which(query, :current), do: where(query, [r], is_nil(r.replaced_at))
    defp which(query, revision), do: where(query, revision: ^revision)

    @doc false
    def commit({repo, opts}, %Asset{id: id} = asset) do
      current = Revision |> where(asset_id: ^id) |> which(:current)

      repo.transaction(
        fn ->
          repo.update_all(current, [set: [replaced_at: DateTime.utc_now()]], opts)

          case asset |> Revision.changeset() |> repo.insert(opts) do
            {:ok, row} -> Revision.to_asset(row)
            {:error, changeset} -> repo.rollback(changeset)
          end
        end,
        opts
      )
    end

    @doc false
    def expired({repo, opts}, before) do
      from(r in Revision, where: r.replaced_at < ^before, order_by: r.replaced_at)
      |> repo.all(opts)
      |> Enum.map(&Revision.to_asset/1)
    end

    @doc false
    def forget({repo, opts}, %Asset{revision: revision}) do
      repo.delete_all(where(Revision, revision: ^revision), opts)
      :ok
    end
  end

  defmodule ImmAssetStream.Catalog.Ecto.Revision do
    @moduledoc """
    The row behind `ImmAssetStream.Catalog.Ecto`, and its way to and from an asset.

    ## Examples

        asset |> ImmAssetStream.Catalog.Ecto.Revision.changeset() |> MyApp.Repo.insert()
    """
    use Ecto.Schema

    alias ImmAssetStream.Asset

    @primary_key {:revision, :string, autogenerate: false}
    schema "asset_revisions" do
      field(:asset_id, :string)
      field(:bucket, :string)
      field(:owner_type, :string)
      field(:owner_id, :string)
      field(:public, :boolean, default: false)
      field(:access, :map)
      field(:files, :map)
      field(:replaced_at, :utc_datetime_usec)
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    @doc "A new row for an asset."
    def changeset(%Asset{} = asset) do
      {owner_type, owner_id} = owner(asset.owner)

      %__MODULE__{}
      |> Ecto.Changeset.change(
        revision: asset.revision,
        asset_id: asset.id,
        bucket: asset.bucket,
        owner_type: owner_type,
        owner_id: owner_id,
        public: asset.public,
        access: %{"tags" => asset.tags, "groups" => asset.groups},
        files:
          Map.new(asset.files, fn {variant, file} -> {variant, Map.new(file, fn {k, v} -> {to_string(k), v} end)} end)
      )
      |> Ecto.Changeset.unique_constraint(:asset_id, name: :asset_revisions_current_index)
    end

    defp owner(nil), do: {nil, nil}
    defp owner({type, id}), do: {to_string(type), to_string(id)}

    @doc "The asset a row describes."
    def to_asset(%__MODULE__{} = row) do
      %Asset{
        id: row.asset_id,
        revision: row.revision,
        bucket: row.bucket,
        files: Map.new(row.files, fn {variant, file} -> {variant, file(file)} end),
        owner: row.owner_type && {String.to_existing_atom(row.owner_type), row.owner_id},
        tags: row.access["tags"],
        groups: row.access["groups"],
        public: row.public,
        replaced_at: row.replaced_at
      }
    end

    defp file(%{"key" => key, "etag" => etag, "size" => size, "content_type" => type} = file),
      do: %{key: key, etag: etag, size: size, content_type: type, encoding: file["encoding"]}
  end
end
