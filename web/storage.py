"""Validate Storage requests before building the host script."""
import json
import re

POLL = """cat "$HOME/.cache/hostdeck/storage/job.json" 2>/dev/null || echo '{}'
"""
INSTALL = """umask 077; d="$HOME/.cache/hostdeck/storage"; mkdir -p "$d"; chmod 700 "$d"
cat > "$d/storage.py.$$" <<'HOSTDECK_EOF'
{source}
HOSTDECK_EOF
mv -f "$d/storage.py.$$" "$d/storage.py"
export HOSTDECK_STORAGE={request}
exec python3 -I "$d/storage.py"
"""
READS = {"info", "job", "result", "trash", "history", "poll"}
FIELDS = {**{op: set() for op in READS}, "history": {"limit"}, "scan": {"settings"},
          "clean": {"ids", "caution_ok"}, "restore": {"ids"}, "purge": {"ids"}, "cancel": set()}


def valid_settings(settings):
    if not isinstance(settings, dict):
        return False
    for key, value in settings.items():
        if key in ("roots", "exclude"):
            if not isinstance(value, list) or not all(isinstance(p, str) and p and "\0" not in p for p in value):
                return False
        elif key in ("large_mb", "stale_days", "model_mb", "bundle_mb"):
            if type(value) is not int or value < 0:
                return False
        elif key == "docker":
            if not isinstance(value, bool):
                return False
        elif key == "ollama_url":
            if not isinstance(value, str):
                return False
        else:
            return False
    return True


def request(body, host):
    op = body.get("op")
    if not isinstance(op, str) or op not in FIELDS or body.keys() - {"id", "op"} - FIELDS[op]:
        raise ValueError("Unknown storage request.")
    req = {"op": op}
    if op == "scan":
        settings = body.get("settings", host.get("storage", {}))
        if not valid_settings(settings):
            raise ValueError("Invalid storage settings.")
        req["settings"] = settings
    if op in ("clean", "restore") or (op == "purge" and "ids" in body):
        ids = body.get("ids")
        pattern = r"[a-z]+:[a-z0-9]+" if op == "clean" else r"[0-9]+-[a-f0-9]{8}"
        if not isinstance(ids, list) or not ids or not all(isinstance(i, str) and re.fullmatch(pattern, i) for i in ids):
            raise ValueError("Choose valid storage items.")
        # Empty existing trash before moving anything new into it.
        req["ids"] = sorted(dict.fromkeys(ids), key=lambda i: i != "t:all")
    if op == "clean":
        if not isinstance(body.get("caution_ok"), bool):
            raise ValueError("Expected a caution confirmation.")
        req["caution_ok"] = body["caution_ok"]
    if op == "history":
        limit = body.get("limit", 50)
        if type(limit) is not int or limit < 1:
            raise ValueError("Invalid history limit.")
        req["limit"] = limit
    return req


def answer(ok, out, err, target):
    try:
        data = json.loads(out)
        if isinstance(data, dict):
            if data.get("error") and not data.get("state"):
                return {"ok": False, "error": data["error"]}
            if ok:
                return {"ok": True, "data": data}
    except ValueError:
        pass
    return {"ok": False, "error": err or f"No answer from {target}."}
