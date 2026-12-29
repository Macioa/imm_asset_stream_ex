# Development

```bash
mix deps.get
mix test
mix format --check-formatted
mix credo --strict
```

Nothing here uses Docker.

## With S3

`mix test` skips the S3 tests when no S3 server answers on port 5566. Start one with:

```bash
pip install "moto[server]==5.1.22"
moto_server -H 127.0.0.1 -p 5566
```

moto 5.2.7 fails on multipart uploads, so use 5.1.22.

## Edge function and HTTP/2

This starts its own S3 server, so stop yours first. It also needs Node, Python's `moto_server` and `openssl`.

```bash
cd test/edge && npm install && cd ../..
MOTO_SERVER=moto_server node --test test/edge/edge.test.mjs
```

`STREAM_MB=200` makes the memory test use larger files. `STACK_LOG=1` shows what the servers print.
