defmodule ImmAssetStream.Config do
  @schema NimbleOptions.new!(
            auth: [type: :atom, required: true, doc: "Module with the `ImmAssetStream.Auth` behaviour."],
            token: [type: :atom, required: true, doc: "Module with the `ImmAssetStream.Token` behaviour."],
            catalog: [type: :atom, required: true, doc: "Module with the `ImmAssetStream.Catalog` behaviour."],
            definition: [type: :atom, required: true, doc: "Waffle definition that uses `ImmAssetStream.Definition`."],
            via: [
              type: {:in, [:s3, :edge, :server]},
              default: :s3,
              doc: "Where clients fetch the bytes. Storage that can't sign URLs, like local disk, uses `:server`."
            ],
            server_url: [type: :string, default: "/assets/stream", doc: "Address of `ImmAssetStream.Plug.Stream`."],
            edge_url: [type: :string, doc: "Address of the edge function. Needed for `via: :edge`."],
            edge_secret: [type: :string, doc: "Shared with the edge function, which sends it to `/assets/verify`."],
            bind: [
              type: {:in, [:key, :url]},
              default: :key,
              doc: "What the token carries. `:url` adds the signed URL, which anyone holding the token can read."
            ],
            ttl: [type: :pos_integer, default: 300, doc: "Seconds a token and a signed URL last."],
            keep_revisions_for: [
              type: {:tuple, [:pos_integer, {:in, [:second, :minute, :hour, :day]}]},
              default: {7, :day},
              doc: "How long a replaced revision can still be downloaded."
            ],
            origin: [type: :atom, doc: "Module with the `ImmAssetStream.Origin` behaviour, for other Waffle storage."]
          )

  @moduledoc """
  Reads and checks the options.

  ## Options

  #{NimbleOptions.docs(@schema)}

  ## Examples

      config :my_app, MyApp.Assets,
        auth: MyApp.AssetAuth,
        token: MyApp.AssetToken,
        catalog: MyApp.AssetCatalog,
        definition: MyApp.AssetFile
  """

  @type t :: %{required(atom()) => term()}

  @doc "The options of a module in an app's config. Raises when one is missing or wrong."
  @spec read!(atom(), module()) :: t()
  def read!(otp_app, module), do: otp_app |> Application.get_env(module, []) |> new!()

  @doc "Checks a keyword list of options."
  @spec new!(keyword()) :: t()
  def new!(opts) do
    config = opts |> NimbleOptions.validate!(@schema) |> Map.new()
    if config.via == :edge and is_nil(config[:edge_url]), do: raise(ArgumentError, "via: :edge needs edge_url")
    Map.put_new_lazy(config, :origin, fn -> origin(config.definition) end)
  end

  defp origin(definition) do
    case definition.__storage() do
      Waffle.Storage.Local -> ImmAssetStream.Origin.Local
      Waffle.Storage.S3 -> ImmAssetStream.Origin.S3
      other -> raise ArgumentError, "Waffle storage #{inspect(other)} needs an origin: option"
    end
  end
end
