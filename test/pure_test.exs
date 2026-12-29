defmodule ImmAssetStream.PureTest do
  @moduledoc "I3: these need no process, file or network."
  use ExUnit.Case, async: true

  alias ImmAssetStream.{Asset, Claims, Policy, Range, Subject}

  @etag ~s("abc")

  defp asset(fields), do: struct!(%Asset{id: "a", revision: "r1"}, fields)

  # Holds "reports" and belongs only in account 1, and "reports" everywhere when told so
  defp allowed?(asset, opts \\ []) do
    held = Keyword.get(opts, :held, [])
    member = Keyword.get(opts, :member, [])

    Policy.allowed?(Keyword.get(opts, :subject, %Subject{id: 7}), asset, fn
      owner, [], [] -> owner in member
      owner, tags, groups -> Enum.any?(tags ++ groups, &({owner, &1} in held))
    end)
  end

  describe "who may read (A1, A2, A4)" do
    test "public" do
      assert allowed?(asset(public: true), subject: nil)
      refute allowed?(asset(public: false), subject: nil)
    end

    test "owned by a user: the user, or anyone holding a tag everywhere" do
      assert allowed?(asset(owner: {:user, "7"}))
      refute allowed?(asset(owner: {:user, "8"}))
      assert allowed?(asset(owner: {:user, "8"}, tags: ["reports"]), held: [{nil, "reports"}])
      refute allowed?(asset(owner: {:user, "8"}, tags: ["reports"]))
    end

    test "owned by an account without labels: its members" do
      assert allowed?(asset(owner: {:account, 1}), member: [{:account, 1}])
      refute allowed?(asset(owner: {:account, 2}), member: [{:account, 1}])
    end

    test "owned by an account with labels: any one of them, held in that account" do
      labelled = asset(owner: {:account, 1}, tags: ["reports"], groups: ["finance"])
      assert allowed?(labelled, held: [{{:account, 1}, "reports"}])
      assert allowed?(labelled, held: [{{:account, 1}, "finance"}])
      refute allowed?(labelled, member: [{:account, 1}])
      refute allowed?(labelled, held: [{{:account, 2}, "reports"}])
      refute allowed?(labelled, held: [{nil, "reports"}])
    end

    test "owned by nobody: holders of a label, and without labels nobody" do
      assert allowed?(asset(groups: ["finance"]), held: [{nil, "finance"}])
      refute allowed?(asset(groups: ["finance"]))
      refute allowed?(asset([]), held: [{nil, "finance"}], member: [nil])
    end
  end

  describe "ranges (S2, S3, S4)" do
    test "one range" do
      assert Range.resolve(%{range: "bytes=4-"}, @etag, 10) == {206, 4, 6}
      assert Range.resolve(%{range: "bytes=2-5"}, @etag, 10) == {206, 2, 4}
      assert Range.resolve(%{range: "bytes=2-99"}, @etag, 10) == {206, 2, 8}
      assert Range.resolve(%{range: "bytes=-3"}, @etag, 10) == {206, 7, 3}
      assert Range.resolve(%{range: "bytes=-99"}, @etag, 10) == {206, 0, 10}
    end

    test "ranges outside the file" do
      for range <- ["bytes=10-", "bytes=10-12", "bytes=-0"],
          do: assert(Range.resolve(%{range: range}, @etag, 10) == 416)

      assert Range.resolve(%{range: "bytes=0-"}, @etag, 0) == 416
    end

    test "anything that is not one range gets the whole file" do
      for range <- [nil, "bytes=0-1,3-4", "bytes=5-2", "bytes=-", "items=1-2", "bytes=x"],
          do: assert(Range.resolve(%{range: range}, @etag, 10) == {200, 0, 10})
    end

    test "conditions" do
      assert Range.resolve(%{range: "bytes=4-", if_match: @etag}, @etag, 10) == {206, 4, 6}
      assert Range.resolve(%{range: "bytes=4-", if_match: ~s("x", "abc")}, @etag, 10) == {206, 4, 6}
      assert Range.resolve(%{range: "bytes=4-", if_match: ~s("x")}, @etag, 10) == 412
      assert Range.resolve(%{range: "bytes=4-", if_range: ~s("x")}, @etag, 10) == {200, 0, 10}
      assert Range.resolve(%{range: "bytes=4-", if_range: @etag}, @etag, 10) == {206, 4, 6}
    end
  end

  describe "claims (G3, G4)" do
    @now ~U[2026-12-29 12:00:00Z]
    @file_info %{key: "assets/a/r1/original/a.pdf", etag: @etag, size: 10}

    defp claims(opts \\ []) do
      [bucket: "b", files: %{"original" => @file_info}]
      |> asset()
      |> Claims.new("original", %Subject{id: 7}, Keyword.merge([now: @now, ttl: 300], opts))
    end

    test "name the file" do
      assert %{"typ" => "asset", "sub" => "7", "aid" => "a", "rev" => "r1", "var" => "original"} = claims()
      assert %{"bucket" => "b", "key" => "assets/a/r1/original/a.pdf", "etag" => @etag, "size" => 10} = claims()
      assert claims()["jti"] != claims()["jti"]
    end

    test "carry the URL only when asked" do
      refute Map.has_key?(claims(), "url")
      refute Map.has_key?(claims(url: nil), "url")
      assert claims(url: "https://x")["url"] == "https://x"
    end

    test "expire, and must be an asset's" do
      assert {:ok, _claims} = Claims.check(claims(), DateTime.add(@now, 299))
      assert Claims.check(claims(), DateTime.add(@now, 300)) == :error
      assert Claims.check(%{claims() | "typ" => "access"}, @now) == :error
      assert claims() |> Map.delete("typ") |> Claims.check(@now) == :error
      assert claims() |> Map.delete("exp") |> Claims.check(@now) == :error
    end
  end
end
