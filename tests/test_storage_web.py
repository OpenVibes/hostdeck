"""Only demo targets. Keep the server and its disposable hosts file local to the test."""
import http.client
import json
import os
from pathlib import Path
import shlex
import tempfile
import threading
import unittest
from unittest.mock import patch

from web import hostdeck as hd

SETTINGS = {"roots": ["~", "~/Sam's builds"], "exclude": ["~/Downloads"], "large_mb": 780, "stale_days": 45}


class StorageWebTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory(dir=Path(__file__).parent)
        cls.addClassCleanup(tmp.cleanup)
        env = patch.dict(os.environ, HOSTDECK_CONFIG=str(Path(tmp.name) / "hosts.json"))
        env.start()
        cls.addClassCleanup(env.stop)
        hd.save_config({"hosts": [{"id": "linux", "target": "demo-linux", "storage": SETTINGS},
                                  {"id": "mac", "target": "demo-mac"}]})
        server = hd.ThreadingHTTPServer(("127.0.0.1", 8757), hd.Handler)
        cls.addClassCleanup(server.server_close)
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        cls.addClassCleanup(thread.join)
        cls.addClassCleanup(server.shutdown)

    def call(self, op, host="linux", token=hd.TOKEN, status=200, **fields):
        conn = http.client.HTTPConnection("127.0.0.1", 8757, timeout=5)
        try:
            headers = {"X-Hostdeck-Token": token, "Content-Type": "application/json"}
            if op.startswith("/"):
                conn.request("GET", op, headers=headers)
            else:
                conn.request("POST", "/api/storage", json.dumps(dict(id=host, op=op, **fields)), headers)
            response = conn.getresponse()
            body = json.loads(response.read())
            self.assertEqual(response.status, status, body)
            if status != 200:
                self.assertFalse(body["ok"])
            return body.get("data", body)
        finally:
            conn.close()

    def test_install_and_poll(self):
        self.assertEqual(hd.load_config()["hosts"][0]["storage"], SETTINGS)
        self.assertNotIn("storage", hd.load_config()["hosts"][1])
        self.call("info")
        with patch.object(hd, "run", wraps=hd.run) as run:
            job = self.call("scan")["job"]
            target, script, timeout = run.call_args.args
            self.assertEqual((target, timeout), ("demo-linux", 30))
            self.assertIn((hd.AGENT / "linux/storage.py").read_text(), script)
            self.assertIn('mv -f "$d/storage.py.$$" "$d/storage.py"', script)
            self.assertTrue(script.endswith('exec python3 -I "$d/storage.py"\n'))
            export = script.splitlines()[-2]
            self.assertEqual(json.loads(shlex.split(export)[1].split("=", 1)[1]), dict(op="scan", settings=SETTINGS))
            self.assertEqual(job["state"], "done")
            self.assertEqual(self.call("/api/storage?id=linux&op=poll"), {})
            self.assertEqual(run.call_args.args[1], """cat "$HOME/.cache/hostdeck/storage/job.json" 2>/dev/null || echo '{}'
""")
        self.assertIsNone(self.call("job")["job"])
        self.assertIsNone(self.call("cancel")["job"])

    def test_result_and_clean(self):
        result = self.call("result")
        info = self.call("info")
        self.assertEqual(info["last"]["sections"], result["sections"])
        self.assertEqual(len(result["sections"]), 7)
        self.assertEqual(len(result["hints"]), 3)
        items = result["items"]
        for i in items:
            self.assertEqual(i["frees"], i["size"] - i.get("linked", 0))
        move = next(i for i in items if i["safety"] == "caution")
        cache = next(i for i in items if i.get("catalog") == "pm.uv")
        job = self.call("clean", ids=[move["id"], cache["id"], "t:all"], caution_ok=True)["job"]
        self.assertEqual(job["state"], "done")
        data = job["result"]
        self.assertTrue(all(i["ok"] for i in data["outcomes"]))
        self.assertEqual(data["outcomes"][0]["action"], "purge")
        self.assertEqual(data["trashed"], move["frees"])
        self.assertEqual(data["freed"], cache["frees"] + info["trash"]["size"])
        self.assertEqual(self.call("result")["items"][0]["id"], items[0]["id"])

    def test_trash_and_history(self):
        trash = self.call("trash")
        entry = trash["entries"][0]
        ids = [entry["id"]]
        self.assertEqual(self.call("restore", ids=ids)["restored"], ids)
        self.assertEqual(self.call("purge", ids=ids)["job"]["result"]["freed"], entry["size"])
        self.assertEqual(self.call("purge")["job"]["result"]["freed"], trash["trash"]["size"])
        history = self.call("history")["entries"]
        self.assertGreater(history[0]["at"], history[1]["at"])
        self.assertEqual(len(self.call("history", limit=1)["entries"]), 1)

    def test_demo_coverage(self):
        scan = self.call("result")
        items = scan["items"]
        self.assertEqual(len(items), len({i["id"] for i in items}))
        self.assertEqual({i["safety"] for i in items}, {"safe", "review", "caution"})
        flags = set().union(*(i["flags"] for i in items))
        self.assertEqual(flags, {"in-use", "stale", "git-tracked", "app-copy", "app-data", "referenced", "hard-linked"})
        self.assertTrue(all(not i["selected"] for i in items if "in-use" in i["flags"]))
        self.assertTrue(all(i.get("used_by") for i in items if "referenced" in i["flags"]))
        for section in scan["sections"]:
            group = [i for i in items if i["section"] == section["id"]]
            self.assertGreaterEqual(len({i["group"] for i in group}), 2)
            self.assertEqual(section["frees"], sum(i["frees"] for i in group))
            self.assertEqual(section["selected"], sum(i["frees"] for i in group if i["selected"]))

        def depth(node):
            if not node.get("c"):
                return 0
            self.assertEqual(node["s"], sum(child["s"] for child in node["c"]))
            return 1 + max(depth(child) for child in node["c"])

        self.assertGreaterEqual(depth(scan["map"][0]), 4)
        self.assertEqual(scan["total"], sum(node["s"] for node in scan["map"]))

    def test_poll_failure_is_a_job(self):
        self.call("info")
        job = {"op": "clean", "state": "failed", "error": "The job stopped unexpectedly."}
        with patch.object(hd, "run", return_value=(True, json.dumps(job), "")):
            self.assertEqual(self.call("poll"), job)

    def test_invalid_requests(self):
        self.call("info", token="bad", status=403)
        self.call("info", host="unknown", status=404)
        self.call("info", host="mac", status=400)
        with patch.object(hd, "run", side_effect=AssertionError):
            self.call("shell", status=400)
            self.call("/api/storage?id=linux&op=purge", status=400)
            self.call("clean", ids=["~/Downloads"], caution_ok=True, status=400)
            self.call("clean", ids=["t:all"], caution_ok="false", status=400)
            self.call("restore", ids=[".."], status=400)
            self.call("purge", ids=[], status=400)
            self.call("scan", settings={"roots": "~"}, status=400)
            self.call("clean", ids=["t:all"], caution_ok=True, command="ignored", status=400)

    def test_errors(self):
        self.call("info")
        for out, err, expected in [('{"v":1,"error":"Scan first."}', "ignored", "Scan first."),
                                   ("", "Offline", "Offline"), ("", "", "No answer from demo-linux.")]:
            with patch.object(hd, "run", return_value=(False, out, err)):
                self.assertEqual(self.call("info")["error"], expected)
