# Auth

The library has no access rules of its own. It asks your module three questions.

```elixir
defmodule MyApp.AssetAuth do
  @behaviour ImmAssetStream.Auth
  alias ImmAssetStream.{Asset, Subject}

  @impl true
  def subject(%{assigns: %{current_user: user}}), do: {:ok, %Subject{id: user.id, data: user}}
  def subject(_conn), do: :error

  @impl true
  def load(id) do
    with %{} = user <- MyApp.Users.get(id), do: {:ok, %Subject{id: id, data: user}}
  end

  @impl true
  def allowed?(_subject, %Asset{public: true}), do: true
  def allowed?(nil, _asset), do: false
  def allowed?(%Subject{data: user}, asset), do: MyApp.Access.may_read?(user, asset.owner, asset.tags)
end
```

| Function | Answers | Called |
|---|---|---|
| `subject/1` | Who is asking | On a grant |
| `load/1` | Who a token was given to | When a token is used, so removed access counts at once |
| `allowed?/2` | Whether they may read this asset | On both. See [Access](access.md) |

Put `Plug.Grants` behind the plug that sets `current_user`, and after `Plug.Parsers`. `Plug.Verify` needs `Plug.Parsers` too. `Plug.Stream` and `Plug.Verify` don't need the sign-in: they check the token or the edge secret.

## With roles

```elixir
def allowed?(%Subject{data: %{role: :admin}}, _asset), do: true
def allowed?(%Subject{data: %{role: role}}, %Asset{tags: tags}), do: to_string(role) in tags
def allowed?(nil, _asset), do: false
```

## With Immutable Stack's auth

It hands every question to the code that `-add_auth` generates. This example has not been run in a generated app.

```elixir
defmodule MyAppWeb.AssetAuth do
  @behaviour ImmAssetStream.Auth
  alias ImmAssetStream.{Asset, Subject}
  alias MyAppWeb.Accounts
  alias MyAppWeb.Accounts.{Reach, User}

  @impl true
  def subject(%{assigns: %{current_user: %User{} = user}}), do: {:ok, %Subject{id: user.id, data: user}}
  def subject(_conn), do: :error

  @impl true
  def load(id) do
    with %User{} = user <- MyApp.AuthRepo.get(User, id), do: {:ok, %Subject{id: id, data: user}}
  end

  @impl true
  def allowed?(_subject, %Asset{public: true}), do: true
  def allowed?(nil, _asset), do: false
  def allowed?(%Subject{id: id}, %Asset{owner: {:user, id}}), do: true

  def allowed?(%Subject{data: user}, %Asset{owner: {:account, id}, tags: [], groups: []}),
    do: Accounts.account_member?(id, user)

  def allowed?(%Subject{data: user}, %Asset{owner: {:account, id}, tags: tags, groups: groups}),
    do: user |> Reach.of(tags, groups) |> Map.has_key?(id)

  def allowed?(_subject, %Asset{tags: [], groups: []}), do: false
  def allowed?(%Subject{data: user}, asset), do: Accounts.user_has_access?(user, asset.tags, asset.groups)
end
```
