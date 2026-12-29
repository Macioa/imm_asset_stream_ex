defmodule ImmAssetStream.Origin.Local do
  @moduledoc """
  Reads files that Waffle stored on local disk. It has no signed URLs, so grants point to the server.

  Keep the folder out of `Plug.Static`, or anyone can read the files.

  ## Examples

      ImmAssetStream.Origin.Local.head(%{definition: MyApp.AssetFile, bucket: nil, key: "assets/a/r1/original/a.pdf"})
  """
  @behaviour ImmAssetStream.Origin

  @chunk 1024 * 1024

  @impl true
  def head(place) do
    with {:ok, path} <- path(place),
         {:ok, %File.Stat{size: size}} <- File.stat(path),
         do: {:ok, %{etag: etag(path), size: size, encoding: nil}}
  end

  defp etag(path) do
    path
    |> File.stream!(@chunk)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
    |> then(&~s("#{&1}"))
  end

  @impl true
  def signed_url(_place, _ttl), do: :unsupported

  @impl true
  def send(conn, _place, _file, {status, _offset, 0}), do: Plug.Conn.send_resp(conn, status, "")

  def send(conn, place, _file, {status, offset, length}) do
    with {:ok, path} <- path(place), true <- File.regular?(path) do
      Plug.Conn.send_file(conn, status, path, offset, length)
    else
      _gone -> Plug.Conn.send_resp(conn, 404, "")
    end
  end

  @impl true
  def delete(place) do
    with {:ok, path} <- path(place) do
      case File.rm(path) do
        {:error, reason} when reason != :enoent -> {:error, reason}
        _deleted -> :ok
      end
    end
  end

  defp path(%{definition: definition, key: key}) do
    case Path.safe_relative(key) do
      {:ok, safe} -> {:ok, Path.join(definition.storage_dir_prefix(), safe)}
      :error -> {:error, :unsafe_key}
    end
  end
end
