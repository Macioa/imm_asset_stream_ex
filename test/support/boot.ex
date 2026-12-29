defmodule TestApp.Boot do
  @moduledoc "Starts the test app: a fresh database, the people, and the bucket when S3 is there."

  def start do
    File.rm_rf!("test/tmp")
    File.mkdir_p!("test/tmp")
    {:ok, _apps} = Application.ensure_all_started([:ecto_sqlite3, :req, :ex_aws, :bandit])
    {:ok, _repo} = TestApp.Repo.start_link()
    Ecto.Migrator.up(TestApp.Repo, 1, TestApp.Migration, log: false)
    {:ok, _people} = TestApp.People.start_link([])
    s3?()
  end

  @doc "Whether a local S3 server answers. Creates the bucket with the CORS rules from the docs."
  def s3? do
    %{host: host, port: port} = ExAws.Config.new(:s3)

    case :gen_tcp.connect(to_charlist(host), port, [], 500) do
      {:ok, socket} ->
        :gen_tcp.close(socket)
        ExAws.request("test-assets" |> ExAws.S3.put_bucket("us-east-1"))

        "test-assets"
        |> ExAws.S3.put_bucket_cors([
          %{
            allowed_origins: ["*"],
            allowed_methods: ["GET", "HEAD"],
            allowed_headers: ["Range", "If-Match", "If-Range"],
            exposed_headers: ["ETag", "Content-Range", "Content-Length", "Accept-Ranges"]
          }
        ])
        |> ExAws.request!()

        true

      {:error, _reason} ->
        false
    end
  end
end
