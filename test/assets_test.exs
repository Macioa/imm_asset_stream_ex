defmodule ImmAssetStream.AssetsTest do
  @moduledoc "Storing, granting and the three plugs, on local disk and S3."
  use ExUnit.Case, async: true

  import Plug.Conn, only: [get_resp_header: 2, put_req_header: 3, assign: 3]
  import Plug.Test, only: [conn: 2, conn: 3]

  alias ImmAssetStream.{Config, Grants, Subject}
  alias ImmAssetStream.Origin.Local
  alias TestApp.{AssetCatalog, AssetToken, LocalAssets, Paseto, People, RoleAssets, Router, S3Assets}

  setup do
    user = unique("user")
    People.put(user, ["acme"], [{nil, "reports"}])
    {:ok, user: user, subject: %Subject{id: user}, id: unique("asset")}
  end

  defp unique(name), do: "#{name}-#{System.unique_integer([:positive])}"
  defp file(bytes, name \\ "report.txt"), do: %{filename: name, binary: bytes}

  defp request(conn), do: Router.call(conn, Router.init([]))
  defp json(conn), do: Jason.decode!(conn.resp_body)

  defp ask(path, user, params) do
    conn(:post, path, Jason.encode!(params))
    |> put_req_header("content-type", "application/json")
    |> then(&if(user, do: put_req_header(&1, "x-user", user), else: &1))
    |> request()
  end

  defp stream(path, token, headers \\ []) do
    [{"authorization", "Bearer " <> token} | headers]
    |> Enum.reduce(conn(:get, path), fn {name, value}, conn -> put_req_header(conn, name, value) end)
    |> request()
  end

  defp configure(assets, opts), do: assets.config() |> Map.merge(Map.new(opts))
  defp grant!(assets, id, subject), do: with({:ok, grant} <- assets.grant(id, subject), do: grant)

  for {assets, path, tag} <- [{LocalAssets, "/local", :local}, {S3Assets, "/s3", :s3}] do
    describe "#{tag}" do
      @describetag tag
      @assets assets
      @path path

      test "W1 stores a path and a binary, and streams them back", %{id: id, subject: subject} do
        path = Path.join(System.tmp_dir!(), id <> ".txt")
        File.write!(path, "from a path")
        on_exit(fn -> File.rm(path) end)

        for {source, bytes} <- [{path, "from a path"}, {file("from memory"), "from memory"}] do
          {:ok, asset} = @assets.store(id, source, tags: ["reports"])
          assert asset.files["original"].size == byte_size(bytes)
          grant = grant!(@assets, id, subject)
          assert %{status: 200, resp_body: ^bytes} = stream(@path <> "/stream", grant.token)
        end
      end

      test "W3 a key is never written twice", %{id: id, subject: subject} do
        {:ok, one} = @assets.store(id, file("one"), tags: ["reports"])
        {:ok, two} = @assets.store(id, file("two"), tags: ["reports"])
        assert one.files["original"].key != two.files["original"].key

        {:ok, old} = @assets.grant(id, subject, revision: one.revision)
        assert stream(@path <> "/stream", old.token).resp_body == "one"
        assert stream(@path <> "/stream", grant!(@assets, id, subject).token).resp_body == "two"
      end

      test "W5, G8 pruning removes only what was replaced long ago", %{id: id, subject: subject} do
        {:ok, one} = @assets.store(id, file("one"), tags: ["reports"])
        {:ok, two} = @assets.store(id, file("two"), tags: ["reports"])
        {:ok, asset} = AssetCatalog.fetch(id, one.revision)
        config = configure(@assets, catalog: only(asset))

        assert {:ok, 0} = ImmAssetStream.prune(config, DateTime.utc_now())
        assert {:ok, _grant} = @assets.grant(id, subject, revision: one.revision)

        assert {:ok, 1} = ImmAssetStream.prune(config, DateTime.add(DateTime.utc_now(), 8, :day))
        assert {:error, :revision_gone} = @assets.grant(id, subject, revision: one.revision)

        assert {:error, _gone} =
                 config.origin.head(%{
                   definition: config.definition,
                   bucket: one.bucket,
                   key: one.files["original"].key
                 })

        {:ok, current} = @assets.grant(id, subject, revision: two.revision)
        assert stream(@path <> "/stream", current.token).resp_body == "two"
      end

      test "S2, S3, S4 parts, wrong parts and changed files", %{id: id, subject: subject} do
        {:ok, asset} = @assets.store(id, file("0123456789"), tags: ["reports"])
        etag = asset.files["original"].etag
        token = grant!(@assets, id, subject).token
        get = &stream(@path <> "/stream", token, &1)

        for {range, body, content_range} <- [
              {"bytes=4-", "456789", "bytes 4-9/10"},
              {"bytes=2-5", "2345", "bytes 2-5/10"},
              {"bytes=-3", "789", "bytes 7-9/10"}
            ] do
          conn = get.([{"range", range}, {"if-match", etag}])

          assert {206, ^body, [^content_range], [^etag]} =
                   {conn.status, conn.resp_body, header(conn, "content-range"), header(conn, "etag")}
        end

        outside = get.([{"range", "bytes=10-"}])
        assert {416, ["bytes */10"]} = {outside.status, header(outside, "content-range")}
        assert %{status: 412, resp_body: ""} = get.([{"range", "bytes=4-"}, {"if-match", ~s("x")}])
        assert %{status: 200, resp_body: "0123456789"} = get.([{"range", "bytes=4-"}, {"if-range", ~s("x")}])
      end

      test "an empty file", %{id: id, subject: subject} do
        {:ok, _asset} = @assets.store(id, file(""), tags: ["reports"])
        assert %{status: 200, resp_body: ""} = stream(@path <> "/stream", grant!(@assets, id, subject).token)
      end
    end
  end

  defp header(conn, name), do: get_resp_header(conn, name)

  # A catalog that knows one replaced revision, so tests running at once don't prune each other
  defp only(asset) do
    name = Module.concat(__MODULE__, "Only#{System.unique_integer([:positive])}")

    Module.create(
      name,
      quote do
        def expired(before),
          do: Enum.filter([unquote(Macro.escape(asset))], &(DateTime.compare(&1.replaced_at, before) == :lt))

        defdelegate forget(asset), to: TestApp.AssetCatalog
      end,
      Macro.Env.location(__ENV__)
    )

    name
  end

  describe "S3 grants" do
    @describetag :s3

    test "G1 a signed URL that gives the exact bytes, and every field of the contract", %{id: id, user: user} do
      bytes = :crypto.strong_rand_bytes(300_000)
      {:ok, asset} = S3Assets.store(id, file(bytes, "data.pdf"), tags: ["reports"])
      %{status: 200} = conn = ask("/s3/grants", user, %{asset_id: id})
      etag = asset.files["original"].etag

      assert %{
               "asset_id" => ^id,
               "variant" => "original",
               "revision" => _,
               "etag" => ^etag,
               "size" => 300_000,
               "content_type" => "application/pdf",
               "resumable" => true,
               "via" => "s3",
               "url" => "http" <> _ = url,
               "token" => "v4.public." <> _,
               "expires_at" => _
             } = json(conn)

      assert Req.get!(url, raw: true).body == bytes
      assert %{status: 206, body: part} = Req.get!(url, raw: true, headers: [range: "bytes=299990-", if_match: etag])
      assert part == binary_part(bytes, 299_990, 10)
    end

    test "G2 the URL and the token stop working", %{id: id, subject: subject} do
      {:ok, _asset} = S3Assets.store(id, file("secret"), tags: ["reports"])
      config = configure(S3Assets, ttl: 2)
      {:ok, grant} = ImmAssetStream.grant(config, id, subject, [])
      assert grant.url =~ "X-Amz-Expires=2"
      assert {:ok, _verified} = S3Assets.verify(grant.token)
      Process.sleep(3000)
      assert :error = S3Assets.verify(grant.token)
    end

    test "G3, G4 the token names the stored object, and the URL when asked", %{id: id, subject: subject} do
      {:ok, asset} = S3Assets.store(id, file("x"), tags: ["reports"])
      key = asset.files["original"].key
      {:ok, claims} = AssetToken.verify(grant!(S3Assets, id, subject).token)
      assert %{"bucket" => "test-assets", "key" => ^key, "size" => 1} = claims
      refute Map.has_key?(claims, "url")

      {:ok, bound} = ImmAssetStream.grant(configure(S3Assets, bind: :url), id, subject, [])
      assert {:ok, %{"url" => url}} = AssetToken.verify(bound.token)
      assert url == bound.url
    end

    test "E8 only the edge may ask about a token", %{id: id, subject: subject} do
      {:ok, _asset} = S3Assets.store(id, file("x"), tags: ["reports"])
      body = %{token: grant!(S3Assets, id, subject).token}

      ask = fn secret ->
        conn(:post, "/s3/verify", Jason.encode!(body))
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> secret)
        |> request()
      end

      assert %{"active" => true, "origin_url" => "http" <> _} = json(ask.("edge secret"))
      refused = ask.("wrong")
      assert refused.status == 401
      refute refused.resp_body =~ "origin_url"
    end
  end

  describe "tokens" do
    setup %{id: id} do
      {:ok, asset} = LocalAssets.store(id, file("mine"), tags: ["reports"])
      {:ok, asset: asset}
    end

    test "G5 changing any claim breaks it", %{id: id, subject: subject} do
      "v4.public." <> body = grant!(LocalAssets, id, subject).token
      raw = Base.url_decode64!(body, padding: false)
      claims = raw |> binary_part(0, byte_size(raw) - 64) |> Jason.decode!()
      signature = binary_part(raw, byte_size(raw), -64)

      for {name, _value} <- claims do
        forged = claims |> Map.put(name, "x") |> Jason.encode!()
        token = "v4.public." <> Base.url_encode64(forged <> signature, padding: false)
        assert LocalAssets.verify(token) == :error
        assert stream("/local/stream", token).status == 401
      end
    end

    test "G6 it opens its own asset, whatever the address says", %{id: id, subject: subject} do
      other = unique("other")
      {:ok, other_asset} = LocalAssets.store(other, file("not yours"), tags: ["secret"])
      token = grant!(LocalAssets, id, subject).token

      assert stream("/local/stream/#{other}?asset_id=#{other}&key=#{other_asset.files["original"].key}", token).resp_body ==
               "mine"
    end

    test "G6, S6 correctly signed claims must still match the stored file", %{id: id, subject: subject} do
      {:ok, claims} = AssetToken.verify(grant!(LocalAssets, id, subject).token)

      for key <- ["../../mix.exs", "assets/other"] do
        {:ok, token, _expires_at} = AssetToken.sign(%{claims | "key" => key}, 60)
        assert LocalAssets.verify(token) == :error
      end

      place = %{definition: TestApp.LocalFile, bucket: nil, key: "../../mix.exs"}
      assert {:error, :unsafe_key} = Local.head(place)
    end

    test "G7 asset and sign-in tokens are not interchangeable", %{id: id, subject: subject} do
      {public, secret} = Paseto.keypair("sign-in key")
      assert Paseto.open(grant!(LocalAssets, id, subject).token, public) == :error

      exp = DateTime.utc_now() |> DateTime.add(60) |> DateTime.to_iso8601()
      access = %{"sub" => subject.id, "exp" => exp}
      assert LocalAssets.verify(access |> Jason.encode!() |> Paseto.sign(secret)) == :error
      {:ok, same_key, _expires_at} = AssetToken.sign(access, 60)
      assert LocalAssets.verify(same_key) == :error
    end
  end

  describe "access" do
    test "A3 a missing and a forbidden asset look the same", %{id: id, user: user} do
      {:ok, _asset} = LocalAssets.store(id, file("x"), tags: ["secret"])
      forbidden = ask("/local/grants", user, %{asset_id: id})
      missing = ask("/local/grants", user, %{asset_id: "nothing"})
      assert {forbidden.status, forbidden.resp_body} == {404, missing.resp_body}
      assert missing.status == 404
      assert ask("/local/grants", nil, %{asset_id: id}).status == 401
      assert ask("/local/grants", nil, %{asset_id: "nothing"}).status == 401
    end

    test "a forbidden asset says nothing about its revisions", %{id: id, user: user} do
      {:ok, _asset} = LocalAssets.store(id, file("x"), tags: ["secret"])
      assert ask("/local/grants", user, %{asset_id: id, revision: "gone"}).status == 404
    end

    test "A5 works with an unrelated auth system", %{id: id} do
      {:ok, _asset} = RoleAssets.store(id, file("x"), tags: ["editor"])

      status = fn role ->
        conn(:post, "/", %{"asset_id" => id})
        |> assign(:role, role)
        |> ImmAssetStream.Plug.Grants.call(RoleAssets)
        |> Map.get(:status)
      end

      assert [status.("admin"), status.("editor"), status.("viewer")] == [200, 200, 404]
      {:ok, grant} = RoleAssets.grant(id, %Subject{id: "editor", data: :editor})
      assert {:ok, _verified} = RoleAssets.verify(grant.token)
    end

    test "A6 removed access counts at once, for new grants and for tokens in hand", %{
      id: id,
      user: user,
      subject: subject
    } do
      {:ok, _asset} = LocalAssets.store(id, file("x"), tags: ["reports"])
      token = grant!(LocalAssets, id, subject).token
      People.put(user, ["acme"], [])
      assert LocalAssets.grant(id, subject) == {:error, :not_found}
      assert stream("/local/stream", token).status == 401
    end

    test "A1, A2, A4 the adapter decides, from the owner and labels it is given", %{
      id: id,
      user: user,
      subject: subject
    } do
      People.put(user, ["acme"], [{nil, "reports"}, {{:account, "acme"}, "finance"}])

      for {access, allowed} <- [
            {[owner: {:user, user}], true},
            {[owner: {:user, "someone"}], false},
            {[owner: {:user, "someone"}, tags: ["reports"]], true},
            {[owner: {:account, "acme"}], true},
            {[owner: {:account, "other"}], false},
            {[owner: {:account, "acme"}, groups: ["finance"]], true},
            {[owner: {:account, "other"}, groups: ["finance"]], false},
            {[owner: {:account, "acme"}, tags: ["reports"]], false},
            {[tags: ["reports"]], true},
            {[], false}
          ] do
        {:ok, _asset} = LocalAssets.store(id, file("x"), access)
        assert {access, match?({:ok, _grant}, LocalAssets.grant(id, subject))} == {access, allowed}
      end
    end

    defmodule Unsure do
      @moduledoc false
      def allowed?(_subject, _asset), do: nil
    end

    test "anything but true is a refusal", %{id: id, subject: subject} do
      {:ok, _asset} = LocalAssets.store(id, file("x"), public: true)
      assert {:error, :not_found} = Grants.grant(configure(LocalAssets, auth: Unsure), id, subject, [])
    end

    test "the current revision decides who may read an older one", %{id: id, subject: subject} do
      {:ok, one} = LocalAssets.store(id, file("one"), tags: ["reports"])
      {:ok, _two} = LocalAssets.store(id, file("two"), tags: ["secret"])
      assert LocalAssets.grant(id, subject, revision: one.revision) == {:error, :not_found}
    end

    test "public assets need a grant but no sign-in", %{id: id} do
      {:ok, _asset} = LocalAssets.store(id, file("open"), public: true)
      %{"token" => token} = "/local/grants" |> ask(nil, %{asset_id: id}) |> json()
      assert stream("/local/stream", token).resp_body == "open"
    end
  end

  describe "storing" do
    test "W2 every variant has a key and a grant of its own", %{id: id, subject: subject} do
      {:ok, asset} = LocalAssets.store(id, file("x"), tags: ["reports"])
      assert asset.files["thumb"].key =~ "/thumb/small_report.txt"
      {:ok, grant} = LocalAssets.grant(id, subject, variant: "thumb")
      assert {:ok, %{claims: %{"var" => "thumb"}}} = LocalAssets.verify(grant.token)
      assert LocalAssets.grant(id, subject, variant: "huge") == {:error, :not_found}
    end

    test "W4 a refused upload leaves the current revision", %{id: id} do
      {:ok, asset} = LocalAssets.store(id, file("x"), tags: ["reports"])
      assert {:error, _reason} = LocalAssets.store(id, file("x", "virus.exe"))
      assert {:ok, %{revision: revision}} = AssetCatalog.fetch(id, :current)
      assert revision == asset.revision
    end

    test "ids that would leave the folder are refused" do
      for id <- ["../x", "a/b", ".hidden", "", "a\\b", "a\n"],
          do: assert(LocalAssets.store(id, file("x")) == {:error, :invalid_id})
    end

    test "local storage is served by the server, whatever `via` says", %{id: id, subject: subject} do
      {:ok, _asset} = LocalAssets.store(id, file("x"), tags: ["reports"])
      assert %{via: :server, url: "/local/stream"} = grant!(LocalAssets, id, subject)
      edge = configure(LocalAssets, via: :edge, edge_url: "https://edge")
      assert {:ok, %{via: :edge, url: "https://edge"}} = Grants.grant(edge, id, subject, [])
    end
  end

  test "options are checked" do
    assert_raise NimbleOptions.ValidationError, fn -> Config.new!(auth: TestApp.AssetAuth) end

    assert_raise ArgumentError, "via: :edge needs edge_url", fn ->
      Config.new!(auth: A, token: B, catalog: C, definition: TestApp.S3File, via: :edge)
    end
  end

  test "reports what happened with telemetry", %{id: id, subject: subject} do
    handler = unique("handler")
    test = self()
    :telemetry.attach(handler, [:imm_asset_stream, :grant], fn _, _, meta, _ -> send(test, meta) end, nil)
    LocalAssets.grant(id, subject)
    assert_receive %{asset_id: ^id, result: :not_found}
    :telemetry.detach(handler)
  end
end
