# Tokens

The library says which file a token opens. Your module adds the expiry, signs, and later checks both, with the token code your app already has.

```elixir
defmodule MyApp.AssetToken do
  @behaviour ImmAssetStream.Token

  @impl true
  def sign(claims, ttl) do
    expires_at = DateTime.add(DateTime.utc_now(), ttl, :second)
    {:ok, MyApp.Tokens.sign(claims, expires_at, key: :assets), expires_at}
  end

  @impl true
  def verify(token), do: MyApp.Tokens.verify(token, key: :assets)
end
```

`verify/1` answers `{:ok, claims}` only for a token that is genuine and has not expired. **The library doesn't check the expiry again.**

Use a key of its own, not your sign-in key. Otherwise an asset token could be used to sign in.

## With Immutable Stack's ApiToken

`immutable -add_auth` writes this module for you, as `AuthWeb.AssetStream.Token`. `ApiToken` does the PASETO work, with a key pair of its own derived from the signing seed:

```elixir
@impl true
def sign(claims, ttl) do
  {_public, secret} = ApiToken.keypair("asset stream")
  expires_at = DateTime.add(DateTime.utc_now(), ttl, :second)
  claims = Map.put(claims, "exp", DateTime.to_iso8601(expires_at))
  {:ok, claims |> Jason.encode!() |> ApiToken.sign(secret), expires_at}
end

@impl true
def verify(token), do: ApiToken.claims(token, public_key())
```

## Claims

What the library gives to `sign/2`:

```json
{
  "sub": "user id", "aid": "report-42", "var": "original", "rev": "01jga7",
  "bucket": "my-bucket", "key": "assets/report-42/01jga7/original/report.pdf",
  "etag": "\"9b2c\"", "size": 1048576
}
```

`verify/1` must return them unchanged. A token opens this one file, and the address and parameters of a request can't change that.

## bind

`bind: :url` adds the signed S3 URL as `url`. A PASETO `v4.public` token or a signed JWT is **not encrypted**, so whoever has the token can read that URL and use it until it expires. Use it only when the edge checks tokens by itself without a bucket of its own.
