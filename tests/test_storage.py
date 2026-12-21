"""Tests for agent/linux/storage.py, run on a throwaway home folder.

    python3 -m unittest discover -s tests -v     (Linux; needs /proc)

Nothing here touches the real home folder, Docker or Ollama: HOME, the state folder and
Ollama's model folder all point into a temporary directory.
"""
import importlib.util, json, os, shutil, subprocess, sys, tempfile, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "agent", "linux", "storage.py")
MB = 1024 * 1024


def write(path, size=0, text=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        if text is not None:
            f.write(text.encode())
        else:
            f.write(os.urandom(size))  # real bytes, so the file takes real blocks


def age(path, days):
    t = time.time() - days * 86400
    os.utime(path, (t, t), follow_symlinks=False)


class StorageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="hd-storage-")
        self.home = os.path.join(self.tmp, "home")
        os.makedirs(self.home)
        self.env = {"HOME": self.home, "HOSTDECK_STORAGE_DIR": os.path.join(self.home, ".cache/hostdeck/storage"),
                    "HOSTDECK_OLLAMA_MODELS": os.path.join(self.home, ".ollama/models"),
                    "HOSTDECK_OLLAMA_URL": "http://127.0.0.1:9"}
        self.old_env = {k: os.environ.get(k) for k in self.env}
        os.environ.update(self.env)
        spec = importlib.util.spec_from_file_location("hd_storage_%d" % id(self), SCRIPT)
        self.s = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.s)
        self.build_home()

    def tearDown(self):
        for k, v in self.old_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        for p in getattr(self, "procs", []):
            p.kill()
            p.wait()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def h(self, rel):
        return os.path.join(self.home, rel)

    def build_home(self):
        h = self.h
        # An old JS project in a git repo: node_modules (big), dist (review), nested node_modules.
        write(h("Desktop/old-app/package.json"), text="{}")
        write(h("Desktop/old-app/node_modules/left-pad/index.js"), 2 * MB)
        write(h("Desktop/old-app/node_modules/left-pad/node_modules/x/i.js"), 1 * MB)
        write(h("Desktop/old-app/dist/bundle.js"), 2 * MB)
        write(h("Desktop/old-app/src/main.js"), text="x")
        subprocess.run(["git", "init", "-q", h("Desktop/old-app")], check=True)
        subprocess.run(["git", "-C", h("Desktop/old-app"), "add", "dist/bundle.js", "package.json"], check=True)
        for p in ("package.json", "src", "src/main.js", ".git", ".git/index", ".git/HEAD"):
            if os.path.exists(h("Desktop/old-app/" + p)):
                age(h("Desktop/old-app/" + p), 90)
        # A fresh Rust project.
        write(h("Desktop/rusty/Cargo.toml"), text="[package]")
        write(h("Desktop/rusty/target/debug/app"), 3 * MB)
        # A folder named build with no project file: not build output.
        write(h("Desktop/notes/build/plan.txt"), 2 * MB)
        # A node_modules that is really its own repository: never matched.
        write(h("Desktop/weird/package.json"), text="{}")
        os.makedirs(h("Desktop/weird/node_modules/.git"))
        write(h("Desktop/weird/node_modules/a.js"), 2 * MB)
        # Virtualenvs: by name, and by contents.
        write(h("Desktop/py/.venv/pyvenv.cfg"), text="home = /usr/bin")
        write(h("Desktop/py/.venv/lib/big.so"), 2 * MB)
        write(h("Desktop/py/envs/scratch/pyvenv.cfg"), text="home = /usr/bin")
        os.makedirs(h("Desktop/py/envs/scratch/bin"))
        write(h("Desktop/py/envs/scratch/lib/x.so"), 2 * MB)
        # Tiny __pycache__ folders, bundled.
        for i in range(3):
            write(h("Desktop/py/pkg%d/__pycache__/m.pyc" % i), 10 * 1024)
        # Caches.
        write(h(".cache/pip/http/a"), 2 * MB)
        write(h(".cache/uv/archive/wheel.so"), 3 * MB)
        os.makedirs(h("Desktop/py/.venv/lib/site"), exist_ok=True)
        os.link(h(".cache/uv/archive/wheel.so"), h("Desktop/py/.venv/lib/site/wheel.so"))
        write(h(".cache/someapp/blob"), 21 * MB)
        # Models: a Hugging Face repo, an Ollama store where two models share a blob, a loose GGUF.
        write(h(".cache/huggingface/hub/models--org--tiny/blobs/abc"), 2 * MB)
        os.makedirs(h(".cache/huggingface/hub/models--org--tiny/snapshots"))
        store = h(".ollama/models")
        write(os.path.join(store, "blobs/sha256-shared"), 1 * MB)
        write(os.path.join(store, "blobs/sha256-onlya"), 3 * MB)
        write(os.path.join(store, "blobs/sha256-onlyb"), 2 * MB)
        for name, own in (("alpha", "onlya"), ("beta", "onlyb")):
            write(os.path.join(store, "manifests/registry.ollama.ai/library/%s/latest" % name), text=json.dumps({
                "config": {"digest": "sha256:shared"}, "layers": [{"digest": "sha256:%s" % own}]}))
        write(h("Downloads/llama.gguf"), 2 * MB)
        write(h("Videos/holiday.mkv"), 3 * MB)
        # A symlink to data outside, inside a cache: deleting the cache must not follow it.
        write(os.path.join(self.tmp, "outside/keep.txt"), text="keep me")
        os.symlink(os.path.join(self.tmp, "outside"), h(".cache/pip/link"))

    def scan(self, **settings):
        base = {"docker": False, "ollama_url": "", "large_mb": 3, "model_mb": 1, "bundle_mb": 1}
        base.update(settings)
        self.s.write_json(self.s.JOB, {"id": "t", "state": "running", "pid": os.getpid()})
        summary = self.s.do_scan({"op": "scan", "settings": base}, self.s.Job({"id": "t"}))
        self.last = self.s.read_json(self.s.LAST)
        return summary

    def item(self, **match):
        for it in self.last["items"]:
            if all(it.get(k) == v for k, v in match.items()):
                return it
        return None

    def clean(self, *ids, caution_ok=False):
        return self.s.do_clean({"op": "clean", "ids": list(ids), "caution_ok": caution_ok}, self.s.Job({"id": "t"}))

    # ------------------------------------------------------------------

    def test_project_rules(self):
        self.scan()
        nm = self.item(path=self.h("Desktop/old-app/node_modules"))
        self.assertIsNotNone(nm)
        self.assertEqual(nm["rule"], "js.node_modules")
        self.assertGreaterEqual(nm["size"], 3 * MB)          # includes the nested one
        self.assertTrue(nm["stale"])
        self.assertTrue(nm["selected"])
        self.assertIsNone(self.item(path=self.h("Desktop/old-app/node_modules/left-pad/node_modules")))
        dist = self.item(path=self.h("Desktop/old-app/dist"))
        self.assertEqual(dist["safety"], "review")
        self.assertIn("git-tracked", dist["flags"])
        self.assertFalse(dist["selected"])
        target = self.item(path=self.h("Desktop/rusty/target"))
        self.assertFalse(target["stale"])
        self.assertFalse(target["selected"])               # fresh project: not picked
        self.assertIsNone(self.item(path=self.h("Desktop/notes/build")))
        self.assertIsNone(self.item(path=self.h("Desktop/weird/node_modules")))
        self.assertEqual(self.item(path=self.h("Desktop/py/.venv"))["rule"], "py.venv-dot")
        self.assertEqual(self.item(path=self.h("Desktop/py/envs/scratch"))["rule"], "py.venv-any")
        bundle = self.item(kind="bundle", rule="py.pycache")
        self.assertEqual(bundle["count"], 3)
        self.assertNotIn("_targets", self.s.public(dict(self.last))["items"][0])

    def test_caches_models_and_files(self):
        self.scan()
        pip = self.item(catalog="pm.pip")
        self.assertEqual(pip["action"], "delete")
        uv = self.item(catalog="pm.uv")
        self.assertGreaterEqual(uv["linked"], 3 * MB)       # hard-linked into the venv
        self.assertLess(uv["frees"], uv["size"])
        self.assertEqual(self.item(title="someapp")["section"], "apps")
        hf = self.item(kind="hf")
        self.assertEqual(hf["title"], "org/tiny")
        self.assertEqual(hf["action"], "trash")
        a = self.item(kind="ollama", title="alpha:latest")
        self.assertGreaterEqual(a["size"], 3 * MB)
        self.assertLess(a["size"], 4 * MB)                  # the shared blob isn't counted
        self.assertEqual(self.item(path=self.h("Downloads/llama.gguf"))["section"], "models")
        self.assertEqual(self.item(path=self.h("Videos/holiday.mkv"))["section"], "large")
        self.assertIsNone(self.item(path=self.h(".cache/uv/archive/wheel.so")))   # inside a cache
        sections = {s["id"]: s for s in self.last["sections"]}
        self.assertGreater(sections["projects"]["size"], 0)
        self.assertTrue(self.last["map"][0]["s"] > 0)

    def test_trash_and_restore(self):
        self.scan()
        nm = self.item(path=self.h("Desktop/old-app/node_modules"))
        out = self.clean(nm["id"])
        self.assertTrue(out["outcomes"][0]["ok"], out)
        self.assertFalse(os.path.exists(nm["path"]))
        entries = self.s.trash_entries()
        self.assertEqual(len(entries), 1)
        self.assertIsNone(self.s.read_json(self.s.LAST)["items"][0].get("_gone"))
        self.assertIsNone(next((i for i in self.s.read_json(self.s.LAST)["items"] if i["id"] == nm["id"]), None))
        self.s.restore_entry(entries[0]["id"])
        self.assertTrue(os.path.exists(os.path.join(nm["path"], "left-pad/index.js")))
        self.assertEqual(self.s.trash_entries(), [])

    def test_cache_delete_keeps_symlink_target(self):
        self.scan()
        pip = self.item(catalog="pm.pip")
        out = self.clean(pip["id"])
        self.assertTrue(out["outcomes"][0]["ok"], out)
        self.assertGreater(out["freed"], 0)
        self.assertFalse(os.path.exists(self.h(".cache/pip")))
        self.assertTrue(os.path.exists(os.path.join(self.tmp, "outside/keep.txt")))

    def test_revalidates_before_removal(self):
        self.scan()
        dist = self.item(path=self.h("Desktop/old-app/dist"))
        os.remove(self.h("Desktop/old-app/package.json"))
        out = self.clean(dist["id"])
        self.assertFalse(out["outcomes"][0]["ok"])
        self.assertIn("project file", out["outcomes"][0]["reason"])
        self.assertTrue(os.path.exists(dist["path"]))

    def test_in_use_is_skipped(self):
        cwd = self.h("Desktop/rusty/target/debug")
        self.procs = [subprocess.Popen(["sleep", "60"], cwd=cwd)]
        time.sleep(0.2)
        self.scan()
        target = self.item(path=self.h("Desktop/rusty/target"))
        self.assertIn("in-use", target["flags"])
        self.assertIn("sleep", target["in_use"])
        out = self.clean(target["id"])
        self.assertFalse(out["outcomes"][0]["ok"])
        self.assertIn("In use", out["outcomes"][0]["reason"])
        self.assertTrue(os.path.exists(target["path"]))

    def test_caution_needs_confirmation(self):
        self.scan()
        it = dict(self.item(path=self.h("Desktop/rusty/target")), safety="caution")
        with self.assertRaises(self.s.Fail):
            self.s.clean_item(it, [self.home], self.s.Usage(False), False)

    def test_file_changed_since_scan(self):
        self.scan()
        f = self.item(path=self.h("Videos/holiday.mkv"))
        write(f["path"], 5 * MB)
        out = self.clean(f["id"])
        self.assertFalse(out["outcomes"][0]["ok"])
        self.assertTrue(os.path.exists(f["path"]))

    def test_ollama_trash_keeps_shared_blob(self):
        self.scan()
        a = self.item(kind="ollama", title="alpha:latest")
        out = self.clean(a["id"])
        self.assertTrue(out["outcomes"][0]["ok"], out)
        store = self.h(".ollama/models")
        self.assertFalse(os.path.exists(os.path.join(store, "blobs/sha256-onlya")))
        self.assertTrue(os.path.exists(os.path.join(store, "blobs/sha256-shared")))
        self.assertTrue(os.path.exists(os.path.join(store, "manifests/registry.ollama.ai/library/beta/latest")))
        self.s.restore_entry(self.s.trash_entries()[0]["id"])
        self.assertTrue(os.path.exists(os.path.join(store, "blobs/sha256-onlya")))
        self.assertTrue(os.path.exists(os.path.join(store, "manifests/registry.ollama.ai/library/alpha/latest")))

    def test_bundle_clean(self):
        self.scan()
        b = self.item(kind="bundle", rule="py.pycache")
        out = self.clean(b["id"])
        self.assertTrue(out["outcomes"][0]["ok"], out)
        for i in range(3):
            self.assertFalse(os.path.exists(self.h("Desktop/py/pkg%d/__pycache__" % i)))
            self.assertTrue(os.path.exists(self.h("Desktop/py/pkg%d" % i)))

    def test_excluded_folder_inside_an_item_is_protected(self):
        write(self.h(".cache/pip/wheels/b"), 2 * MB)
        self.scan(exclude=[self.h(".cache/pip/http")])
        pip = self.item(catalog="pm.pip")
        out = self.clean(pip["id"])
        self.assertFalse(out["outcomes"][0]["ok"])
        self.assertIn("skip", out["outcomes"][0]["reason"])
        self.assertTrue(os.path.exists(self.h(".cache/pip/http/a")))

    def test_trash_item_follows_the_trash(self):
        self.scan()
        nm = self.item(path=self.h("Desktop/old-app/node_modules"))
        self.clean(nm["id"])
        t = next(i for i in self.s.read_json(self.s.LAST)["items"] if i["kind"] == "hostdeck-trash")
        self.assertEqual(t["frees"], t["size"])
        self.assertGreater(t["size"], 0)
        self.s.restore_entry(self.s.trash_entries()[0]["id"])
        self.s.update_last_trash()
        self.assertFalse(any(i["kind"] == "hostdeck-trash" for i in self.s.read_json(self.s.LAST)["items"]))

    def test_unknown_ids_are_refused(self):
        self.scan()
        with self.assertRaises(self.s.Fail):
            self.clean("p:doesnotexist")

    def test_guard(self):
        v = lambda p: self.s.violation(p, [self.home])
        for bad in ("/", "/etc/passwd", "/usr/local/lib", self.home, os.path.dirname(self.home),
                    self.h(".ssh/id_rsa"), self.h(".config/app/settings.json"), self.h("Desktop"),
                    self.h(".cache"), self.h(".local/share/keyrings/x"), self.h(".local/share/hostdeck/trash"),
                    "/tmp/elsewhere/x"):
            self.assertIsNotNone(v(bad), bad)
        for ok in (self.h("Desktop/old-app/node_modules"), self.h(".cache/pip"), self.h(".cache/huggingface/hub/models--a--b")):
            self.assertIsNone(v(ok), ok)
        # A link to a protected place is judged by where the link is, and removes only the link.
        os.symlink(self.h(".ssh"), self.h("Desktop/sshlink"))
        self.assertIsNone(v(self.h("Desktop/sshlink")))
        self.assertIsNotNone(v(self.h("Desktop/sshlink/../../.ssh/x")))

    def test_auto_purge_and_purge(self):
        self.scan()
        nm = self.item(path=self.h("Desktop/old-app/node_modules"))
        self.clean(nm["id"])
        e = self.s.trash_entries()[0]
        meta_path = os.path.join(self.s.TRASH, e["id"], "meta.json")
        meta = self.s.read_json(meta_path)
        meta["trashed"] -= 8 * 86400
        self.s.write_json(meta_path, meta)
        self.s.auto_purge(self.s.Job({"id": "t"}))
        self.assertEqual(self.s.trash_entries(), [])

    def test_background_job_end_to_end(self):
        os.makedirs(os.path.dirname(self.s.SCRIPT), exist_ok=True)
        shutil.copy(SCRIPT, self.s.SCRIPT)
        env = dict(os.environ, HOSTDECK_STORAGE=json.dumps({"op": "scan", "settings": {
            "docker": False, "ollama_url": "", "large_mb": 3, "model_mb": 1}}))
        out = subprocess.run([sys.executable, "-I", self.s.SCRIPT], env=env, stdout=subprocess.PIPE, check=True)
        job = json.loads(out.stdout)["job"]
        self.assertEqual(job["state"], "running")
        again = subprocess.run([sys.executable, "-I", self.s.SCRIPT], env=env, stdout=subprocess.PIPE)
        deadline = time.time() + 60
        while time.time() < deadline:
            j = self.s.read_json(self.s.JOB)
            if j and j.get("state") != "running":
                break
            time.sleep(0.2)
        self.assertEqual(j["state"], "done", j)
        self.assertGreater(j["result"]["items"], 5)
        if again.returncode == 1:
            self.assertIn("already running", json.loads(again.stdout)["error"])
        env["HOSTDECK_STORAGE"] = json.dumps({"op": "result"})
        res = json.loads(subprocess.run([sys.executable, "-I", self.s.SCRIPT], env=env, stdout=subprocess.PIPE).stdout)
        self.assertTrue(all("_targets" not in i and "argv" not in i for i in res["items"]))
        env["HOSTDECK_STORAGE"] = json.dumps({"op": "info"})
        info = json.loads(subprocess.run([sys.executable, "-I", self.s.SCRIPT], env=env, stdout=subprocess.PIPE).stdout)
        self.assertEqual(info["job"]["state"], "done")
        self.assertTrue(info["disks"])


if __name__ == "__main__":
    unittest.main()
