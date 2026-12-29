if Code.ensure_loaded?(ExAws.S3) do
  defmodule ImmAssetStream.Origin.S3 do
    @moduledoc """
    Reads files that Waffle stored in S3 or a service like it, with ExAws. Sending a file through the
    server also needs `req`; the bytes are passed on as they arrive.

    ## Examples

        {:ok, url} = ImmAssetStream.Origin.S3.signed_url(%{definition: MyApp.AssetFile, bucket: "files", key: key}, 300)
    """
    @behaviour ImmAssetStream.Origin

    alias ExAws.S3

    # Long enough for the server's own request to S3 to start
    @relay_ttl 60

    @impl true
    def head(%{bucket: bucket, key: key}) do
      with {:ok, %{headers: headers}} <- bucket |> S3.head_object(key) |> ExAws.request() do
        headers = Map.new(headers, fn {name, value} -> {String.downcase(name), value |> List.wrap() |> hd()} end)

        {:ok,
         %{
           etag: headers["etag"],
           size: String.to_integer(headers["content-length"]),
           encoding: encoding(headers["content-encoding"])
         }}
      end
    end

    # Uploads in signed pieces leave "aws-chunked" behind, which says nothing about the file
    defp encoding(value) when value in [nil, "", "identity", "aws-chunked"], do: nil
    defp encoding(value), do: value

    @impl true
    def signed_url(%{bucket: bucket, key: key}, ttl) do
      :s3
      |> ExAws.Config.new()
      |> S3.presigned_url(:get, bucket, key,
        expires_in: ttl,
        virtual_host: Application.get_env(:waffle, :virtual_host) || false
      )
    end

    @impl true
    def delete(%{bucket: bucket, key: key}) do
      with {:ok, _response} <- bucket |> S3.delete_object(key) |> ExAws.request(), do: :ok
    end

    @impl true
    def send(conn, _place, _file, {status, _offset, 0}), do: Plug.Conn.send_resp(conn, status, "")

    if Code.ensure_loaded?(Req) do
      def send(conn, place, %{etag: etag}, {status, offset, length}) do
        {:ok, url} = signed_url(place, @relay_ttl)
        headers = [range: "bytes=#{offset}-#{offset + length - 1}", if_match: etag]
        relay = &pass_on(&1, &2, {conn, status})

        case Req.get(url, headers: headers, raw: true, compressed: false, retry: false, into: relay) do
          {:ok, %{private: %{conn: sent}}} -> sent
          _unavailable -> Plug.Conn.send_resp(conn, 502, "")
        end
      end

      # Answers only once S3 has sent the asked part, so a failure there can still be reported
      defp pass_on({:data, _error}, {request, %{status: other} = response}, _start) when other != 206,
        do: {:halt, {request, response}}

      defp pass_on({:data, data}, {request, response}, {conn, status}) do
        conn = response.private[:conn] || Plug.Conn.send_chunked(conn, status)

        case Plug.Conn.chunk(conn, data) do
          {:ok, conn} -> {:cont, {request, Req.Response.put_private(response, :conn, conn)}}
          {:error, _closed} -> {:halt, {request, Req.Response.put_private(response, :conn, conn)}}
        end
      end
    else
      def send(_conn, _place, _file, _part), do: raise("Sending S3 files through the server needs {:req, \"~> 0.5\"}")
    end
  end
end
