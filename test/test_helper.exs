# Rows that need S3 run when a local S3 server answers at TEST_S3_URL, and are reported as excluded otherwise
ExUnit.start(exclude: if(TestApp.Boot.start(), do: [], else: [:s3]))
