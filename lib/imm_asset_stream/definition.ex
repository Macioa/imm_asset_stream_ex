defmodule ImmAssetStream.Definition do
  @moduledoc """
  Gives a Waffle definition a new folder for every revision, so a stored file is never overwritten and
  a resumed download can't mix two files. Put it after `use Waffle.Definition`.

  ## Examples

      defmodule MyApp.AssetFile do
        use Waffle.Definition
        use ImmAssetStream.Definition, prefix: "assets"

        @versions [:original, :thumb]
      end
  """

  @doc false
  defmacro __using__(opts) do
    quote do
      @asset_prefix Keyword.get(unquote(opts), :prefix, "assets")

      def storage_dir(variant, {_file, %{asset_id: id, revision: revision}}),
        do: Path.join([@asset_prefix, id, revision, to_string(variant)])

      defoverridable storage_dir: 2
    end
  end
end
