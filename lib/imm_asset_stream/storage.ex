defmodule ImmAssetStream.Storage do
  @moduledoc """
  Uploads files through Waffle as revisions, and deletes the ones replaced long ago.

  ## Examples

      {:ok, asset} = ImmAssetStream.Storage.store(config, "report-42", "/tmp/report.pdf", tags: ["reports"])
  """
  alias ImmAssetStream.{Asset, Config}
  alias Waffle.Definition.Versioning

  @access [:owner, :public, tags: [], groups: []]

  # An id becomes a folder name, so it can't hold a slash or start with a dot
  @id ~r/\A[A-Za-z0-9_-][A-Za-z0-9._-]{0,199}\z/

  @doc "Uploads every variant, reads back what was stored, then makes it the current revision."
  @spec store(Config.t(), String.t(), term(), keyword()) :: {:ok, Asset.t()} | {:error, term()}
  def store(%{definition: definition, catalog: catalog} = config, asset_id, file, access) do
    access = Keyword.validate!(access, @access)
    scope = %{asset_id: asset_id, revision: revision()}

    with :ok <- valid_id(asset_id),
         {:ok, name} <- definition.store({file, scope}),
         bucket = bucket(definition, name, scope),
         {:ok, files} <- read_files(config, bucket, name, scope) do
      catalog.commit(%Asset{
        id: asset_id,
        revision: scope.revision,
        bucket: bucket,
        files: files,
        owner: access[:owner],
        tags: access[:tags],
        groups: access[:groups],
        public: access[:public] || false
      })
    end
  end

  defp valid_id(id) do
    case is_binary(id) and Regex.match?(@id, id) do
      true -> :ok
      false -> {:error, :invalid_id}
    end
  end

  # Sorts by time, so revisions list in the order they were made
  defp revision do
    time = :millisecond |> System.system_time() |> Integer.to_string(32) |> String.downcase()
    time <> Base.encode32(:crypto.strong_rand_bytes(10), case: :lower, padding: false)
  end

  defp bucket(definition, name, scope) do
    case definition.__storage() do
      Waffle.Storage.Local -> nil
      _remote -> {%{file_name: name}, scope} |> definition.bucket() |> system_env()
    end
  end

  defp system_env({:system, name}), do: System.get_env(name)
  defp system_env(bucket), do: to_string(bucket)

  defp read_files(%{definition: definition} = config, bucket, name, scope) do
    Enum.reduce_while(definition.__versions(), {:ok, %{}}, fn variant, {:ok, files} ->
      case read_file(config, bucket, variant, {%{file_name: name}, scope}) do
        {:ok, nil} -> {:cont, {:ok, files}}
        {:ok, file} -> {:cont, {:ok, Map.put(files, to_string(variant), file)}}
        error -> {:halt, error}
      end
    end)
  end

  defp read_file(%{definition: definition, origin: origin}, bucket, variant, file_and_scope) do
    case Versioning.resolve_file_name(definition, variant, file_and_scope) do
      nil ->
        {:ok, nil}

      name ->
        key = Path.join(definition.storage_dir(variant, file_and_scope), to_string(name))

        with {:ok, stored} <- origin.head(%{definition: definition, bucket: bucket, key: key}),
             do: {:ok, Map.merge(stored, %{key: key, content_type: MIME.from_path(key)})}
    end
  end

  @doc "Deletes the files, then the records, of revisions replaced before the limit."
  @spec prune(Config.t(), DateTime.t()) :: {:ok, non_neg_integer()}
  def prune(%{catalog: catalog, keep_revisions_for: {amount, unit}} = config, now) do
    now
    |> DateTime.add(-amount, unit)
    |> catalog.expired()
    |> Enum.count(&(delete_files(config, &1) == :ok and catalog.forget(&1) == :ok))
    |> then(&{:ok, &1})
  end

  defp delete_files(%{definition: definition, origin: origin}, %Asset{bucket: bucket, files: files}) do
    files
    |> Map.values()
    |> Enum.map(&origin.delete(%{definition: definition, bucket: bucket, key: &1.key}))
    |> Enum.find(:ok, &(&1 != :ok))
  end
end
