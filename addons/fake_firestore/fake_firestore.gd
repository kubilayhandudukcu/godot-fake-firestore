class_name FakeFirestore
extends RefCounted
## In-memory fake of the Firestore REST API for GDScript tests.
##
## Your networking layer routes requests through a Callable instead of HTTPRequest:
##     var http: Callable = FakeFirestore.new().handler()
##     var res = http.call(HTTPClient.METHOD_GET, url, body)
## so tests never touch a live Firebase project.
##
## Supported: document GET / PATCH / DELETE, collection listing (GET),
## POST ?documentId= (create, 409 on conflict), :commit (update with `currentDocument.exists`
## precondition, updateTransforms REQUEST_TIME, delete; all-or-nothing),
## :runQuery (single fieldFilter with EQUAL or ARRAY_CONTAINS).
## Not supported: security rules (use the Firebase emulator for rule tests), composite queries,
## ordering, pagination.

var docs := {} ## "collection/doc[/sub/doc]" -> fields (Firestore JSON value format)
var calls: Array = [] ## [method, path] of every request, for asserting what was sent
var offline := false ## true: every request returns an empty response (no connection)
var deny_commit := false ## true: :commit returns 403 (simulates a rules rejection)
var now := 1_800_000_000 ## value written by REQUEST_TIME transforms
var project_id := "demo-project"

func handler() -> Callable:
	return handle

static func _path_of(url: String) -> String:
	var i := url.find("/documents")
	var p := url.substr(i + "/documents".length()) if i >= 0 else url
	var q := p.find("?")
	if q >= 0:
		p = p.substr(0, q)
	return p.trim_prefix("/")

static func _query_of(url: String) -> Dictionary:
	var out := {}
	var q := url.find("?")
	if q < 0:
		return out
	for kv in url.substr(q + 1).split("&"):
		var parts := kv.split("=", true, 1)
		if parts.size() == 2:
			out[parts[0]] = parts[1]
	return out

func _doc_json(path: String) -> Dictionary:
	return {"name": "projects/%s/databases/(default)/documents/%s" % [project_id, path], "fields": (docs[path] as Dictionary).duplicate(true)}

func _err(code: int, status: String) -> Dictionary:
	return {"error": {"code": code, "status": status, "message": status}}

## Seed a document directly (fields in Firestore JSON format).
func put(path: String, fields: Dictionary) -> void:
	docs[path] = fields.duplicate(true)

func has(path: String) -> bool:
	return docs.has(path)

## Read a field as a plain value (string/int/bool/double, or array of strings).
func field(path: String, key: String) -> Variant:
	if not docs.has(path):
		return null
	var f: Dictionary = (docs[path] as Dictionary).get(key, {})
	for k in ["stringValue", "integerValue", "booleanValue", "doubleValue"]:
		if f.has(k):
			return f[k]
	if f.has("arrayValue"):
		var out := []
		for v in (f["arrayValue"] as Dictionary).get("values", []):
			out.append((v as Dictionary).get("stringValue", ""))
		return out
	return null

## Entry point: (method, url, body) -> Dictionary / Array / null, shaped like the REST response.
func handle(method: int, url: String, body: String) -> Variant:
	var path := _path_of(url)
	calls.append([method, path])
	if offline:
		return {} if not path.ends_with(":runQuery") else null
	if path.ends_with(":commit") or url.contains(":commit"):
		return _commit(body)
	if url.contains(":runQuery"):
		return _run_query(path.trim_suffix(":runQuery").trim_suffix("/"), body)
	var segs := path.split("/", false)
	var is_collection := segs.size() % 2 == 1
	if method == HTTPClient.METHOD_GET:
		if is_collection:
			var out := []
			for k in docs.keys():
				var ks := str(k)
				if ks.begins_with(path + "/") and ks.substr(path.length() + 1).split("/", false).size() == 1:
					out.append(_doc_json(ks))
			return {"documents": out} if not out.is_empty() else {}
		if not docs.has(path):
			return _err(404, "NOT_FOUND")
		return _doc_json(path)
	if method == HTTPClient.METHOD_DELETE:
		docs.erase(path)
		return {}
	var parsed: Variant = JSON.parse_string(body) if body != "" else {}
	var fields: Dictionary = (parsed as Dictionary).get("fields", {}) if parsed is Dictionary else {}
	if method == HTTPClient.METHOD_PATCH:
		docs[path] = fields.duplicate(true)
		return _doc_json(path)
	# POST to a collection with ?documentId= : create
	var q := _query_of(url)
	var did := str(q.get("documentId", "auto%d" % docs.size()))
	var dp := path + "/" + did
	if docs.has(dp):
		return _err(409, "ALREADY_EXISTS")
	docs[dp] = fields.duplicate(true)
	return _doc_json(dp)

func _commit(body: String) -> Dictionary:
	if deny_commit:
		return _err(403, "PERMISSION_DENIED")
	var parsed: Variant = JSON.parse_string(body)
	if not parsed is Dictionary:
		return _err(400, "INVALID_ARGUMENT")
	var writes: Array = (parsed as Dictionary).get("writes", [])
	# check every precondition first (all-or-nothing)
	for w in writes:
		var wd: Dictionary = w
		if wd.has("update"):
			var p := str((wd["update"] as Dictionary)["name"]).get_slice("/documents/", 1)
			var cd: Dictionary = wd.get("currentDocument", {})
			if cd.has("exists") and bool(cd["exists"]) != docs.has(p):
				return _err(400 if bool(cd["exists"]) else 409, "FAILED_PRECONDITION" if bool(cd["exists"]) else "ALREADY_EXISTS")
	for w in writes:
		var wd: Dictionary = w
		if wd.has("update"):
			var up: Dictionary = wd["update"]
			var p := str(up["name"]).get_slice("/documents/", 1)
			var f: Dictionary = (up.get("fields", {}) as Dictionary).duplicate(true)
			for tx in wd.get("updateTransforms", []):
				f[str((tx as Dictionary)["fieldPath"])] = {"integerValue": str(now)}
			docs[p] = f
		elif wd.has("delete"):
			docs.erase(str(wd["delete"]).get_slice("/documents/", 1))
	return {"writeResults": [], "commitTime": str(now)}

func _run_query(parent: String, body: String) -> Variant:
	var parsed: Variant = JSON.parse_string(body)
	if not parsed is Dictionary:
		return null
	var sq: Dictionary = (parsed as Dictionary).get("structuredQuery", {})
	var coll := str(((sq.get("from", [{}]) as Array)[0] as Dictionary).get("collectionId", ""))
	var base := (parent + "/" + coll) if parent != "" else coll
	var ff: Dictionary = (sq.get("where", {}) as Dictionary).get("fieldFilter", {})
	var fpath := str((ff.get("field", {}) as Dictionary).get("fieldPath", ""))
	var op := str(ff.get("op", ""))
	var val: Dictionary = ff.get("value", {})
	var out := []
	for k in docs.keys():
		var ks := str(k)
		if not ks.begins_with(base + "/") or ks.substr(base.length() + 1).split("/", false).size() != 1:
			continue
		var f: Dictionary = docs[ks]
		var ok := true
		if op == "ARRAY_CONTAINS":
			ok = false
			for v in ((f.get(fpath, {}) as Dictionary).get("arrayValue", {}) as Dictionary).get("values", []):
				if v == val:
					ok = true
		elif op == "EQUAL":
			ok = f.get(fpath, {}) == val
		if ok:
			out.append({"document": _doc_json(ks)})
	return out
