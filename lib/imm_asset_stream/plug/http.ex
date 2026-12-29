defmodule ImmAssetStream.Plug.HTTP do
  @moduledoc """
  Small helpers the three plugs share.

  ## Examples

      ImmAssetStream.Plug.HTTP.json(conn, 404, %{code: "not_found"})
  """
  import Plug.Conn

  @doc "Answers with JSON that nobody may cache."
  @spec json(Plug.Conn.t(), Plug.Conn.status(), map()) :: Plug.Conn.t()
  def json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end

  @doc "The token of a bearer header, or nil."
  @spec bearer(Plug.Conn.t()) :: String.t() | nil
  def bearer(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] -> token
      _none -> nil
    end
  end

  @doc "The app's asset module, from the plug's options."
  @spec assets!(keyword()) :: module()
  def assets!(opts), do: Keyword.fetch!(opts, :assets)
end
