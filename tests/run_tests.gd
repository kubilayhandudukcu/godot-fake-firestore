extends SceneTree
## Self-test. Run: godot --headless --script tests/run_tests.gd   (exit code 0 = pass)

const Fake := preload("res://addons/fake_firestore/fake_firestore.gd")
const URL := "https://firestore.googleapis.com/v1/projects/demo-project/databases/(default)/documents"
var fails := 0

func check(cond: bool, msg: String) -> void:
	if not cond:
		fails += 1
		printerr("FAIL: ", msg)

func _init() -> void:
	var fs = Fake.new()
	var h: Callable = fs.handler()

	# create + get
	h.call(HTTPClient.METHOD_POST, URL + "/players?documentId=p1", JSON.stringify({"fields": {"name": {"stringValue": "Ada"}}}))
	check(fs.field("players/p1", "name") == "Ada", "create via POST ?documentId=")
	var dup: Dictionary = h.call(HTTPClient.METHOD_POST, URL + "/players?documentId=p1", "{}")
	check(dup.get("error", {}).get("code") == 409, "duplicate create returns 409")
	var got: Dictionary = h.call(HTTPClient.METHOD_GET, URL + "/players/p1", "")
	check(got["fields"]["name"]["stringValue"] == "Ada", "GET document")
	var missing: Dictionary = h.call(HTTPClient.METHOD_GET, URL + "/players/nope", "")
	check(missing.get("error", {}).get("code") == 404, "missing document returns 404")

	# patch + list
	h.call(HTTPClient.METHOD_PATCH, URL + "/players/p2", JSON.stringify({"fields": {"name": {"stringValue": "Bo"}}}))
	var listed: Dictionary = h.call(HTTPClient.METHOD_GET, URL + "/players", "")
	check(listed["documents"].size() == 2, "collection listing")

	# commit: precondition failure leaves everything untouched
	var bad := {"writes": [
		{"update": {"name": "projects/demo-project/databases/(default)/documents/players/p3", "fields": {}}},
		{"update": {"name": "projects/demo-project/databases/(default)/documents/players/zz", "fields": {}}, "currentDocument": {"exists": true}},
	]}
	var r: Dictionary = h.call(HTTPClient.METHOD_POST, URL + ":commit", JSON.stringify(bad))
	check(r.has("error") and not fs.has("players/p3"), "commit is all-or-nothing")

	# commit with REQUEST_TIME transform
	var good := {"writes": [{"update": {"name": "x/documents/players/p3", "fields": {}}, "updateTransforms": [{"fieldPath": "ts", "setToServerValue": "REQUEST_TIME"}]}]}
	h.call(HTTPClient.METHOD_POST, URL + ":commit", JSON.stringify(good))
	check(fs.field("players/p3", "ts") == str(fs.now), "REQUEST_TIME transform")

	# query
	fs.put("players/p4", {"tags": {"arrayValue": {"values": [{"stringValue": "vip"}]}}})
	var q := {"structuredQuery": {"from": [{"collectionId": "players"}], "where": {"fieldFilter": {"field": {"fieldPath": "tags"}, "op": "ARRAY_CONTAINS", "value": {"stringValue": "vip"}}}}}
	var res: Array = h.call(HTTPClient.METHOD_POST, URL + ":runQuery", JSON.stringify(q))
	check(res.size() == 1, "ARRAY_CONTAINS query")

	# offline + rules rejection
	fs.deny_commit = true
	var denied: Dictionary = h.call(HTTPClient.METHOD_POST, URL + ":commit", JSON.stringify(good))
	check(denied.get("error", {}).get("code") == 403, "deny_commit returns 403")
	fs.offline = true
	check((h.call(HTTPClient.METHOD_GET, URL + "/players/p1", "") as Dictionary).is_empty(), "offline returns empty")

	# delete
	fs.offline = false
	h.call(HTTPClient.METHOD_DELETE, URL + "/players/p1", "")
	check(not fs.has("players/p1"), "DELETE document")

	print("fake_firestore: %d failure(s)" % fails)
	quit(1 if fails > 0 else 0)
