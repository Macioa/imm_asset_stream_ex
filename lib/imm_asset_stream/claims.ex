defmodule ImmAssetStream.Claims do
  @moduledoc """
  Says which file a token opens, and whether that file is still the same. A token names one file by
  bucket and key, so it opens no other. Expiry and signing belong to your `ImmAssetStream.Token` module.

  ## Examples

      claims = ImmAssetStream.Claims.new(asset, "original", subject)
      ImmAssetStream.Claims.match?(claims, asset)
  """
  alias ImmAssetStream.{Asset, Subject}

  @doc "The claims for one file. `:url` adds a signed URL to them."
  @spec new(Asset.t(), String.t(), Subject.t() | nil, keyword()) :: map()
  def new(%Asset{files: files} = asset, variant, subject, opts \\ []) do
    %{key: key, etag: etag, size: size} = Map.fetch!(files, variant)

    with_url(
      %{
        "sub" => subject && to_string(subject.id),
        "aid" => asset.id,
        "var" => variant,
        "rev" => asset.revision,
        "bucket" => asset.bucket,
        "key" => key,
        "etag" => etag,
        "size" => size
      },
      opts[:url]
    )
  end

  defp with_url(claims, url) when url in [nil, false], do: claims
  defp with_url(claims, url), do: Map.put(claims, "url", url)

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
