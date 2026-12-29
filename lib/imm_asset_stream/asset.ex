defmodule ImmAssetStream.Asset do
  @moduledoc """
  One revision of an asset: who may read it, and the file of each variant.

  ## Examples

      %ImmAssetStream.Asset{id: "report-42", revision: "01jga7", owner: {:account, "6f1c"}, tags: ["reports"]}
  """

  @typedoc "Who owns the asset, such as `{:user, id}` or `{:account, id}`. Nil when nobody does."
  @type owner :: {atom(), term()} | nil

  @type file :: %{
          key: String.t(),
          etag: String.t(),
          size: non_neg_integer(),
          content_type: String.t(),
          encoding: String.t() | nil
        }

  @type t :: %__MODULE__{
          id: String.t(),
          revision: String.t(),
          bucket: String.t() | nil,
          files: %{String.t() => file()},
          owner: owner(),
          tags: [String.t()],
          groups: [String.t()],
          public: boolean(),
          replaced_at: DateTime.t() | nil
        }

  @enforce_keys [:id, :revision]
  defstruct [:id, :revision, :bucket, :owner, :replaced_at, files: %{}, tags: [], groups: [], public: false]
end

defmodule ImmAssetStream.Subject do
  @moduledoc """
  Who asks for an asset. `data` is whatever your `ImmAssetStream.Auth` module needs, such as the user.

  ## Examples

      %ImmAssetStream.Subject{id: user.id, data: user}
  """
  @type t :: %__MODULE__{id: term(), data: term()}

  @enforce_keys [:id]
  defstruct [:id, :data]
end
