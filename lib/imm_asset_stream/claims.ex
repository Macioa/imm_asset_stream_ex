defmodule ImmAssetStream.Claims do
  @moduledoc """
  Builds and checks what a token says. A token names one file by bucket and key, so it opens no other.

  ## Examples

      claims = ImmAssetStream.Claims.new(asset, "original", subject, now: DateTime.utc_now(), ttl: 300)
      {:ok, claims} = ImmAssetStream.Claims.check(claims, DateTime.utc_now())
  """
  alias ImmAssetStream.{Asset, Subject}

  @type_claim "asset"

  @doc "The claims of a grant. `:url` adds a signed URL to them."
  @spec new(Asset.t(), String.t(), Subject.t() | nil, keyword()) :: map()
  def new(%Asset{files: files} = asset, variant, subject, opts) do
    now = Keyword.fetch!(opts, :now)
    %{key: key, etag: etag, size: size} = Map.fetch!(files, variant)

    %{
      "typ" => @type_claim,
      "jti" => Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false),
      "sub" => subject && to_string(subject.id),
      "iat" => DateTime.to_iso8601(now),
      "exp" => now |> DateTime.add(Keyword.fetch!(opts, :ttl), :second) |> DateTime.to_iso8601(),
      "aid" => asset.id,
      "var" => variant,
      "rev" => asset.revision,
      "bucket" => asset.bucket,
      "key" => key,
      "etag" => etag,
      "size" => size
    }
    |> with_url(opts[:url])
  end

  defp with_url(claims, url) when url in [nil, false], do: claims
  defp with_url(claims, url), do: Map.put(claims, "url", url)

  @doc "The claims back when they are an asset's and have not expired."
  @spec check(map(), DateTime.t()) :: {:ok, map()} | :error
  def check(%{"typ" => @type_claim, "exp" => exp} = claims, now) when is_binary(exp) do
    with {:ok, expires_at, _offset} <- DateTime.from_iso8601(exp),
         :gt <- DateTime.compare(expires_at, now) do
      {:ok, claims}
    else
      _expired -> :error
    end
  end

  def check(_claims, _now), do: :error

  @doc "Whether the claims still describe a stored file."
  @spec match?(map(), Asset.t()) :: boolean()
  def match?(%{"var" => variant} = claims, %Asset{bucket: bucket, files: files}) do
    case files do
      %{^variant => %{key: key, etag: etag}} ->
        {claims["bucket"], claims["key"], claims["etag"]} == {bucket, key, etag}

      _none ->
        false
    end
  end
end
