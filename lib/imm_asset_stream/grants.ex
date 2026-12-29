defmodule ImmAssetStream.Grants do
  @moduledoc """
  Turns "may I download this" into a URL and a token, and checks tokens when they come back.

  ## Examples

      {:ok, grant} = ImmAssetStream.Grants.grant(config, "report-42", subject, [])
      {:ok, %{file: file}} = ImmAssetStream.Grants.verify(config, grant.token)
  """
  alias ImmAssetStream.{Asset, Claims, Config, Policy, Subject}

  @doc """
  Grants one download. The current revision decides who may read it, also when an older one is asked
  for. A missing asset and a forbidden one give the same answer.
  """
  @spec grant(Config.t(), String.t(), Subject.t() | nil, keyword()) :: {:ok, map()} | {:error, term()}
  def grant(%{catalog: catalog} = config, asset_id, subject, opts) do
    variant = to_string(opts[:variant] || "original")

    with {:ok, current} <- catalog.fetch(asset_id, :current),
         true <- allowed?(config, subject, current),
         {:ok, asset} <- pinned(catalog, current, opts[:revision]),
         %{^variant => file} <- asset.files do
      issue(config, asset, variant, file, subject)
    else
      {:error, reason} -> {:error, reason}
      _missing_or_refused -> {:error, :not_found}
    end
  end

  defp allowed?(%{auth: auth}, subject, asset), do: Policy.allowed?(subject, asset, &auth.holds?(subject, &1, &2, &3))

  defp pinned(_catalog, current, nil), do: {:ok, current}
  defp pinned(_catalog, %Asset{revision: revision} = current, revision), do: {:ok, current}

  defp pinned(catalog, %Asset{id: id}, revision) do
    with :error <- catalog.fetch(id, revision), do: {:error, :revision_gone}
  end

  defp issue(%{ttl: ttl, token: token} = config, asset, variant, file, subject) do
    now = DateTime.utc_now()

    with {:ok, signed} <- signed_url(config, asset, file),
         claims = Claims.new(asset, variant, subject, now: now, ttl: ttl, url: config.bind == :url && signed),
         {:ok, token} <- token.sign(claims) do
      {via, url} = route(config, signed)

      {:ok,
       %{
         asset_id: asset.id,
         variant: variant,
         revision: asset.revision,
         etag: file.etag,
         size: file.size,
         content_type: file.content_type,
         resumable: is_nil(file.encoding),
         via: via,
         url: url,
         token: token,
         expires_at: claims["exp"]
       }}
    end
  end

  defp signed_url(%{origin: origin, definition: definition, ttl: ttl}, %Asset{bucket: bucket}, %{key: key}) do
    case origin.signed_url(%{definition: definition, bucket: bucket, key: key}, ttl) do
      :unsupported -> {:ok, nil}
      result -> result
    end
  end

  defp route(%{via: :s3}, url) when is_binary(url), do: {:s3, url}
  defp route(%{via: :edge, edge_url: url}, _signed), do: {:edge, url}
  defp route(%{server_url: url}, _signed), do: {:server, url}

  @doc "The asset, file and claims behind a token, while its holder may still read the asset."
  @spec verify(Config.t(), String.t()) :: {:ok, map()} | :error
  def verify(%{catalog: catalog, token: token} = config, encoded) do
    with {:ok, claims} <- token.verify(encoded),
         {:ok, %{"aid" => id, "rev" => revision, "var" => variant} = claims} <- Claims.check(claims, DateTime.utc_now()),
         {:ok, current} <- catalog.fetch(id, :current),
         {:ok, subject} <- load(config, claims["sub"]),
         true <- allowed?(config, subject, current),
         {:ok, asset} <- pinned(catalog, current, revision),
         true <- Claims.match?(claims, asset) do
      {:ok, %{claims: claims, asset: asset, file: asset.files[variant]}}
    else
      _refused -> :error
    end
  end

  defp load(_config, nil), do: {:ok, nil}
  defp load(%{auth: auth}, id), do: auth.load(id)

  @doc "A fresh signed URL for a file from `verify/2`, or nil when its storage can't sign one."
  @spec origin_url(Config.t(), map()) :: {:ok, String.t() | nil} | {:error, term()}
  def origin_url(config, %{asset: asset, file: file}), do: signed_url(config, asset, file)
end
