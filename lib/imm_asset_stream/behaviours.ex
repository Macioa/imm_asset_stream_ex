defmodule ImmAssetStream.Auth do
  @moduledoc """
  Connects your sign-in and permissions. Any auth system fits behind these three functions.

  ## Examples

      defmodule MyApp.AssetAuth do
        @behaviour ImmAssetStream.Auth
        alias ImmAssetStream.Subject

        @impl true
        def subject(%{assigns: %{current_user: user}}), do: {:ok, %Subject{id: user.id, data: user}}
        def subject(_conn), do: :error

        @impl true
        def load(id), do: with(%{} = user <- MyApp.Users.get(id), do: {:ok, %Subject{id: id, data: user}})

        @impl true
        def holds?(%Subject{data: user}, owner, tags, groups), do: MyApp.Access.any?(user, owner, tags, groups)
      end
  """
  alias ImmAssetStream.{Asset, Subject}

  @doc "Who is asking, from the request."
  @callback subject(Plug.Conn.t()) :: {:ok, Subject.t()} | :error

  @doc "The person a token was given to, by id. Anything but `{:ok, subject}` refuses the token."
  @callback load(id :: String.t()) :: {:ok, Subject.t()} | term()

  @doc """
  Whether the subject holds any of the tags or groups from the owner, or everywhere when it is nil.
  With no tags and no groups, whether the subject belongs to the owner.
  """
  @callback holds?(Subject.t(), Asset.owner(), tags :: [String.t()], groups :: [String.t()]) :: boolean()
end

defmodule ImmAssetStream.Token do
  @moduledoc """
  Signs and checks tokens, normally PASETO v4.public. Use a key of its own: a token signed with your
  sign-in key could be used to sign in.

  ## Examples

      defmodule MyApp.AssetToken do
        @behaviour ImmAssetStream.Token

        @impl true
        def sign(claims), do: {:ok, claims |> Jason.encode!() |> MyApp.Paseto.sign(secret_key())}

        @impl true
        def verify(token) do
          with {:ok, json} <- MyApp.Paseto.open(token, public_key()), do: Jason.decode(json)
        end
      end
  """

  @doc "Signs the claims, a map with string keys."
  @callback sign(claims :: map()) :: {:ok, String.t()} | {:error, term()}

  @doc "The claims of a token with a good signature. The lib checks the type and expiry itself."
  @callback verify(token :: String.t()) :: {:ok, map()} | term()
end

defmodule ImmAssetStream.Catalog do
  @moduledoc """
  Remembers assets and their revisions. `ImmAssetStream.Catalog.Ecto` is a ready-made one.

  ## Examples

      {:ok, asset} = MyApp.AssetCatalog.fetch("report-42", :current)
  """
  alias ImmAssetStream.Asset

  @doc "One revision, or the current one."
  @callback fetch(asset_id :: String.t(), revision :: String.t() | :current) :: {:ok, Asset.t()} | :error

  @doc "Saves a revision as the current one, and marks the one before as replaced."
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
