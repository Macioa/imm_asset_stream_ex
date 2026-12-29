# Serves the test app over HTTP, and over HTTPS with HTTP/2. Started by test/edge/stack.mjs.
true = TestApp.Boot.start()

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
