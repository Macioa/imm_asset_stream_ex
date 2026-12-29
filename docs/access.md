# Access

`store` keeps who an asset is for, and gives it to your `allowed?/2` unchanged:

| Field | Example |
|---|---|
| `owner` | `{:user, id}`, `{:account, id}` or any other pair. `nil` without one |
| `tags`, `groups` | Lists of names or ids |
| `public` | `true` or `false` |

What they mean is up to your [auth module](auth.md), also for `public`. The library doesn't check them.

- Only `true` gives access. Any other answer refuses.
- End with a clause that answers `false`, so an asset stored without an owner or tags stays private.
- The current version decides who may read the older ones. To change who may read an asset, store it again.
- A missing asset and a forbidden one get the same answer, so nobody learns which ids exist.
