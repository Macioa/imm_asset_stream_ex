defmodule ImmAssetStream do
  @moduledoc """
  Private, versioned file downloads on top of Waffle.

  `use` it in a module of your app, then store files and grant downloads through that module.
  Options are read from the app's config under the module's name. See `ImmAssetStream.Config`.

  ## Examples

      defmodule MyApp.Assets do
        use ImmAssetStream, otp_app: :my_app
      end

      {:ok, asset} = MyApp.Assets.store("report-42", "/tmp/report.pdf", owner: {:account, id}, tags: ["reports"])
      {:ok, grant} = MyApp.Assets.grant("report-42", subject)
  """
  alias ImmAssetStream.{Asset, Config, Grants, Storage, Subject}

  @doc false
  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      @otp_app Keyword.fetch!(opts, :otp_app)

      @doc "The checked options from the app's config."
      def config, do: ImmAssetStream.Config.read!(@otp_app, __MODULE__)

      @doc "Stores a new revision of an asset. See `ImmAssetStream.store/4`."
      def store(asset_id, file, access \\ []), do: ImmAssetStream.store(config(), asset_id, file, access)

      @doc "Lets a subject download an asset. See `ImmAssetStream.grant/4`."
      def grant(asset_id, subject, opts \\ []), do: ImmAssetStream.grant(config(), asset_id, subject, opts)

      @doc "Checks a token and its holder's access now. See `ImmAssetStream.verify/2`."
      def verify(token), do: ImmAssetStream.verify(config(), token)

      @doc "Deletes revisions replaced too long ago. See `ImmAssetStream.prune/2`."
      def prune(now \\ DateTime.utc_now()), do: ImmAssetStream.prune(config(), now)
    end
  end

  @doc """
  Uploads a file as a new revision and makes it the current one.

  `access` takes `:owner`, `:tags`, `:groups` and `:public`. A failed upload changes nothing.
  """
  @spec store(Config.t(), String.t(), term(), keyword()) :: {:ok, Asset.t()} | {:error, term()}
  def store(config, asset_id, file, access),
    do: config |> Storage.store(asset_id, file, access) |> tell(:store, asset_id)

  @doc """
  Grants a subject one download, or says why not.

  Options: `:variant` (default "original") and `:revision`, to continue an earlier download.
  """
  @spec grant(Config.t(), String.t(), Subject.t() | nil, keyword()) ::
          {:ok, map()} | {:error, :not_found | :revision_gone | term()}
  def grant(config, asset_id, subject, opts),
    do: config |> Grants.grant(asset_id, subject, opts) |> tell(:grant, asset_id)

  @doc "The file a token opens, after checking its holder's access again. `:error` for any other token."
  @spec verify(Config.t(), String.t()) :: {:ok, map()} | :error
  def verify(config, token), do: config |> Grants.verify(token) |> tell(:verify, nil)

  @doc "Deletes the revisions replaced before `keep_revisions_for`. Returns how many went."
  @spec prune(Config.t(), DateTime.t()) :: {:ok, non_neg_integer()}
  def prune(config, now), do: config |> Storage.prune(now) |> tell(:prune, nil)

  defp tell(result, action, asset_id) do
    :telemetry.execute([:imm_asset_stream, action], %{count: 1}, %{asset_id: asset_id, result: outcome(result)})
    result
  end

  defp outcome({:ok, _value}), do: :ok
  defp outcome({:error, reason}) when is_atom(reason), do: reason
  defp outcome(_error), do: :error
end
