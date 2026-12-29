defmodule ImmAssetStream.Plug.Verify do
  @moduledoc """
  Tells the edge function whether a token is good now, and where the file is. Only a caller with
  `edge_secret` gets an answer, because it holds a signed URL. Put it after `Plug.Parsers`.

  ## Examples

      forward "/assets/verify", ImmAssetStream.Plug.Verify, assets: MyApp.Assets
  """
  @behaviour Plug

  alias ImmAssetStream.Grants
  alias ImmAssetStream.Plug.HTTP

  @impl true
  defdelegate init(opts), to: HTTP, as: :assets!

  @impl true
  def call(%{method: "POST"} = conn, assets) do
    config = assets.config()

    case secret?(HTTP.bearer(conn), config[:edge_secret]) do
      true -> conn |> token() |> assets.verify() |> answer(conn, config)
      false -> HTTP.json(conn, 401, %{code: "unauthenticated"})
    end
  end

  def call(conn, _assets), do: HTTP.json(conn, 405, %{code: "method_not_allowed"})

  defp secret?(given, secret) when is_binary(given) and is_binary(secret) and secret != "",
    do: Plug.Crypto.secure_compare(given, secret)

  defp secret?(_given, _secret), do: false

  defp token(%{body_params: %{"token" => token}}) when is_binary(token), do: token
  defp token(_conn), do: ""

  defp answer({:ok, %{file: file} = verified}, conn, config) do
    case Grants.origin_url(config, verified) do
      {:ok, url} ->
        file
        |> Map.take([:etag, :size, :content_type])
        |> Map.merge(%{active: true, origin_url: url})
        |> then(&HTTP.json(conn, 200, &1))

      {:error, _reason} ->
        HTTP.json(conn, 503, %{code: "unavailable"})
    end
  end

  defp answer(:error, conn, _config), do: HTTP.json(conn, 200, %{active: false})
end
