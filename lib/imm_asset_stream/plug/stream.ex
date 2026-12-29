defmodule ImmAssetStream.Plug.Stream do
  @moduledoc """
  Sends the file a bearer token names, whole or in part. What to send comes from the token alone, so
  the address and its parameters can't point to another file.

  Over HTTPS, Bandit and Cowboy serve it with HTTP/2.

  ## Examples

      forward "/assets/stream", ImmAssetStream.Plug.Stream, assets: MyApp.Assets
  """
  @behaviour Plug

  import Plug.Conn

  alias ImmAssetStream.{Asset, Range}
  alias ImmAssetStream.Plug.HTTP

  @impl true
  defdelegate init(opts), to: HTTP, as: :assets!

  @impl true
  def call(%{method: method} = conn, assets) when method in ["GET", "HEAD"] do
    case conn |> HTTP.bearer() |> verify(assets) do
      {:ok, verified} -> respond(conn, assets.config(), verified)
      :error -> HTTP.json(conn, 401, %{code: "unauthenticated"})
    end
  end

  def call(conn, _assets), do: HTTP.json(conn, 405, %{code: "method_not_allowed"})

  defp verify(nil, _assets), do: :error
  defp verify(token, assets), do: assets.verify(token)

  defp respond(conn, config, %{asset: asset, file: %{etag: etag, size: size} = file}) do
    conn = file_headers(conn, file)

    case conn |> range_headers() |> Range.resolve(etag, size) do
      412 ->
        conn |> send_resp(412, "") |> halt()

      416 ->
        conn |> put_resp_header("content-range", "bytes */#{size}") |> send_resp(416, "") |> halt()

      {status, offset, length} = part ->
        conn |> part_headers(status, offset, length, size) |> send_part(config, asset, file, part) |> halt()
    end
  end

  # no-transform keeps servers in between, and Bandit, from compressing it, which would break ranges
  defp file_headers(conn, %{etag: etag, content_type: type, encoding: encoding}) do
    conn
    |> put_resp_header("etag", etag)
    |> put_resp_header("accept-ranges", "bytes")
    |> put_resp_header("content-type", type)
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("cache-control", "private, no-store, no-transform")
    |> encoding_header(encoding)
  end

  defp encoding_header(conn, nil), do: conn
  defp encoding_header(conn, encoding), do: put_resp_header(conn, "content-encoding", encoding)

  defp range_headers(conn) do
    for {key, name} <- [range: "range", if_match: "if-match", if_range: "if-range"],
        [value | _rest] <- [get_req_header(conn, name)],
        into: %{},
        do: {key, value}
  end

  defp part_headers(conn, 206, offset, length, size),
    do: put_resp_header(conn, "content-range", "bytes #{offset}-#{offset + length - 1}/#{size}")

  defp part_headers(conn, _status, _offset, _length, _size), do: conn

  defp send_part(%{method: "HEAD"} = conn, _config, _asset, _file, {status, _offset, length}),
    do: conn |> put_resp_header("content-length", to_string(length)) |> send_resp(status, "")

  defp send_part(conn, %{origin: origin, definition: definition}, %Asset{bucket: bucket}, file, part),
    do: origin.send(conn, %{definition: definition, bucket: bucket, key: file.key}, file, part)
end
