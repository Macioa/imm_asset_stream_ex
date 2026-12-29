# Auth

Any sign-in works behind three functions.

```elixir
defmodule MyApp.AssetAuth do
  @behaviour ImmAssetStream.Auth
  alias ImmAssetStream.Subject

  @impl true
  def subject(%{assigns: %{current_user: user}}), do: {:ok, %Subject{id: user.id, data: user}}
  def subject(_conn), do: :error

  @impl true
  def load(id) do
    with %{} = user <- MyApp.Users.get(id), do: {:ok, %Subject{id: id, data: user}}
  end

  @impl true
  def holds?(%Subject{data: user}, owner, tags, groups),
    do: MyApp.Access.any?(user, owner, tags, groups)
end
```

| Function | Answers | Called |
|---|---|---|
| `subject/1` | Who is asking | On a grant |
| `load/1` | Who a token was given to | When a token is used, so removed access counts at once |
| `holds?/4` | Whether they hold any of these tags or groups | On both. See [Access](access.md) |

Put `Plug.Grants` behind the plug that sets `current_user`, and after `Plug.Parsers`. `Plug.Verify` needs `Plug.Parsers` too. `Plug.Stream` and `Plug.Verify` don't need the sign-in: they check the token or the edge secret.

## With roles only

```elixir
def holds?(%Subject{data: %{role: :admin}}, _owner, _tags, _groups), do: true
def holds?(%Subject{data: %{role: role}}, nil, tags, _groups), do: to_string(role) in tags
def holds?(_subject, _owner, _tags, _groups), do: false
```

## With accounts, tags and groups

This one fits the auth that Immutable Stack generates. `load/1` depends on how your app reads a user.

```elixir
def holds?(%Subject{data: user}, {:account, id}, [], []), do: Accounts.account_member?(id, user)

def holds?(%Subject{data: user}, {:account, id}, tags, groups),
  do: user |> Reach.of(tags, groups) |> Map.has_key?(id)

def holds?(%Subject{data: user}, nil, tags, groups), do: Accounts.user_has_access?(user, tags, groups)
```
