defmodule ImmAssetStream.Plug.Grants do
  @moduledoc """
  `POST` with `asset_id`, and optionally `variant` and `revision`: answers with a grant.

  Put it behind your sign-in and after `Plug.Parsers`.

  ## Examples

      forward "/assets/grants", ImmAssetStream.Plug.Grants, assets: MyApp.Assets
  """
  @behaviour Plug

  alias ImmAssetStream.Plug.HTTP

  @impl true
  defdelegate init(opts), to: HTTP, as: :assets!

  @impl true
  def call(%{method: "POST", body_params: %{"asset_id" => id} = params} = conn, assets) when is_binary(id) do
    opts = [variant: text(params["variant"]), revision: text(params["revision"])]

    case assets.grant(id, subject(conn, assets), opts) do
      {:ok, grant} -> HTTP.json(conn, 200, grant)
      {:error, reason} -> refuse(conn, assets, reason)
    end
  end

  def call(%{method: "POST"} = conn, _assets), do: HTTP.json(conn, 400, %{code: "bad_request"})
  def call(conn, _assets), do: HTTP.json(conn, 405, %{code: "method_not_allowed"})

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  defp subject(conn, assets) do
    case assets.config().auth.subject(conn) do
      {:ok, subject} -> subject
      _nobody -> nil
    end
  end

  # Signing in may help someone who has not, and nobody else learns that the asset exists
  defp refuse(conn, assets, :not_found) do
    case subject(conn, assets) do
      nil -> HTTP.json(conn, 401, %{code: "unauthenticated"})
      _subject -> HTTP.json(conn, 404, %{code: "not_found"})
    end
  end

  defp refuse(conn, _assets, :revision_gone), do: HTTP.json(conn, 409, %{code: "revision_gone"})
  defp refuse(conn, _assets, _reason), do: HTTP.json(conn, 503, %{code: "unavailable"})
end
