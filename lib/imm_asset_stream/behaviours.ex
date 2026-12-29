defmodule ImmAssetStream.Auth do
  @moduledoc """
  Connects your sign-in and permissions. The lib has no access rules of its own: it only asks.

  ## Examples

      defmodule MyApp.AssetAuth do
        @behaviour ImmAssetStream.Auth
        alias ImmAssetStream.{Asset, Subject}

        @impl true
        def subject(%{assigns: %{current_user: user}}), do: {:ok, %Subject{id: user.id, data: user}}
        def subject(_conn), do: :error

        @impl true
        def load(id), do: with(%{} = user <- MyApp.Users.get(id), do: {:ok, %Subject{id: id, data: user}})

        @impl true
        def allowed?(_subject, %Asset{public: true}), do: true
        def allowed?(nil, _asset), do: false
        def allowed?(%Subject{data: user}, asset), do: MyApp.Access.may_read?(user, asset.owner, asset.tags)
      end
  """
  alias ImmAssetStream.{Asset, Subject}

  @doc "Who is asking, from the request."
  @callback subject(Plug.Conn.t()) :: {:ok, Subject.t()} | :error

  @doc "The person a token was given to, by id. Anything but `{:ok, subject}` refuses the token."
  @callback load(id :: String.t()) :: {:ok, Subject.t()} | term()

  @doc """
  Whether the subject may read the asset now. The subject is nil when nobody is signed in. Anything but
  `true` refuses, so answer `true` only for access you recognize.
  """
  @callback allowed?(Subject.t() | nil, Asset.t()) :: boolean()
end

defmodule ImmAssetStream.Token do
  @moduledoc """
  Connects your tokens. The lib says which file a token opens. Your module adds the expiry, signs, and
  later checks both. Use a key of its own: a token signed with your sign-in key could be used to sign in.

  ## Examples

      defmodule MyApp.AssetToken do
        @behaviour ImmAssetStream.Token

        @impl true
        def sign(claims, ttl) do
          expires_at = DateTime.add(DateTime.utc_now(), ttl, :second)
          {:ok, MyApp.Tokens.sign(claims, expires_at, key: :assets), expires_at}
        end

        @impl true
        def verify(token), do: MyApp.Tokens.verify(token, key: :assets)
      end
  """

  @doc "Signs the claims, a map with string keys, for `ttl` seconds."
  @callback sign(claims :: map(), ttl :: pos_integer()) ::
              {:ok, token :: String.t(), expires_at :: DateTime.t()} | {:error, term()}

  @doc "The claims of a token that is genuine and has not expired. Anything but `{:ok, claims}` refuses it."
  @callback verify(token :: String.t()) :: {:ok, map()} | term()
end

defmodule ImmAssetStream.Catalog do
  @moduledoc """
  Connects the place where you keep assets and their revisions, such as your own schema and context.

  ## Examples

      {:ok, asset} = MyApp.AssetCatalog.fetch("report-42", :current)
  """
  alias ImmAssetStream.Asset

  @doc "One revision, or the current one."
  @callback fetch(asset_id :: String.t(), revision :: String.t() | :current) :: {:ok, Asset.t()} | :error

  @doc """
  Saves a revision as the current one, and sets `replaced_at` on the one before. Do both or neither, and
  let an asset have only one current revision.
  """
  @callback commit(Asset.t()) :: {:ok, Asset.t()} | {:error, term()}

  @doc "The revisions replaced before a moment. Never a current one."
  @callback expired(before :: DateTime.t()) :: [Asset.t()]

  @doc "Removes a revision."
  @callback forget(Asset.t()) :: :ok | {:error, term()}
end

defmodule ImmAssetStream.Origin do
  @moduledoc """
  Reads stored files. The lib has one for S3 and one for local disk; write one for other Waffle storage.

  ## Examples

      config :my_app, MyApp.Assets, origin: MyApp.GcsOrigin
  """
  alias ImmAssetStream.Asset

  @typedoc "The Waffle definition, and the file's bucket and key."
  @type place :: %{definition: module(), bucket: String.t() | nil, key: String.t()}

  @doc "The ETag, size and content encoding of a stored file."
  @callback head(place()) ::
              {:ok, %{etag: String.t(), size: non_neg_integer(), encoding: String.t() | nil}} | {:error, term()}

  @doc "A URL that opens the file for some seconds, or `:unsupported`."
  @callback signed_url(place(), ttl :: pos_integer()) :: {:ok, String.t()} | :unsupported | {:error, term()}

  @doc "Sends part of the file. The headers are already on the conn."
  @callback send(
              Plug.Conn.t(),
              place(),
              Asset.file(),
              {status :: 200 | 206, offset :: non_neg_integer(), length :: non_neg_integer()}
            ) ::
              Plug.Conn.t()

  @doc "Deletes the file. Deleting one that is gone is fine."
  @callback delete(place()) :: :ok | {:error, term()}
end
