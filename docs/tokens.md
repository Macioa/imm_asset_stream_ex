# Tokens

You sign and check tokens with the PASETO library you already use. The library fills in the claims, and checks the type and expiry.

```elixir
defmodule MyApp.AssetToken do
  @behaviour ImmAssetStream.Token

  @impl true
  def sign(claims), do: {:ok, claims |> Jason.encode!() |> MyApp.Paseto.sign(secret_key())}

  @impl true
  def verify(token) do
    with {:ok, json} <- MyApp.Paseto.open(token, public_key()), do: Jason.decode(json)
  end
end
```

Use a key of its own, not your sign-in key. Otherwise a sign-in check that ignores the token's type would accept an asset token.

The edge function reads PASETO `v4.public` when it checks tokens by itself, without a footer.

## Claims

```json
{
  "typ": "asset", "jti": "...", "sub": "user id", "iat": "...", "exp": "...",
  "aid": "report-42", "var": "original", "rev": "01jga7",
  "bucket": "my-bucket", "key": "assets/report-42/01jga7/original/report.pdf",
  "etag": "\"9b2c\"", "size": 1048576
}
```

A token opens this one file. The address and parameters of a request can't change that.

## bind

`bind: :url` adds the signed S3 URL as `url`. A `v4.public` token is signed but **not encrypted**, so whoever has the token can read that URL and use it until it expires. Use it only when the edge checks tokens by itself without a bucket of its own.
