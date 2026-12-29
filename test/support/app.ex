defmodule TestApp.Paseto do
  @moduledoc "The PASETO v4.public that an app brings along, as Immutable Stack's auth app has."
  @header "v4.public."

  def sign(message, secret) do
    signature = :crypto.sign(:eddsa, :none, pae(message), [secret, :ed25519])
    @header <> Base.url_encode64(message <> signature, padding: false)
  end

  def open(@header <> body, public) do
    with {:ok, raw} when byte_size(raw) > 64 <- Base.url_decode64(body, padding: false),
         message = binary_part(raw, 0, byte_size(raw) - 64),
         signature = binary_part(raw, byte_size(raw), -64),
         true <- :crypto.verify(:eddsa, :none, pae(message), signature, [public, :ed25519]) do
      {:ok, message}
    else
      _ -> :error
    end
  end

  def open(_token, _public), do: :error

  def keypair(seed), do: :crypto.generate_key(:eddsa, :ed25519, :crypto.hash(:sha256, seed))

  defp pae(message),
    do: Enum.reduce([@header, message, "", ""], le64(4), &(&2 <> le64(byte_size(&1)) <> &1))

  defp le64(n), do: <<n::little-unsigned-64>>
end

defmodule TestApp.AssetToken do
  @moduledoc "Signs with the asset key, which is not the sign-in key, and checks the expiry."
  @behaviour ImmAssetStream.Token
  alias TestApp.Paseto

  @impl true
  def sign(claims, ttl) do
    expires_at = DateTime.add(DateTime.utc_now(), ttl, :second)
    {_public, secret} = Paseto.keypair("asset key")
    claims = Map.merge(claims, %{"typ" => "asset", "exp" => DateTime.to_iso8601(expires_at)})
    {:ok, claims |> Jason.encode!() |> Paseto.sign(secret), expires_at}
  end

  @impl true
  def verify(token) do
    {public, _secret} = Paseto.keypair("asset key")

    with {:ok, json} <- Paseto.open(token, public),
         {:ok, %{"typ" => "asset", "exp" => exp} = claims} <- Jason.decode(json),
         {:ok, expires_at, _offset} <- DateTime.from_iso8601(exp),
         :gt <- DateTime.compare(expires_at, DateTime.utc_now()) do
      {:ok, claims}
    else
      _refused -> :error
    end
  end
end

defmodule TestApp.People do
  @moduledoc "Who holds what, changed by tests while the app runs. A user is `{accounts, [{owner, label}]}`."
  use Agent

  def start_link(_opts), do: Agent.start_link(fn -> %{} end, name: __MODULE__)
  def put(id, accounts, held \\ []), do: Agent.update(__MODULE__, &Map.put(&1, id, {accounts, held}))
  def get(id), do: Agent.get(__MODULE__, & &1[id])
end

defmodule TestApp.AssetAuth do
  @moduledoc "Accounts, tags and groups, read live as Immutable Stack does. The user comes from a header."
  @behaviour ImmAssetStream.Auth
  alias ImmAssetStream.{Asset, Subject}
  alias TestApp.People

  @impl true
  def subject(conn) do
    case Plug.Conn.get_req_header(conn, "x-user") do
      [id] -> load(id)
      _none -> :error
    end
  end

  @impl true
  def load(id), do: if(People.get(id), do: {:ok, %Subject{id: id}}, else: :error)

  @impl true
  def allowed?(_subject, %Asset{public: true}), do: true
  def allowed?(nil, _asset), do: false
  def allowed?(%Subject{id: id}, %Asset{owner: {:user, id}}), do: true

  def allowed?(%Subject{id: id}, %Asset{owner: {:account, account}, tags: [], groups: []}),
    do: account in elem(People.get(id), 0)

  def allowed?(%Subject{id: id}, %Asset{owner: owner, tags: tags, groups: groups}) do
    {_accounts, held} = People.get(id)
    where = if match?({:account, _id}, owner), do: owner
    Enum.any?(tags ++ groups, &({where, &1} in held))
  end
end

defmodule TestApp.RoleAuth do
  @moduledoc "An unrelated system: signed-in staff have one role, and there are no accounts."
  @behaviour ImmAssetStream.Auth
  alias ImmAssetStream.Subject

  @impl true
  def subject(%{assigns: %{role: role}}), do: load(role)
  def subject(_conn), do: :error

  @impl true
  def load(role) when role in ~w(admin editor viewer), do: {:ok, %Subject{id: role, data: String.to_atom(role)}}
  def load(_role), do: :error

  @impl true
  def allowed?(%Subject{data: :admin}, _asset), do: true
  def allowed?(%Subject{data: role}, %{tags: tags}), do: to_string(role) in tags
  def allowed?(nil, _asset), do: false
end

defmodule TestApp.AssetCatalog do
  @moduledoc "Keeps revisions in memory. An app keeps them in its database."
  @behaviour ImmAssetStream.Catalog
  use Agent

  def start_link(_opts), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @impl true
  def fetch(id, :current), do: find(&(&1.id == id and is_nil(&1.replaced_at)))
  def fetch(id, revision), do: find(&(&1.id == id and &1.revision == revision))

  defp find(match?), do: with(nil <- Enum.find(all(), match?), do: :error) |> found()
  defp found(:error), do: :error
  defp found(asset), do: {:ok, asset}

  @impl true
  def commit(asset) do
    Agent.update(__MODULE__, fn assets ->
      assets |> Map.new(fn {key, one} -> {key, replace(one, asset.id)} end) |> Map.put(asset.revision, asset)
    end)

    {:ok, asset}
  end

  defp replace(%{id: id, replaced_at: nil} = asset, id), do: %{asset | replaced_at: DateTime.utc_now()}
  defp replace(asset, _id), do: asset

  @impl true
  def expired(before), do: Enum.filter(all(), &(&1.replaced_at && DateTime.before?(&1.replaced_at, before)))

  @impl true
  def forget(asset), do: Agent.update(__MODULE__, &Map.delete(&1, asset.revision))

  defp all, do: Agent.get(__MODULE__, &Map.values/1)
end

defmodule TestApp.LocalFile do
  @moduledoc "Two variants on local disk. The second has a name of its own."
  use Waffle.Definition
  use ImmAssetStream.Definition, prefix: "assets"

  @versions [:original, :thumb]
  def __storage, do: Waffle.Storage.Local
  def storage_dir_prefix, do: "test/tmp"
  def filename(:thumb, {file, _scope}), do: "small_" <> Path.basename(file.file_name, Path.extname(file.file_name))
  def filename(_variant, {file, _scope}), do: Path.basename(file.file_name, Path.extname(file.file_name))
  def validate({%{file_name: name}, _scope}), do: Path.extname(name) != ".exe"
end

defmodule TestApp.S3File do
  @moduledoc false
  use Waffle.Definition
  use ImmAssetStream.Definition, prefix: "assets"

  def __storage, do: Waffle.Storage.S3
  def bucket, do: "test-assets"
end

defmodule TestApp.LocalAssets do
  @moduledoc false
  use ImmAssetStream, otp_app: :imm_asset_stream_ex
end

defmodule TestApp.S3Assets do
  @moduledoc false
  use ImmAssetStream, otp_app: :imm_asset_stream_ex
end

defmodule TestApp.RoleAssets do
  @moduledoc false
  use ImmAssetStream, otp_app: :imm_asset_stream_ex
end

defmodule TestApp.Router do
  @moduledoc "Serves both storages. `/s3` and `/local` take the three plugs, and `/people` changes access."
  use Plug.Router

  alias ImmAssetStream.Plug.HTTP

  plug(:cors)
  plug(:match)
  plug(Plug.Parsers, parsers: [:json], json_decoder: Jason, pass: ["*/*"])
  plug(:dispatch)

  forward("/local/grants", to: ImmAssetStream.Plug.Grants, init_opts: [assets: TestApp.LocalAssets])
  forward("/local/verify", to: ImmAssetStream.Plug.Verify, init_opts: [assets: TestApp.LocalAssets])
  forward("/local/stream", to: ImmAssetStream.Plug.Stream, init_opts: [assets: TestApp.LocalAssets])
  forward("/s3/grants", to: ImmAssetStream.Plug.Grants, init_opts: [assets: TestApp.S3Assets])
  forward("/s3/verify", to: ImmAssetStream.Plug.Verify, init_opts: [assets: TestApp.S3Assets])
  forward("/s3/stream", to: ImmAssetStream.Plug.Stream, init_opts: [assets: TestApp.S3Assets])

  put "/people/:id" do
    TestApp.People.put(id, [], Enum.map(conn.body_params["tags"], &{nil, &1}))
    send_resp(conn, 204, "")
  end

  put "/files/:storage/:id" do
    assets = %{"local" => TestApp.LocalAssets, "s3" => TestApp.S3Assets}[storage]
    {:ok, bytes, conn} = read_body(conn, length: 500_000_000)
    {:ok, _asset} = assets.store(id, %{filename: "file.bin", binary: bytes}, tags: ["reports"])
    send_resp(conn, 204, "")
  end

  put "/random/:storage/:id/:size" do
    assets = %{"local" => TestApp.LocalAssets, "s3" => TestApp.S3Assets}[storage]
    bytes = size |> String.to_integer() |> :crypto.strong_rand_bytes()
    {:ok, _asset} = assets.store(id, %{filename: "file.bin", binary: bytes}, tags: ["reports"])
    sha = :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)
    HTTP.json(conn, 200, %{sha: sha})
  end

  get "/memory" do
    # What an upload left behind would hide what a download adds
    if conn.query_string == "settle", do: collect_garbage()
    body = %{total: :erlang.memory(:total), processes: length(Process.list())}
    HTTP.json(conn, 200, body)
  end

  match(_, do: send_resp(conn, 404, ""))

  defp cors(conn, _opts) do
    conn =
      merge_resp_headers(conn, [
        {"access-control-allow-origin", "*"},
        {"access-control-allow-headers", "authorization, content-type, x-user, range, if-match"},
        {"access-control-allow-methods", "GET, POST, PUT"},
        {"access-control-expose-headers", "etag, content-range"}
      ])

    if conn.method == "OPTIONS", do: conn |> send_resp(204, "") |> halt(), else: conn
  end

  # Without waiting for each one: a process that reads from the terminal never answers
  defp collect_garbage do
    Enum.each(Process.list(), &:erlang.garbage_collect(&1, async: :settle))
    Process.sleep(500)
  end
end
