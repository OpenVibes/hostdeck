"""Build a reproducible, entirely fictional scan. Demo clients shift dates together."""
import hashlib
import json
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "agent/demo"
HOME = "/home/sam"
DAY = 86400
NOW = 1797854400
GB = 10**9
TRASH = ".local/share/hostdeck/trash"
items = []


def add(section, group, kind, name, gb, detail, path=None, safety="review", action="trash",
        days=None, linked=0, flags=(), who=None, selected=False, **extra):
    key = path or name
    prefix = {"folder": "p", "bundle": "pb", "file": "f", "ollama": "ol", "cache": "c",
              "hf": "hf", "command": "di", "hostdeck-trash": "t"}[kind]
    iid = extra.pop("id", prefix + ":" + hashlib.sha1(key.encode()).hexdigest()[:16])
    size = round(gb * GB)
    row = dict(id=iid, section=section, group=group, kind=kind, title=name, size=size,
               path=HOME + "/" + path if path else None, safety=safety, action=action, detail=detail,
               flags=list(flags), selected=selected and not who, frees=size - round(linked * GB), **extra)
    if path:
        row["display"] = "~/" + path
    if days is not None:
        row["last_used"] = NOW - days * DAY
    if kind in ("folder", "bundle", "cache", "hf"):
        row.update(files=max(1, size // 130000), linked=round(linked * GB))
    if kind == "cache":
        row.setdefault("paths", [row["path"]])
        row.setdefault("scope", "folder")
    if who:
        row["flags"].append("in-use")
        row["in_use"] = who
    items.append(row)


def project(name, folder, gb, days, group, rule, detail, restore, safety="safe", who=None, tracked=False):
    root = "Projects/" + name
    flags = (["stale"] if days > 30 else []) + (["git-tracked"] if tracked else [])
    add("projects", group, "folder", folder, gb, detail, root + "/" + folder, safety, days=days,
        flags=flags, who=who, project=HOME + "/" + root, rule=rule, restore=restore, stale=days > 30,
        selected=safety == "safe" and days > 30 and not tracked)


js = "JavaScript / TypeScript"
for name, size, days, who in [("lunar-press", 8.6, 98, None), ("reed-board", 3.1, 2, "container reed-web"),
                              ("kite-desk", 4.2, 41, None)]:
    project(name, "node_modules", size, days, js, "js.node_modules", "Installed dependencies.", "npm install", who=who)
project("lunar-press", "dist", 1.3, 98, js, "js.dist", "Bundled website.", "npm run build", "review", tracked=True)
project("wave-loom", "target", 32, 119, "Rust", "rust.target", "Cargo build output.", "cargo build")
project("moss-index", "target", 9.5, 6, "Rust", "rust.target", "Cargo build output.", "cargo build",
        who="service moss-index.service")
for name, size, days, who in [("tide-lab", 15.4, 85, None), ("dune-reader", 7.1, 1, "python3 (pid 3612)")]:
    project(name, ".venv", size, days, "Python", "py.venv-dot", "Python virtual environment.",
            "python3 -m venv .venv && pip install -r requirements.txt", "review", who)
project("opal-bay", "Saved", 3.8, 49, "Game engines", "unreal.saved", "Unreal settings and autosaves.",
        "Some saves cannot be rebuilt.", "caution")
add("projects", "Python", "bundle", "184 small __pycache__ folders", .312, "Compiled Python bytecode.",
    safety="safe", days=85, count=184, stale=True, rule="py.pycache", selected=True, flags=["stale"],
    restore="Rebuilt automatically.", sample=[f"~/Projects/tide-lab/{n}/__pycache__"
                                             for n in ("core", "io", "models", "tests", "tools")])

for name, folder, size, group, linked in [
        ("uv", "uv", 26, "Package managers", 25.1), ("pip", "pip", 5.2, "Package managers", 0),
        ("ccache", "ccache", 9.3, "Build tools", 0), ("Electron", "electron", 2.8, "Build tools", 0)]:
    add("caches", group, "cache", name + " cache", size, "Downloaded packages or cached builds.",
        ".cache/" + folder, "safe", "delete", 12, linked, catalog="pm." + folder, selected=True,
        restore="Rebuilt the next time you use the tool.")
for name, size, group in [("PixelSail", 4.8, "Image editors"), ("CloudReel", 2.2, "Video editors"),
                          ("InkShell", 1.6, "App caches")]:
    add("apps", group, "cache", name, size, "Cached app files. Close the app before cleaning.",
        ".cache/" + name, action="delete", days=7)

store = ".ollama/models"
for model, size, users, who in [("quartz:32b", 19.4, ["app InkShell", "container reed-web"], None),
                                ("quartz:8b", 5.2, ["app InkShell"], "loaded in Ollama right now")]:
    add("models", "Ollama", "ollama", model, size, "Shares 400 MB of layers with another model.",
        store + "/manifests/registry.ollama.ai/library/" + model.replace(":", "/"), days=0 if who else 19,
        total_size=round((size + .4) * GB), used_by=users, flags=["referenced"], who=who, restore="ollama pull " + model)
for name, size, app in [("cobalt-vision", 27, False), ("pebble-text", 8, True)]:
    base = ".local/share/InkShell" if app else ".cache"
    add("models", "Hugging Face", "hf", "mistlab/" + name, size, "Model weights and snapshots.",
        base + "/huggingface/hub/models--mistlab--" + name, "caution" if app else "review", days=68,
        flags=["app-copy"] if app else [], restore="Download the model again.")

add("docker", "Build cache", "command", "Docker build cache", 34, "Unused build layers.",
    id="docker:buildcache", safety="safe", action="command", command="docker builder prune -af",
    selected=True, note="Docker reports 31 GB reclaimable.")
for ref, size, dangling in [("mistlab/render:2", 9.5, False), ("ec01bfc583ae", 1.7, True)]:
    add("docker", "Unused images", "command", ("Untagged image " if dangling else "") + ref, size,
        "No container uses this image.", action="command", safety="safe" if dangling else "review",
        command="docker image rm " + ref, selected=dangling, created="3 months ago")

for path, size, kind, flags in [("Videos/lagoon-cut.mov", 36, "video", []),
                                ("Downloads/stone-kit.zip", 5.9, "archive", ["hard-linked"]),
                                ("Downloads/sandbox.qcow2", 24, "disk image", []),
                                (".local/share/InkShell/library.db", 3.6, "database", ["app-data"])]:
    add("large", kind.capitalize() + "s", "file", path.split("/")[-1], size,
        "InkShell's own library." if "app-data" in flags else "Last opened four months ago.",
        path, "caution" if "app-data" in flags else "review", days=125, modified=NOW-134*DAY,
        flags=flags, file_kind=kind)

trash, history = [], []
for days, name, gb in [(4, "copper-kite", 2.4), (2, "lake-watch", 1.2)]:
    at = NOW - days * DAY
    eid = f"{at}-ab56ce0{days}"
    path = f"/Projects/{name}/node_modules"
    entry = dict(id=eid, title="node_modules", section="projects", kind="folder", size=round(gb * GB),
                 trashed=at, expires=at+7*DAY, display="~"+path, restore="npm install",
                 moved=[{"from": HOME+path, "to": f"{HOME}/{TRASH}/{eid}/payload/0-node_modules"}])
    trash.append(entry)
    outcome = dict(id="p:"+hashlib.sha1(path.encode()).hexdigest()[:16], title=entry["title"], display=entry["display"],
                   size=entry["size"], ok=True, reason=None, action="trash", trash=eid, freed=0, trashed=entry["size"])
    history.insert(0, dict(at=at, op="clean", freed=0, trashed=entry["size"], items=[outcome]))
history.append(dict(at=NOW-8*DAY, op="purge", freed=6*GB, trashed=0,
                    items=[dict(title="target", display="~/Projects/ridge/target", size=6*GB, action="purge", ok=True)]))
add("system", "System", "hostdeck-trash", "Hostdeck trash", 3.6, "Empties the current trash permanently.",
    TRASH, action="purge", id="t:all")
add("system", "Previews", "cache", "Thumbnails", 1.1, "Picture previews, rebuilt automatically.",
    ".cache/thumbnails", "safe", "delete", 2, selected=True, catalog="sys.thumbs")
add("system", "Crash reports", "cache", "Crash dumps", .85, "Core files from crashed apps.",
    ".local/share/apport/coredump", "safe", "delete", 42, selected=True, catalog="sys.coredumps", scope="contents")

sections = []
for sid, title in zip("projects caches models docker apps large system".split(),
                      ["Project folders", "Developer caches", "AI models", "Docker", "App caches", "Large files", "System"]):
    rows = [i for i in items if i["section"] == sid]
    sections.append(dict(id=sid, title=title, count=len(rows), size=sum(i["size"] for i in rows),
                         frees=sum(i["frees"] for i in rows), selected=sum(i["frees"] for i in rows if i["selected"])))


def node(name, size, *children):
    data = dict(n=name, s=size * GB)
    if children:
        rest = data["s"] - sum(n["s"] for n in children)
        assert rest >= 0
        data["c"] = list(children) + ([dict(n="(other)", s=rest, other=True)] if rest else [])
    return data


tree = node("~", 612,
            node("Videos", 168, node("Renders", 82, node("Lagoon", 50), node("Bay", 25)), node("Footage", 48)),
            node("Projects", 138, node("wave-loom", 38, node("target", 32, node("debug", 23), node("release", 8))),
                 node("tide-lab", 32, node(".venv", 16), node("datasets", 12)), node("lunar-press", 18),
                 node("opal-bay", 17), node("moss-index", 12)),
            node("Downloads", 92, node("Media", 40), node("Kits", 14)),
            node(".cache", 87, node("huggingface", 27, node("hub", 27, node("models--mistlab--cobalt-vision", 27))),
                 node("uv", 26, node("archive-v0", 24)), node("ccache", 9), node("pip", 5)),
            node(".local", 56, node("share", 54, node("InkShell", 19), node("hostdeck", 4))),
            node(".ollama", 25, node("models", 25, node("blobs", 25))), node("Pictures", 24))
tree["p"] = HOME
hints = [
    dict(id="hint.apt", title="APT package downloads", size=2*GB, command="sudo apt-get clean",
         detail="Removes downloaded package files."),
    dict(id="hint.journal", title="System journal", size=4*GB, command="sudo journalctl --vacuum-size=500M",
         detail="Keeps the newest 500 MB of logs."),
    dict(id="hint.snap", title="Old snap versions", size=820000000, command="sudo snap remove inkshell --revision=12",
         detail="One disabled revision remains after an update.")]
settings = dict(roots=["~"], exclude=[], stale_days=30, large_mb=500, model_mb=100, bundle_mb=5,
                docker=True, ollama_url="http://127.0.0.1:11434")
disk = dict(mount="/", device="/dev/nvme0n1p2", fs="ext4", size=1000*GB, used=804*GB, free=196*GB, readonly=False)
result = dict(v=1, host="studio", home=HOME, scanned_at=NOW-7200, took=51.2, settings=settings, roots=[HOME],
              disks=[disk], total=tree["s"], files=1854072, unreadable=[], map=[tree],
              items=sorted(items, key=lambda i: -i["size"]), sections=sections, hints=hints,
              docker=dict(volumes=11, volumes_size=38*GB, images_size=21*GB, note="Hostdeck never removes volumes."),
              ollama=dict(store=HOME+"/"+store, count=2, size=25*GB, running=True), locked_files=dict(count=6, size=13*GB))

if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    for suffix, data in [("", result), ("-trash", trash), ("-history", history)]:
        (OUT / f"storage-linux{suffix}.json").write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
