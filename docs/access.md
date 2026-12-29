# Access

| Asset | Who may read it |
|---|---|
| `public: true` | Everyone, also without signing in. It still takes a grant |
| `owner: {:user, id}` | That user, and anyone holding one of its tags or groups app-wide |
| `owner: {:account, id}` | Whoever `holds?/4` says belongs to the account |
| `owner: {:account, id}` with tags or groups | Whoever holds any one of them in that account |
| Tags or groups without an owner | Whoever holds any one of them app-wide |
| None of these | Nobody |

`holds?/4` gets the owner, or `nil` for app-wide.

The current version decides who may read the older ones. To change who may read an asset, store it again with the new access.

A missing asset and a forbidden one get the same 404, so nobody learns which ids exist.
