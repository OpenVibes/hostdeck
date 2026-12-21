# Storage cleaner: contract (v1)

The Storage tab shows what fills a Linux host's disk and cleans it safely. All the work happens on the
host in one script, `agent/linux/storage.py` (Python 3.8+, standard library, no sudo). Clients only send
requests, draw the answers, and ask the person before anything is removed. This file is the contract
between the script and the clients. Changing a field's name or meaning needs a new `v`.

Linux hosts only in v1. The tab is shown when `hd status` reports `os=linux` and the host has `python3`
(macOS hosts later).

## 1. Calling the script

Every call except polling is one `bash -s` script: it installs the current `storage.py` in the host's
cache folder, then runs it with the request as JSON in `HOSTDECK_STORAGE`. Build it exactly like this
(`<source>` is the embedded `agent/linux/storage.py`, `<request>` the JSON, single-quoted with the
client's usual `shq`/`q` helper):

```bash
umask 077; d="$HOME/.cache/hostdeck/storage"; mkdir -p "$d"; chmod 700 "$d"
cat > "$d/storage.py.$$" <<'HOSTDECK_EOF'
<source>
HOSTDECK_EOF
mv -f "$d/storage.py.$$" "$d/storage.py"
export HOSTDECK_STORAGE=<request>
exec python3 -I "$d/storage.py"
```

The script prints **one JSON object** on stdout. On failure it prints `{"v":1,"error":"<sentence for a
person>"}` and exits 1: show `error` as is. Any other non-zero exit with no JSON: show stderr, or "No answer
from <host>". Use a 30 s timeout for these calls (`result` can be ~300 KB).

Polling a running job is a plain read, without Python and without re-sending the script:

```bash
cat "$HOME/.cache/hostdeck/storage/job.json" 2>/dev/null || echo '{}'
```

Poll every 1 s while a job runs and the tab is visible, otherwise stop polling. When `updated` is more than
20 s old and `state` is still `running`, call `{"op":"job"}` once instead: it notices a worker that died
and reports it as `failed`.

## 2. Ops

| Request | Answer | Notes |
|---|---|---|
| `{"op":"info"}` | `Info` | Cheap. Call it when the tab opens. |
| `{"op":"scan","settings":{…}}` | `{"job": Job}` | Starts a background scan. `settings` optional, see §5. |
| `{"op":"job"}` | `{"job": Job\|null}` | |
| `{"op":"result"}` | `Result`, or `{"v":1,"items":null}` before any scan | The last scan, kept on the host. Fetch it when a scan or clean job finishes, and when the tab opens and `info.last` exists. |
| `{"op":"clean","ids":[…],"caution_ok":bool}` | `{"job": Job}` | Ids from the last `Result` only. Items with `safety: "caution"` are refused unless `caution_ok` is true. |
| `{"op":"cancel"}` | `{"job": Job}` | Stops a running scan or clean (a clean stops between items). |
| `{"op":"trash"}` | `{"entries":[TrashEntry], "trash": TrashSummary, "trash_days": 7}` | Hostdeck's own trash on the host. |
| `{"op":"restore","ids":[…]}` | `{"restored":[id], "failed":[{"id","reason"}], "trash": TrashSummary}` | Puts trash entries back where they were. Runs at once (renames only). |
| `{"op":"purge","ids":[…]}` | `{"job": Job}` | Deletes trash entries for good; no `ids` = all. |
| `{"op":"history","limit":50}` | `{"entries":[HistoryEntry]}` | Newest first. |

Only one job runs at a time per host. Starting a second gives `error: "A scan is already running."`.

## 3. Shapes

Times are Unix seconds. Sizes are bytes; show them in decimal units (1 GB = 1000 MB), like the rest of
Hostdeck. Paths are absolute; show `display` (the path with `~` for the home folder) where given.

**Info**
```json
{"v":1, "host":"…", "home":"/home/sam", "python":"3.12.3",
 "disks":[Disk], "job": Job|null, "last": {"scanned_at", "took", "total", "sections":[Section], "cleaned_at"}|null,
 "trash": TrashSummary, "trash_days": 7, "defaults": Settings, "caps": {"docker": bool, "git": bool}}
```
**Disk** `{"mount":"/", "device":"/dev/nvme0n1p1", "fs":"ext4", "size", "used", "free", "readonly": bool}`

**Job** `{"v":1, "id", "op":"scan|clean|purge", "state":"running|done|failed|cancelled", "pid", "started", "updated",
"finished"?, "phase", "progress": 0…1, "error"?, "result"?}` plus while scanning `dirs`, `files`, `bytes`,
`current` (the top-level folder being read), and while cleaning `total`, `done`, `current` (item title),
`freed`, `trashed`. Phases: `starting`, `purging old trash`, `disks`, `walk`, `checks`, `models`, `docker`,
`hints`, `clean`, `purge`, `done`, `cancelled`. Show `progress` as a bar and a line such as "Reading
~/Desktop · 1.2 M files".
- `result` of a scan: `{"items", "total", "frees", "took"}`
- `result` of a clean: `{"outcomes":[Outcome], "freed", "trashed", "missing":[id], "failed": n}`
- `result` of a purge: `{"purged", "freed"}`

**Outcome** `{"id", "title", "display", "size", "action", "ok": bool, "reason": string|null, "trash": entryId|null, "freed", "trashed"}`.
When `ok` is false, `reason` says why the item was left alone (it's in use, its project file is gone, it changed,
…). When `ok` is true, `reason` may carry a note.

**Result**
```json
{"v":1, "host", "home", "scanned_at", "took", "settings": Settings, "roots":["/home/sam"],
 "disks":[Disk], "total": bytes, "files": n, "unreadable":[{"path","error"}],
 "map":[MapNode], "items":[Item], "sections":[Section], "hints":[Hint],
 "docker": {"volumes", "volumes_size", "images_size", "note"}|null,
 "ollama": {"store", "count", "size", "running": bool}|null,
 "locked_files": {"count", "size"}, "cleaned_at"?}
```
`total` counts hard-linked files once. `locked_files` are large files this user can't remove (another user's
files, like a photo server's library): counted, not listed.

**Section** `{"id", "title", "count", "size", "frees", "selected"}`, in this order:
`projects` Project folders · `caches` Developer caches · `models` AI models · `docker` Docker · `apps` App caches ·
`large` Large files · `system` System. `selected` is what the pre-selected items free.

**Item**
| Field | |
|---|---|
| `id` | Stable across scans for the same thing. The only thing a client ever sends back. |
| `section`, `group` | Section id, and a group heading inside it (ecosystem such as "Python", "Ollama", "Hugging Face", "Unused images"…). |
| `kind` | `folder` (a project folder), `bundle` (many small project folders of one rule, `count` of them, `sample` up to 5 paths), `cache`, `hf`, `ollama`, `file`, `command` (Docker), `hostdeck-trash`. |
| `title`, `path`, `display`, `paths`? | `path` is null for bundles, Docker and multi-path caches (`paths` lists them). |
| `project`, `rule` | Project folders: the project it belongs to and the rule that matched it. |
| `size`, `linked`, `frees`, `files` | `size` counts every byte. `linked` is how much of it is in hard-linked files that may live on elsewhere (uv and pnpm installs link files from their cache into virtualenvs). **`frees` = size − linked is what removing it alone surely frees; show this as the main number** and, when `linked` > 0, a note like "26 GB, 25 GB of it shared with other folders by hard links: frees about 0.9 GB alone, more when those go too". Ollama: `size` = bytes only this model uses, `total_size` = with shared layers. |
| `last_used` | Projects: the project's last change. Files, caches, models: last read (atime, roughly to the day). null = unknown. `modified` on files. |
| `safety` | `safe` (rebuilt automatically), `review` (usually rebuildable, check first), `caution` (may not come back: an app's own copy, Unreal saves…). Green / amber / red with these words. |
| `action` | `delete` (gone for good: caches), `trash` (Hostdeck's trash, restorable for 7 days), `command` (`command` is the docker command it runs, show it), `purge` (empties Hostdeck's trash). |
| `detail`, `restore`, `note`? | One line on what it is; how it comes back (`npm install`, `ollama pull qwen3:8b`…). |
| `flags` | Any of: `stale` (project untouched for `stale_days`), `git-tracked` (holds files tracked by git: removing shows as changes), `in-use` (see `in_use`), `referenced` (see `used_by`), `app-copy` / `app-data` (inside an app's own folder), `hard-linked`. |
| `in_use` | Who uses it now: `"python3 (pid 1234)"`, `"service my-worker.service"`, `"container photos"`, `"cron"`, `"loaded in Ollama right now"`. The script refuses to remove in-use items when cleaning, so show them disabled with this text. |
| `used_by` | Ollama: apps whose settings name the model (`["app notes"]`). Not a lock, a warning. |
| `selected` | The script's pre-selection: safe, stale, not git-tracked, not in use. Start with this selection. |
| `stale`, `count`, `sample`, `catalog`, `file_kind`, `total_size`, `created` | Extra detail where it applies. |

**MapNode** `{"n": name, "s": bytes, "c": [MapNode]?, "other": true?}`: the folder tree under each root, down
to 5 levels, children above 0.1% of the total (and 10 MB), at most 40 per folder, the rest folded into one
`"(other)"` node. Root nodes also have `"p"` (absolute path). Build paths by joining names.

**Hint** `{"id", "title", "size"|null, "command", "detail"}`: space only root can free (APT downloads, the
system journal, old snap revisions, system crash dumps). **Never run these.** Show the command with a Copy
button and "Run it in a terminal on <host>".

**TrashEntry** `{"id", "title", "section", "kind", "size", "trashed", "expires", "display", "restore", "moved":[{"from","to"}]}`
**TrashSummary** `{"count", "size", "next_purge"|null}`
**HistoryEntry** `{"at", "op":"clean|purge|restore", "freed"?, "trashed"?, "items":[Outcome-like]}`

## 4. What the client must do (safety)

1. **Review before every clean.** A sheet lists the chosen items with size, safety and action, and totals:
   "Frees 12.4 GB now · 30.1 GB to Hostdeck's trash (restorable for 7 days, then freed)". If any chosen item is
   `caution`, the sheet has an unticked "I understand these may not come back" checkbox, and its state is sent
   as `caution_ok`. The confirm button names the total.
2. **Send ids, never paths.** The script cleans only items from its own last scan, checks each one again right
   before removing it (protected locations, the matching rule, in use now, changed size), and reports each
   outcome. Show the outcomes: what was freed, what went to the trash, and each skipped item with its reason.
3. In-use items can't be ticked. `not-removable` never appears (those files are only counted in `locked_files`).
4. After a clean or purge, fetch `result` again: the script removes cleaned items from it, so no rescan is needed.
5. Hostdeck's trash is a view of its own: entries with size, where they came from, "frees in N days", **Put
   back** (restore) and **Delete now** (purge), plus "Empty Hostdeck's trash". The System section also shows it
   as one item.
6. Docker volumes and sudo hints are shown, never acted on.

## 5. Settings

Per host, kept by the client next to the host's other settings, and sent with every `scan`:

```json
{"roots":["~"], "exclude":[], "stale_days":30, "large_mb":500, "model_mb":100, "bundle_mb":5,
 "docker":true, "ollama_url":"http://127.0.0.1:11434"}
```
Missing keys use these defaults (`info.defaults`). `exclude`d folders are neither read nor cleaned. Offer at
least: extra folders to scan, folders to skip, "stale after N days", "large files from N MB".

## 6. Demo hosts

The demo targets (`demo-linux`) answer every op from `agent/demo/storage-linux.json`, a made-up `Result` (user
`sam`, home `/home/sam`, no real names, paths or addresses). `info` is derived from it, `scan` returns a job
that is `done` at once, `clean` returns a `done` job whose outcomes are all `ok`, and `trash`/`history` return
small made-up lists. Every screenshot comes from the demo.
