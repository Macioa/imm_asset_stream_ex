defmodule ImmAssetStream.Policy do
  @moduledoc """
  Decides who may read an asset. An asset nobody was given access to is refused.

  ## Examples

      holds? = fn owner, tags, groups -> MyApp.AssetAuth.holds?(subject, owner, tags, groups) end
      ImmAssetStream.Policy.allowed?(subject, asset, holds?)
  """
  alias ImmAssetStream.{Asset, Subject}

  @type holds :: (Asset.owner(), [String.t()], [String.t()] -> boolean())

  @doc "Whether the subject may read the asset. `holds?` answers for tags, groups and membership."
  @spec allowed?(Subject.t() | nil, Asset.t(), holds()) :: boolean()
  def allowed?(_subject, %Asset{public: true}, _holds?), do: true
  def allowed?(nil, _asset, _holds?), do: false

  def allowed?(%Subject{id: id}, %Asset{owner: {:user, owner_id}} = asset, holds?),
    do: to_string(id) == to_string(owner_id) or labelled?(asset, holds?)

  def allowed?(_subject, %Asset{owner: nil} = asset, holds?), do: labelled?(asset, holds?)
  def allowed?(_subject, %Asset{owner: owner, tags: tags, groups: groups}, holds?), do: holds?.(owner, tags, groups)

  defp labelled?(%Asset{tags: [], groups: []}, _holds?), do: false
  defp labelled?(%Asset{tags: tags, groups: groups}, holds?), do: holds?.(nil, tags, groups)
end
