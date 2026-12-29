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
  @moduledoc "Signs with the asset key, which is not the sign-in key."
  @behaviour ImmAssetStream.Token
  alias TestApp.Paseto

  def public_key, do: "asset key" |> Paseto.keypair() |> elem(0)

  @impl true
  def sign(claims), do: {:ok, claims |> Jason.encode!() |> Paseto.sign("asset key" |> Paseto.keypair() |> elem(1))}

  @impl true
  def verify(token), do: with({:ok, json} <- Paseto.open(token, public_key()), do: Jason.decode(json))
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
  alias ImmAssetStream.Subject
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
  def holds?(%Subject{id: id}, {:account, account}, [], []), do: account in elem(People.get(id), 0)

  def holds?(%Subject{id: id}, owner, tags, groups) do
    {_accounts, held} = People.get(id)
    Enum.any?(tags ++ groups, &({owner, &1} in held))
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
  def holds?(%Subject{data: :admin}, _owner, _tags, _groups), do: true
  def holds?(%Subject{data: role}, nil, tags, _groups), do: to_string(role) in tags
  def holds?(_subject, _owner, _tags, _groups), do: false
end

defmodule TestApp.Repo do
  @moduledoc false
  use Ecto.Repo, otp_app: :imm_asset_stream_ex, adapter: Ecto.Adapters.SQLite3
end

defmodule TestApp.Migration do
  @moduledoc false
  use Ecto.Migration

  alias ImmAssetStream.Catalog.Ecto, as: Store

  def up, do: Store.up()
  def down, do: Store.down()
end

defmodule TestApp.AssetCatalog do
  @moduledoc false
  use ImmAssetStream.Catalog.Ecto, repo: TestApp.Repo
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
