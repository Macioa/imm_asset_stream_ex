defmodule ImmAssetStream.Range do
  @moduledoc """
  Works out which part of a file a request asks for. Several ranges at once get the whole file, which
  HTTP allows.

  ## Examples

      ImmAssetStream.Range.resolve(%{range: "bytes=5-"}, "\\"etag\\"", 10)
      # => {206, 5, 5}
  """

  @type headers :: %{
          optional(:range) => String.t(),
          optional(:if_match) => String.t(),
          optional(:if_range) => String.t()
        }

  @doc "The status, offset and length to send, or 412 for another file and 416 for a range outside it."
  @spec resolve(headers(), String.t(), non_neg_integer()) ::
          {200 | 206, non_neg_integer(), non_neg_integer()} | 412 | 416
  def resolve(headers, etag, size) do
    case {matches?(headers[:if_match], etag), same?(headers[:if_range], etag)} do
      {false, _same} -> 412
      {true, false} -> {200, 0, size}
      {true, true} -> headers[:range] |> parse(size) |> answer(size)
    end
  end

  defp matches?(nil, _etag), do: true
  defp matches?("*", _etag), do: true
  defp matches?(header, etag), do: header |> String.split(",") |> Enum.any?(&(String.trim(&1) == etag))

  defp same?(nil, _etag), do: true
  defp same?(header, etag), do: header == etag

  defp parse("bytes=" <> spec, size) do
    case Regex.run(~r/\A(\d*)-(\d*)\z/, spec) do
      [_all, "", ""] -> :full
      [_all, "", last] -> {max(size - String.to_integer(last), 0), size - 1}
      [_all, first, ""] -> {String.to_integer(first), size - 1}
      [_all, first, last] -> ordered(String.to_integer(first), String.to_integer(last), size)
      nil -> :full
    end
  end

  defp parse(_none, _size), do: :full

  defp ordered(first, last, size) when first <= last, do: {first, min(last, size - 1)}
  defp ordered(_first, _last, _size), do: :full

  defp answer(:full, size), do: {200, 0, size}
  defp answer({first, last}, size) when first < size and first <= last, do: {206, first, last - first + 1}
  defp answer(_outside, _size), do: 416
end
