# godot-fake-firestore

An in-memory fake of the **Firestore REST API** for testing Godot 4 games that talk to Firebase over HTTP.
No emulator, no network, no Node.js — your GDScript tests run headless in milliseconds.

Extracted from the test suite of a shipped mobile game (iOS + Android), where it backs the tests for
cloud saves, gifting, clubs and leaderboards.

## Install
Copy `addons/fake_firestore/` into your project.

## Use
Route your networking layer through a `Callable` so tests can swap it:

```gdscript
# in your Online/Backend autoload
var fake_http: Callable = Callable()

func _request(method: int, url: String, body: String) -> Variant:
    if fake_http.is_valid():
        return fake_http.call(method, url, body)
    # ... real HTTPRequest path ...
```

```gdscript
# in a test
var fs := FakeFirestore.new()
Online.fake_http = fs.handler()
fs.put("players/p1", {"coins": {"integerValue": "100"}})

Online.save_player()            # your code under test
assert(fs.field("players/p1", "coins") == "150")
assert(fs.calls.size() == 1)    # inspect what was sent

fs.offline = true               # simulate no connection
fs.deny_commit = true           # simulate a security-rules rejection
```

## Supported
| Feature | |
|---|---|
| Document GET / PATCH / DELETE | ✓ |
| Collection listing (GET) | ✓ |
| `POST ?documentId=` create (409 on conflict) | ✓ |
| `:commit` — update, delete, `currentDocument.exists`, `REQUEST_TIME` transforms, all-or-nothing | ✓ |
| `:runQuery` — single `fieldFilter` with `EQUAL` / `ARRAY_CONTAINS` | ✓ |
| Security rules, composite filters, ordering, pagination | ✗ (use the Firebase emulator) |

## Test
```sh
godot --headless --script tests/run_tests.gd   # exit code 0 = pass
```

## License
MIT
