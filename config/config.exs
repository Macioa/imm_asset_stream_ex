import Config

# Only for developing this library. An app sets its own.
if config_env() == :test do
  s3 = URI.parse(System.get_env("TEST_S3_URL", "http://127.0.0.1:5566"))

  config :ex_aws,
    access_key_id: "test",
    secret_access_key: "test",
    region: "us-east-1",
    http_client: ExAws.Request.Req,
    json_codec: Jason,
    retries: [max_attempts: 2]

  config :ex_aws, :s3, scheme: "#{s3.scheme}://", host: s3.host, port: s3.port, region: "us-east-1"

  shared = [token: TestApp.AssetToken, catalog: TestApp.AssetCatalog, edge_secret: "edge secret"]

  config :imm_asset_stream_ex, TestApp.Repo, database: "test/tmp/test.db", log: false, pool_size: 1

  config :imm_asset_stream_ex,
         TestApp.LocalAssets,
         shared ++ [auth: TestApp.AssetAuth, definition: TestApp.LocalFile, server_url: "/local/stream"]

  config :imm_asset_stream_ex,
         TestApp.S3Assets,
         shared ++ [auth: TestApp.AssetAuth, definition: TestApp.S3File, server_url: "/s3/stream"]

  config :imm_asset_stream_ex, TestApp.RoleAssets, shared ++ [auth: TestApp.RoleAuth, definition: TestApp.LocalFile]

  config :logger, level: :warning
end
