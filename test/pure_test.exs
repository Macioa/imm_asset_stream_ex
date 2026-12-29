defmodule ImmAssetStream.PureTest do
  @moduledoc "I3: these need no process, file or network."
  use ExUnit.Case, async: true

  alias ImmAssetStream.{Asset, Claims, Range, Subject}

  @etag ~s("abc")

  defp asset(fields), do: struct!(%Asset{id: "a", revision: "r1"}, fields)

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
    @file_info %{key: "assets/a/r1/original/a.pdf", etag: @etag, size: 10}

    defp claims(opts \\ []) do
      [bucket: "b", files: %{"original" => @file_info}]
      |> asset()
      |> Claims.new("original", %Subject{id: 7}, opts)
    end

    test "name the file" do
      assert %{"sub" => "7", "aid" => "a", "rev" => "r1", "var" => "original"} = claims()
      assert %{"bucket" => "b", "key" => "assets/a/r1/original/a.pdf", "etag" => @etag, "size" => 10} = claims()
    end

    test "carry the URL only when asked" do
      refute Map.has_key?(claims(), "url")
      refute Map.has_key?(claims(url: nil), "url")
      assert claims(url: "https://x")["url"] == "https://x"
    end

    test "stop matching when the file, variant or bucket is another" do
      stored = asset(bucket: "b", files: %{"original" => @file_info})
      assert Claims.match?(claims(), stored)

      for {name, value} <- [{"key", "other"}, {"etag", "other"}, {"bucket", "other"}, {"var", "thumb"}],
          do: refute(Claims.match?(Map.put(claims(), name, value), stored))
    end
  end
end
