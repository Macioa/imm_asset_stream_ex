# Serves the test app over HTTP, and over HTTPS with HTTP/2. Started by test/edge/stack.mjs.
true = TestApp.Boot.start()

with ttl when is_binary(ttl) <- System.get_env("ASSET_TTL"), assets <- [TestApp.LocalAssets, TestApp.S3Assets] do
  for module <- assets do
    opts = Application.fetch_env!(:imm_asset_stream_ex, module)
    Application.put_env(:imm_asset_stream_ex, module, Keyword.put(opts, :ttl, String.to_integer(ttl)))
  end
end

port = &(&1 |> System.fetch_env!() |> String.to_integer())
tls = System.fetch_env!("TLS_DIR")
options = [plug: TestApp.Router, ip: {127, 0, 0, 1}, startup_log: false]

{:ok, _tls} =
  Bandit.start_link(
    [
      scheme: :https,
      port: port.("TLS_PORT"),
      certfile: Path.join(tls, "cert.pem"),
      keyfile: Path.join(tls, "key.pem")
    ] ++ options
  )

# Last, because the tests wait for this port
{:ok, _http} = Bandit.start_link([port: port.("APP_PORT")] ++ options)

# The servers stop with this script, and it ends when the program that started it does
IO.read(:stdio, :eof)
