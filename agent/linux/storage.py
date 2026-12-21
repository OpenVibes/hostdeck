"""Hostdeck storage cleaner for Linux hosts. No sudo, Python 3.8+, standard library only.

A client writes this file to ~/.cache/hostdeck/storage/storage.py and runs it with the
request in HOSTDECK_STORAGE, a JSON object {"op": ...}. Every op prints one JSON object.
Scans, cleanups and purges run as a background job (so they survive the SSH login ending);
clients poll ~/.cache/hostdeck/storage/job.json with a plain `cat`. docs/STORAGE.md is the
contract: ops, the result format and the safety rules.

Safety, in short: the client only ever sends item ids from this script's own last scan,
never paths. Every removal is re-checked right before it happens (protected locations,
the rule that matched it, whether a process, service or container uses it now, whether a
file changed size). Caches are deleted; project folders, AI models and large files go to
Hostdeck's own trash for TRASH_DAYS days; Docker is cleaned only through docker's own
commands and its volumes are never touched. Nothing here runs sudo: what needs root is
reported as a command for a person to run.
"""
import bisect, errno, fcntl, hashlib, json, os, re, shutil, signal, socket, stat, subprocess, sys, time
import urllib.request

VERSION = 1
HOME = os.path.realpath(os.path.expanduser("~"))
STATE = os.environ.get("HOSTDECK_STORAGE_DIR") or os.path.join(HOME, ".cache", "hostdeck", "storage")
TRASH = os.path.join(HOME, ".local", "share", "hostdeck", "trash")
HISTORY = os.path.join(HOME, ".local", "state", "hostdeck", "storage-history.jsonl")
TRASH_DAYS = 7
JOB = os.path.join(STATE, "job.json")
LAST = os.path.join(STATE, "last.json")
LOCK = os.path.join(STATE, "lock")
SCRIPT = os.path.join(STATE, "storage.py")

DEFAULTS = {
    "roots": ["~"],          # folders to scan; the home folder by default
    "exclude": [],           # never scanned or cleaned
    "stale_days": 30,        # a project untouched this long is "stale"
    "large_mb": 500,         # files at least this big are listed as large files
    "model_mb": 100,         # loose model files (.gguf, .safetensors, ...) at least this big
    "bundle_mb": 5,          # project folders smaller than this are grouped per rule
    "docker": True,
    "ollama_url": "http://127.0.0.1:11434",
}

MB = 1024 * 1024


class Cancelled(Exception):
    pass


class Fail(Exception):
    pass


# ---------------------------------------------------------------------------------------
# small helpers

def now():
    return int(time.time())


def ensure_dir(path, mode=0o700):
    os.makedirs(path, mode=mode, exist_ok=True)


def write_json(path, data):
    ensure_dir(os.path.dirname(path))
    tmp = "%s.%d.tmp" % (path, os.getpid())
    with open(tmp, "w") as f:
        json.dump(data, f, separators=(",", ":"))
    os.replace(tmp, path)


def read_json(path, default=None):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def run(argv, timeout=10, env=None):
    try:
        p = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout,
                           stdin=subprocess.DEVNULL, env=env)
        return p.returncode, p.stdout.decode(errors="replace"), p.stderr.decode(errors="replace")
    except (OSError, subprocess.SubprocessError) as e:
        return 127, "", str(e)


def which(name):
    return shutil.which(name)


def item_id(prefix, key):
    return prefix + ":" + hashlib.sha1(key.encode("utf-8", "surrogateescape")).hexdigest()[:16]


def inside(path, parent):
    """True when path is parent or below it."""
    return path == parent or path.startswith(parent.rstrip("/") + "/")


def expand(p):
    p = os.path.expanduser(p) if p.startswith("~") else p
    return os.path.normpath(p)


def abbreviate(p):
    return "~" + p[len(HOME):] if inside(p, HOME) else p


def alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, ValueError, TypeError):
        return False


def blocks(st):
    return st.st_blocks * 512


# ---------------------------------------------------------------------------------------
# safety guard: the last line of defence, used for every removal

PROTECTED_TREES = [
    "/bin", "/boot", "/dev", "/etc", "/lib", "/lib32", "/lib64", "/libx32", "/proc", "/root", "/run",
    "/sbin", "/snap", "/sys", "/usr", "/var", "/opt", "/srv/.protected",
]
HOME_PROTECTED_TREES = [
    ".ssh", ".gnupg", ".pki", ".password-store", ".config", ".local/share/keyrings", ".mozilla",
    ".thunderbird", ".kube", ".aws", ".docker", ".gcloud", ".azure", ".tailscale",
    ".local/share/hostdeck", ".local/state",
]
HOME_PROTECTED_EXACT = [
    "", "Desktop", "Documents", "Downloads", "Music", "Pictures", "Public", "Templates", "Videos",
    "snap", ".cache", ".local", ".local/share", ".local/bin", ".local/lib", ".local/opt", ".local/src",
    ".cargo", ".rustup", ".npm", ".bun", ".gradle", ".m2", ".android", ".nvm", ".pyenv", ".conda",
    "go", ".zshrc", ".zshenv", ".zprofile", ".bashrc", ".bash_profile", ".profile", ".gitconfig",
    ".netrc", ".npmrc", ".pypirc", ".ollama", ".ollama/models", ".cache/huggingface",
    ".cache/huggingface/hub", "Storage", "Android", ".var", ".var/app",
]


def canonical(raw):
    """Normalises the path and resolves symlinks in its parent folders, but never the last
    component: removing a symlink removes the link, not what it points to."""
    path = os.path.normpath(os.path.abspath(raw))
    parent, name = os.path.split(path)
    if not name:
        return path
    return os.path.join(os.path.realpath(parent), name)


def is_mount(path):
    try:
        return os.path.ismount(path) and not os.path.islink(path)
    except OSError:
        return False


def violation(raw, roots):
    """A reason why `raw` must not be removed, or None when it may be."""
    path = canonical(raw)
    parts = [p for p in path.split("/") if p]
    if len(parts) < 2:
        return "%s is a top-level system folder." % path
    if inside(HOME, path):
        return "%s contains the home folder." % abbreviate(path)
    for rel in HOME_PROTECTED_EXACT:
        if path == os.path.normpath(os.path.join(HOME, rel)):
            return "%s is a protected folder. Its contents can be cleaned, not the folder itself." % abbreviate(path)
    for rel in HOME_PROTECTED_TREES:
        if inside(path, os.path.join(HOME, rel)):
            return "%s is inside a protected location." % abbreviate(path)
    if not inside(path, HOME):
        for tree in PROTECTED_TREES:
            if inside(path, tree):
                return "%s is part of the system." % path
    if not any(inside(path, r) and path != r for r in roots):
        return "%s is outside the folders Hostdeck was asked to scan." % abbreviate(path)
    if is_mount(path):
        return "%s is the root of a mounted disk." % abbreviate(path)
    return None


# ---------------------------------------------------------------------------------------
# developer folder rules (ported from Disk Analyser's ArtifactRules)

ECOSYSTEMS = {
    "javascript": "JavaScript / TypeScript", "python": "Python", "rust": "Rust", "apple": "Swift / Xcode",
    "jvm": "Java / Kotlin / Scala", "android": "Android", "dotnet": ".NET", "cpp": "C / C++",
    "dart": "Dart / Flutter", "ruby": "Ruby", "php": "PHP", "elixir": "Elixir / Erlang", "haskell": "Haskell",
    "gamedev": "Game engines", "infrastructure": "Infrastructure & other", "web": "Static sites & docs",
}

JS = ["package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock"]
GRADLE = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
PYPROJ = ["pyproject.toml", "setup.py", "setup.cfg"]
UNITY = ["ProjectSettings/ProjectVersion.txt"]
DOTNET = ["*.csproj", "*.fsproj", "*.vbproj"]


def R(id, eco, match, summary, regen, markers=(), contains=(), forbids=(), parent=None, safety="safe"):
    kind, _, value = match.partition(":")
    return {"id": id, "eco": eco, "kind": kind, "value": value, "markers": list(markers),
            "contains": list(contains), "forbids": list(forbids), "parent": parent, "safety": safety,
            "summary": summary, "regen": regen}


# Most specific first: the first rule that matches a folder wins.
RULES = [
    R("js.node_modules", "javascript", "name:node_modules", "Installed npm / yarn / pnpm / bun dependencies", "npm install · yarn · pnpm install · bun install", JS),
    R("js.next", "javascript", "name:.next", "Next.js build output and cache", "next build / next dev", ["package.json"]),
    R("js.nuxt", "javascript", "name:.nuxt", "Nuxt build directory", "nuxt dev / nuxt build", ["package.json"]),
    R("js.nuxt-output", "javascript", "name:.output", "Nuxt / Nitro production output", "nuxt build", ["nuxt.config.ts", "nuxt.config.js"]),
    R("js.svelte-kit", "javascript", "name:.svelte-kit", "SvelteKit generated files", "vite dev / vite build", ["package.json"]),
    R("js.angular", "javascript", "name:.angular", "Angular CLI build cache", "ng build", ["angular.json"]),
    R("js.turbo", "javascript", "name:.turbo", "Turborepo local cache", "turbo run build", ["package.json", "turbo.json"]),
    R("js.parcel", "javascript", "name:.parcel-cache", "Parcel bundler cache", "parcel build", ["package.json"]),
    R("js.vite", "javascript", "name:.vite", "Vite dependency pre-bundle cache", "vite", ["package.json"]),
    R("js.docusaurus", "javascript", "name:.docusaurus", "Docusaurus generated files", "docusaurus start", ["package.json"]),
    R("js.expo", "javascript", "name:.expo", "Expo development cache", "expo start", ["package.json"]),
    R("js.gatsby-cache", "javascript", "name:.cache", "Gatsby build cache", "gatsby build", ["gatsby-config.js", "gatsby-config.ts", "gatsby-config.mjs"]),
    R("js.astro", "javascript", "name:.astro", "Astro generated types and cache", "astro dev", ["astro.config.mjs", "astro.config.ts", "astro.config.js"]),
    R("js.wrangler", "javascript", "name:.wrangler", "Cloudflare Wrangler local state", "wrangler dev", ["wrangler.toml", "wrangler.json", "wrangler.jsonc"]),
    R("js.coverage", "javascript", "name:coverage", "Test coverage reports", "npm test -- --coverage", ["package.json"]),
    R("js.nyc", "javascript", "name:.nyc_output", "nyc / istanbul coverage data", "nyc npm test", ["package.json"]),
    R("js.storybook", "javascript", "name:storybook-static", "Static Storybook build", "build-storybook", ["package.json"], safety="review"),
    R("js.out", "javascript", "name:out", "Next.js static export", "next build", ["next.config.js", "next.config.mjs", "next.config.ts"], safety="review"),
    R("js.dist", "javascript", "name:dist", "Bundled build output", "npm run build", ["package.json"], safety="review"),
    R("js.build", "javascript", "name:build", "Build output (Create React App, etc.)", "npm run build", ["package.json"], forbids=["build.gradle", "CMakeLists.txt"], safety="review"),

    R("py.pycache", "python", "name:__pycache__", "Compiled Python bytecode", "Recreated automatically"),
    R("py.pytest", "python", "name:.pytest_cache", "pytest cache", "Recreated automatically"),
    R("py.mypy", "python", "name:.mypy_cache", "mypy type-check cache", "Recreated automatically"),
    R("py.ruff", "python", "name:.ruff_cache", "Ruff linter cache", "Recreated automatically"),
    R("py.pytype", "python", "name:.pytype", "pytype cache", "Recreated automatically"),
    R("py.hypothesis", "python", "name:.hypothesis", "Hypothesis example database", "Recreated automatically"),
    R("py.ipynb", "python", "name:.ipynb_checkpoints", "Jupyter autosave checkpoints", "Recreated automatically"),
    R("py.tox", "python", "name:.tox", "tox test environments", "tox", ["tox.ini"] + PYPROJ),
    R("py.nox", "python", "name:.nox", "nox test environments", "nox", ["noxfile.py"]),
    R("py.venv-dot", "python", "name:.venv", "Python virtual environment", "python3 -m venv .venv && pip install -r requirements.txt", contains=["pyvenv.cfg"], safety="review"),
    R("py.venv", "python", "name:venv", "Python virtual environment", "python3 -m venv venv && pip install -r requirements.txt", contains=["pyvenv.cfg"], safety="review"),
    R("py.venv-any", "python", "any:", "Python virtual environment", "python3 -m venv <name> && pip install …", contains=["pyvenv.cfg", "bin"], forbids=["pyproject.toml", "setup.py", ".git", "requirements.txt", "src"], safety="review"),
    R("py.egg-info", "python", "suffix:.egg-info", "setuptools package metadata", "pip install -e ."),
    R("py.build", "python", "name:build", "setuptools build directory", "python3 -m build", PYPROJ, safety="review"),
    R("py.dist", "python", "name:dist", "Built wheels and source distributions", "python3 -m build", PYPROJ, safety="review"),

    R("rust.target", "rust", "name:target", "Cargo build artifacts", "cargo build", ["Cargo.toml"]),

    R("apple.spm", "apple", "name:.build", "Swift Package Manager build folder", "swift build", ["Package.swift"]),
    R("apple.deriveddata", "apple", "name:DerivedData", "Project-local Xcode DerivedData", "Build in Xcode", ["*.xcodeproj", "*.xcworkspace"]),
    R("apple.pods", "apple", "name:Pods", "CocoaPods dependencies", "pod install", ["Podfile"]),
    R("apple.carthage", "apple", "name:Carthage", "Carthage checkouts and builds", "carthage bootstrap", ["Cartfile"]),
    R("apple.build", "apple", "name:build", "Legacy Xcode build folder", "xcodebuild", ["*.xcodeproj"], safety="review"),

    R("jvm.maven", "jvm", "name:target", "Maven build output", "mvn package", ["pom.xml"]),
    R("jvm.sbt", "jvm", "name:target", "sbt / Mill build output", "sbt compile", ["build.sbt", "build.properties", "build.sc"]),
    R("jvm.gradle-build", "jvm", "name:build", "Gradle build output", "gradle build", GRADLE),
    R("jvm.gradle-cache", "jvm", "name:.gradle", "Project Gradle cache", "gradle build", GRADLE + ["gradlew"]),
    R("jvm.kotlin", "jvm", "name:.kotlin", "Kotlin compiler caches", "gradle build", ["build.gradle.kts", "settings.gradle.kts"]),
    R("jvm.bloop", "jvm", "name:.bloop", "Bloop build server data", "Reimport in Metals", ["build.sbt", "build.sc"]),
    R("jvm.metals", "jvm", "name:.metals", "Metals language server cache", "Reimport in Metals", ["build.sbt", "build.sc"]),
    R("jvm.idea-out", "jvm", "name:out", "IntelliJ IDEA build output", "Build ▸ Rebuild Project", ["*.iml"], safety="review"),

    R("android.cxx", "android", "name:.cxx", "Android NDK build cache", "gradle assembleDebug", GRADLE),
    R("android.native", "android", "name:.externalNativeBuild", "Legacy NDK build cache", "gradle assembleDebug", GRADLE),

    R("dotnet.bin", "dotnet", "name:bin", "Compiled .NET output", "dotnet build", DOTNET),
    R("dotnet.obj", "dotnet", "name:obj", "Intermediate .NET build files", "dotnet build", DOTNET),

    R("cpp.clion", "cpp", "prefix:cmake-build-", "CLion CMake build profile", "Reload CMake project", ["CMakeLists.txt"]),
    R("cpp.cmake-tree", "cpp", "any:", "CMake build tree", "cmake -B build && cmake --build build", contains=["CMakeCache.txt", "CMakeFiles"], forbids=["CMakeLists.txt", ".git"]),
    R("cpp.xmake", "cpp", "name:.xmake", "xmake build cache", "xmake", ["xmake.lua"]),
    R("cpp.ccls", "cpp", "name:.ccls-cache", "ccls language server index", "Recreated automatically"),

    R("dart.tool", "dart", "name:.dart_tool", "Dart tool cache", "dart pub get", ["pubspec.yaml"]),
    R("dart.build", "dart", "name:build", "Flutter build output", "flutter build", ["pubspec.yaml"]),

    R("ruby.bundle", "ruby", "name:bundle", "Bundler-installed gems", "bundle install", ["../Gemfile"], parent="vendor"),
    R("ruby.sass", "ruby", "name:.sass-cache", "Sass compiler cache", "Recreated automatically"),

    R("php.vendor", "php", "name:vendor", "Composer dependencies", "composer install", ["composer.json"], contains=["autoload.php"]),

    R("elixir.build", "elixir", "name:_build", "Mix / rebar3 build output", "mix compile", ["mix.exs", "rebar.config"]),
    R("elixir.deps", "elixir", "name:deps", "Mix dependencies", "mix deps.get", ["mix.exs"]),
    R("elixir.ls", "elixir", "name:.elixir_ls", "ElixirLS build cache", "Recreated automatically", ["mix.exs"]),

    R("haskell.stack", "haskell", "name:.stack-work", "Stack build output", "stack build", ["stack.yaml", "package.yaml"]),
    R("haskell.cabal", "haskell", "name:dist-newstyle", "Cabal build output", "cabal build", ["*.cabal", "cabal.project"]),

    R("unity.library", "gamedev", "name:Library", "Unity asset import cache (re-import can take a while)", "Reopen the project in Unity", UNITY),
    R("unity.temp", "gamedev", "name:Temp", "Unity temporary files", "Recreated automatically", UNITY),
    R("unity.obj", "gamedev", "name:obj", "Unity intermediate build files", "Recreated automatically", UNITY),
    R("unity.logs", "gamedev", "name:Logs", "Unity editor logs", "Recreated automatically", UNITY),
    R("unreal.intermediate", "gamedev", "name:Intermediate", "Unreal intermediate build files", "Rebuild in Unreal Editor", ["*.uproject", "*.uplugin"]),
    R("unreal.ddc", "gamedev", "name:DerivedDataCache", "Unreal derived data cache", "Recreated on open", ["*.uproject"]),
    R("unreal.binaries", "gamedev", "name:Binaries", "Unreal compiled binaries", "Rebuild in Unreal Editor", ["*.uproject", "*.uplugin"], safety="review"),
    R("unreal.saved", "gamedev", "name:Saved", "Unreal saved config, logs and autosaves", "Not fully regenerable", ["*.uproject"], safety="caution"),
    R("godot.4", "gamedev", "name:.godot", "Godot 4 import cache", "Reopen in Godot", ["project.godot"]),
    R("godot.3", "gamedev", "name:.import", "Godot 3 import cache", "Reopen in Godot", ["project.godot"]),

    R("infra.terraform", "infrastructure", "name:.terraform", "Terraform providers and modules", "terraform init", ["*.tf"]),
    R("infra.terragrunt", "infrastructure", "name:.terragrunt-cache", "Terragrunt cache", "terragrunt init"),
    R("infra.serverless", "infrastructure", "name:.serverless", "Serverless Framework packages", "serverless package", ["serverless.yml", "serverless.yaml", "serverless.ts"]),
    R("infra.cdk", "infrastructure", "name:cdk.out", "AWS CDK synthesized templates", "cdk synth", ["cdk.json"]),
    R("infra.vagrant", "infrastructure", "name:.vagrant", "Vagrant machine state (removing it orphans existing VMs)", "vagrant up", ["Vagrantfile"], safety="caution"),
    R("infra.zig-cache", "infrastructure", "name:.zig-cache", "Zig build cache", "zig build", ["build.zig"]),
    R("infra.zig-cache-old", "infrastructure", "name:zig-cache", "Zig build cache", "zig build", ["build.zig"]),
    R("infra.zig-out", "infrastructure", "name:zig-out", "Zig install output", "zig build", ["build.zig"]),
    R("infra.elm", "infrastructure", "name:elm-stuff", "Elm build artifacts", "elm make", ["elm.json"]),

    R("web.jekyll", "web", "name:_site", "Jekyll generated site", "jekyll build", ["_config.yml", "_config.toml"]),
    R("web.jekyll-cache", "web", "name:.jekyll-cache", "Jekyll cache", "Recreated automatically"),
    R("web.hugo-public", "web", "name:public", "Hugo generated site", "hugo", ["hugo.toml", "hugo.yaml", "hugo.json"], safety="review"),
    R("web.hugo-resources", "web", "name:resources", "Hugo processed assets", "hugo", ["hugo.toml", "hugo.yaml", "hugo.json"], contains=["_gen"], safety="review"),
    R("web.mkdocs", "web", "name:site", "MkDocs build output", "mkdocs build", ["mkdocs.yml", "mkdocs.yaml"]),
    R("web.sphinx", "web", "name:_build", "Sphinx documentation build", "make html", ["conf.py"]),
]
RULE_BY_ID = {r["id"]: r for r in RULES}
RULES_BY_NAME = {}
PATTERN_RULES, ANY_RULES = [], []
for _r in RULES:
    if _r["kind"] == "name":
        RULES_BY_NAME.setdefault(_r["value"], []).append(_r)
    elif _r["kind"] == "any":
        ANY_RULES.append(_r)
    else:
        PATTERN_RULES.append(_r)
ARTIFACT_NAMES = set(RULES_BY_NAME)

# Never searched for project folders (sizes are still counted).
NEVER_DESCEND = {"node_modules", "site-packages", "dist-packages", "__pycache__", ".git"}
NO_MATCH_UNDER = [
    ".cache", ".local", ".config", "snap", ".var", "Android", ".android", ".gradle", ".m2", ".cargo",
    ".rustup", "go/pkg", ".npm", ".bun", ".nvm", ".pyenv", ".conda", "miniconda3", "anaconda3",
    "miniforge3", ".ollama", ".vscode", ".vscode-server", ".cursor", ".cursor-server",
]


def name_matches(rule, name):
    k, v = rule["kind"], rule["value"]
    if k == "name":
        return name == v
    if k == "suffix":
        return len(name) > len(v) and name.endswith(v)
    if k == "prefix":
        return len(name) > len(v) and name.startswith(v)
    return False


def rule_satisfied(rule, dir_path, parent_path, siblings):
    if rule["parent"] and os.path.basename(parent_path) != rule["parent"]:
        return False
    if rule["markers"]:
        found = False
        for m in rule["markers"]:
            if m.startswith("*"):
                found = any(s.endswith(m[1:]) for s in siblings)
            elif "/" in m:
                found = os.path.lexists(os.path.join(parent_path, m))
            else:
                found = m in siblings
            if found:
                break
        if not found:
            return False
    for c in rule["contains"]:
        if not os.path.lexists(os.path.join(dir_path, c)):
            return False
    for c in rule["forbids"]:
        if os.path.lexists(os.path.join(dir_path, c)):
            return False
    return True


def rule_for_child(name, path, parent, siblings):
    cands = list(RULES_BY_NAME.get(name, ()))
    cands += [r for r in PATTERN_RULES if name_matches(r, name)]
    for r in cands:
        if rule_satisfied(r, path, parent, siblings):
            # A folder with its own .git is a real project, never build output.
            return None if os.path.lexists(os.path.join(path, ".git")) else r
    return None


def rule_self_identified(entries):
    for r in ANY_RULES:
        if all(c in entries for c in r["contains"]) and not any(f in entries for f in r["forbids"]):
            return r
    return None


def revalidate_project(path, rule):
    """Re-checks a project folder right before removal. A reason to skip it, or None."""
    if rule is None:
        return "No rule matches this folder any more."
    try:
        st = os.lstat(path)
    except OSError:
        return "It no longer exists."
    if not stat.S_ISDIR(st.st_mode):
        return "It's no longer a folder."
    try:
        names = set(os.listdir(path))
    except OSError:
        return "The folder can't be read."
    if ".git" in names:
        return "It contains a git repository."
    if rule["kind"] == "any":
        ok = all(c in names for c in rule["contains"]) and not any(f in names for f in rule["forbids"])
        return None if ok else "It no longer looks like a %s." % rule["summary"].lower()
    parent = os.path.dirname(path)
    if not name_matches(rule, os.path.basename(path)):
        return "Its name changed."
    try:
        siblings = set(os.listdir(parent))
    except OSError:
        siblings = set()
    if not rule_satisfied(rule, path, parent, siblings):
        return "The project file next to it is gone, so it was skipped for safety."
    return None


# ---------------------------------------------------------------------------------------
# caches, AI model stores and system junk on Linux

def C(id, group, title, detail, paths, scope="folder", safety="safe", selected=True, restore=""):
    return {"id": id, "group": group, "title": title, "detail": detail, "paths": paths, "scope": scope,
            "safety": safety, "selected": selected, "restore": restore}


CACHES = [
    C("pm.npm", "Package managers", "npm cache", "Downloaded package tarballs.", ["~/.npm/_cacache"], restore="npm downloads them again"),
    C("pm.yarn", "Package managers", "Yarn cache", "Yarn classic and Berry package caches.", ["~/.cache/yarn", "~/.yarn/berry/cache"]),
    C("pm.pnpm", "Package managers", "pnpm store", "Content-addressable store. Existing node_modules keep working (their files are hard links); new installs download again.", ["~/.local/share/pnpm/store", "~/.pnpm-store"], safety="review", selected=False),
    C("pm.bun", "Package managers", "Bun cache", "Bun's global install cache.", ["~/.bun/install/cache"]),
    C("pm.pip", "Package managers", "pip cache", "Downloaded wheels and HTTP cache.", ["~/.cache/pip"]),
    C("pm.uv", "Package managers", "uv cache", "uv's package cache. Virtualenvs made by uv share most of its files as hard links, so deleting it frees far less than its size.", ["~/.cache/uv"]),
    C("pm.poetry", "Package managers", "Poetry cache", "Poetry artifacts and virtualenv cache.", ["~/.cache/pypoetry"], safety="review", selected=False),
    C("pm.pipenv", "Package managers", "Pipenv cache", "Pipenv's download cache.", ["~/.cache/pipenv"]),
    C("pm.conda", "Package managers", "Conda package cache", "Downloaded conda packages.", ["~/miniconda3/pkgs", "~/anaconda3/pkgs", "~/miniforge3/pkgs", "~/.conda/pkgs"], scope="contents", safety="review", selected=False),
    C("pm.cargo", "Package managers", "Cargo registry", "Downloaded crates and git checkouts.", ["~/.cargo/registry/cache", "~/.cargo/registry/src", "~/.cargo/git/checkouts"]),
    C("pm.gobuild", "Package managers", "Go build cache", "Compiled package cache (go clean -cache).", ["~/.cache/go-build"]),
    C("pm.gomod", "Package managers", "Go module cache", "Downloaded modules, fetched again on the next build.", ["~/go/pkg/mod"], safety="review", selected=False),
    C("pm.gradle", "Package managers", "Gradle caches", "Downloaded dependencies, build cache and wrapper distributions.", ["~/.gradle/caches", "~/.gradle/wrapper/dists", "~/.gradle/daemon", "~/.gradle/native"]),
    C("pm.maven", "Package managers", "Maven repository", "Local Maven repository. Everything is downloaded again on the next build.", ["~/.m2/repository"], safety="review", selected=False),
    C("pm.ivy", "Package managers", "Ivy / Coursier caches", "sbt and Scala dependency caches.", ["~/.ivy2/cache", "~/.cache/coursier"], safety="review", selected=False),
    C("pm.composer", "Package managers", "Composer cache", "PHP package cache.", ["~/.cache/composer", "~/.composer/cache"]),
    C("pm.bundler", "Package managers", "Bundler cache", "Ruby gem download cache.", ["~/.bundle/cache"]),
    C("pm.pub", "Package managers", "Dart pub cache", "Flutter and Dart packages. `flutter pub get` restores them.", ["~/.pub-cache"], safety="review", selected=False),
    C("pm.nuget", "Package managers", "NuGet packages", ".NET package cache.", ["~/.nuget/packages"], safety="review", selected=False),
    C("pm.deno", "Package managers", "Deno cache", "Remote modules and compiled code.", ["~/.cache/deno"]),
    C("pm.nodegyp", "Build tools", "node-gyp headers", "Node.js headers for native modules.", ["~/.cache/node-gyp"]),
    C("pm.electron", "Build tools", "Electron downloads", "Electron and electron-builder binaries.", ["~/.cache/electron", "~/.cache/electron-builder"]),
    C("pm.android", "Build tools", "Android build cache", "Android Gradle plugin caches.", ["~/.android/cache", "~/.android/build-cache"]),
    C("pm.precommit", "Build tools", "pre-commit environments", "Hook environments, rebuilt on the next commit.", ["~/.cache/pre-commit"]),
    C("pm.ccache", "Build tools", "ccache / sccache", "C and Rust compiler caches.", ["~/.cache/ccache", "~/.ccache", "~/.cache/sccache"]),
    C("pm.bazel", "Build tools", "Bazel cache", "Bazel's output base and repository cache.", ["~/.cache/bazel"], safety="review", selected=False),
    C("pm.typescript", "Build tools", "TypeScript type cache", "Editor-downloaded type definitions.", ["~/.cache/typescript"]),
    C("pm.cpptools", "Build tools", "VS Code C/C++ index", "IntelliSense database, rebuilt on open.", ["~/.cache/vscode-cpptools"]),
    C("pm.jetbrains", "Build tools", "JetBrains caches", "IDE indexes and caches, rebuilt when a project opens.", ["~/.cache/JetBrains"], safety="review", selected=False),
    C("pm.playwright", "Test browsers", "Playwright browsers", "Browser builds for end-to-end tests. `npx playwright install` restores them.", ["~/.cache/ms-playwright"], safety="review", selected=False),
    C("pm.puppeteer", "Test browsers", "Puppeteer browsers", "Chrome builds downloaded by Puppeteer.", ["~/.cache/puppeteer"], safety="review", selected=False),
    C("br.brave", "Browsers", "Brave cache", "Web cache. Close the browser first.", ["~/.cache/BraveSoftware"], safety="review", selected=False),
    C("br.chrome", "Browsers", "Chrome cache", "Web cache. Close the browser first.", ["~/.cache/google-chrome", "~/.cache/chromium"], safety="review", selected=False),
    C("br.firefox", "Browsers", "Firefox cache", "Web cache. Close the browser first.", ["~/.cache/mozilla"], safety="review", selected=False),
]

MODEL_DIRS = [
    C("ml.torch", "Model caches", "PyTorch hub", "Downloaded model checkpoints.", ["~/.cache/torch"], safety="review", selected=False),
    C("ml.whisper", "Model caches", "Whisper models", "OpenAI Whisper checkpoints.", ["~/.cache/whisper"], safety="review", selected=False),
    C("ml.clip", "Model caches", "CLIP models", "OpenAI CLIP checkpoints.", ["~/.cache/clip"], safety="review", selected=False),
    C("ml.st", "Model caches", "sentence-transformers", "Older sentence-transformers downloads.", ["~/.cache/torch/sentence_transformers", "~/.cache/sentence_transformers"], safety="review", selected=False),
    C("ml.llamacpp", "Model caches", "llama.cpp downloads", "Models fetched with llama.cpp's -hf.", ["~/.cache/llama.cpp"], safety="review", selected=False),
    C("ml.vllm", "Model caches", "vLLM cache", "Compiled kernels and model cache.", ["~/.cache/vllm"], safety="review", selected=False),
    C("ml.gpt4all", "Model caches", "GPT4All models", "Downloaded models.", ["~/.local/share/nomic.ai/GPT4All"], safety="review", selected=False),
]

SYSTEM = [
    C("sys.thumbs", "System", "Thumbnails", "Picture previews, made again when needed.", ["~/.cache/thumbnails"]),
    C("sys.trash", "System", "Desktop Trash", "Files you moved to the Trash. Emptying it is permanent.", ["~/.local/share/Trash/files", "~/.local/share/Trash/info", "~/.local/share/Trash/expunged"], scope="contents", safety="review", selected=False),
    C("sys.tracker", "System", "GNOME search index", "Tracker's file index, rebuilt in the background.", ["~/.cache/tracker3"], safety="review", selected=False),
    C("sys.coredumps", "System", "Crash dumps", "Core files left by crashed programs.", ["~/.local/share/apport/coredump"], scope="contents"),
]

MODEL_EXT = (".gguf", ".ggml", ".safetensors", ".ckpt", ".pt", ".pth", ".onnx", ".pb", ".tflite", ".mlmodel", ".h5", ".keras", ".npz")
VIDEO_EXT = (".mp4", ".mkv", ".mov", ".avi", ".webm", ".m4v", ".ts", ".wmv", ".flv")
ARCHIVE_EXT = (".zip", ".tar", ".gz", ".tgz", ".xz", ".zst", ".7z", ".rar", ".bz2", ".tbz2", ".txz")
IMAGE_EXT = (".iso", ".img", ".qcow2", ".vdi", ".vmdk", ".vhd", ".vhdx", ".dmg", ".raw")
PACKAGE_EXT = (".deb", ".rpm", ".apk", ".aab", ".appimage", ".snap", ".flatpak", ".whl", ".jar")


def file_kind(name):
    n = name.lower()
    for kind, exts in (("model", MODEL_EXT), ("video", VIDEO_EXT), ("archive", ARCHIVE_EXT),
                       ("disk image", IMAGE_EXT), ("package", PACKAGE_EXT)):
        if n.endswith(exts):
            return kind
    if n.endswith(".bin") and ("ggml" in n or "model" in n):
        return "model"
    if n.endswith((".log", ".jsonl")):
        return "log"
    if n.endswith((".sqlite", ".db", ".sqlite3")):
        return "database"
    return "file"


# ---------------------------------------------------------------------------------------
# what is in use right now: processes, services, cron, containers

class Usage:
    """Paths that something on the host is using, with who uses them."""

    def __init__(self, docker_ok):
        self.paths = {}       # path -> who
        self.mounts = []      # (source, who, rw)
        self._collect_procs()
        self._collect_units()
        self._collect_cron()
        if docker_ok:
            self._collect_docker()
        self.sorted = sorted(self.paths)

    def _add(self, path, who):
        if path and path.startswith("/") and path not in self.paths:
            self.paths[path] = who

    def _collect_procs(self):
        me = os.getuid()
        mine = os.getpid()
        for pid in os.listdir("/proc"):
            if not pid.isdigit() or int(pid) == mine:
                continue
            base = "/proc/" + pid
            try:
                if os.stat(base).st_uid != me:
                    continue
                with open(base + "/comm") as f:
                    comm = f.read().strip()
            except OSError:
                continue
            who = "%s (pid %s)" % (comm, pid)
            for link in ("exe", "cwd"):
                try:
                    self._add(os.readlink(base + "/" + link).replace(" (deleted)", ""), who)
                except OSError:
                    pass
            try:
                with open(base + "/maps") as f:
                    for line in f:
                        i = line.find("/")
                        if i > 0:
                            self._add(line[i:].rstrip("\n").replace(" (deleted)", ""), who)
            except OSError:
                pass
            try:
                for fd in os.listdir(base + "/fd"):
                    try:
                        self._add(os.readlink(base + "/fd/" + fd), who)
                    except OSError:
                        pass
            except OSError:
                pass

    def _unit_paths(self, text):
        text = text.replace("%h", HOME).replace("~/", HOME + "/")
        for m in re.finditer(r"(/[^\s\"';:=,]+)", text):
            p = m.group(1).rstrip("/")
            if p.startswith(("/usr", "/bin", "/sbin", "/lib", "/etc", "/dev", "/proc", "/sys", "/run", "/tmp")):
                continue
            yield p

    def _collect_units(self):
        dirs = [os.path.join(HOME, ".config/systemd/user"), "/etc/systemd/system", "/etc/systemd/user"]
        for d in dirs:
            try:
                names = os.listdir(d)
            except OSError:
                continue
            for n in names:
                if not n.endswith((".service", ".timer", ".path", ".socket", ".mount")):
                    continue
                try:
                    with open(os.path.join(d, n)) as f:
                        text = f.read(65536)
                except OSError:
                    continue
                for p in self._unit_paths(text):
                    self._add(p, "service %s" % n)

    def _collect_cron(self):
        if not which("crontab"):
            return
        rc, out, _ = run(["crontab", "-l"], timeout=5)
        if rc == 0:
            for p in self._unit_paths("\n".join(l for l in out.splitlines() if not l.lstrip().startswith("#"))):
                self._add(p, "cron")

    def _collect_docker(self):
        rc, out, _ = run(["docker", "ps", "-aq"], timeout=10)
        ids = out.split()
        if rc != 0 or not ids:
            return
        fmt = "{{.Name}}\t{{range .Mounts}}{{if eq .Type \"bind\"}}{{.Source}}|{{.RW}};{{end}}{{end}}"
        rc, out, _ = run(["docker", "inspect", "--format", fmt] + ids, timeout=20)
        for line in out.splitlines():
            name, _, mounts = line.partition("\t")
            for m in mounts.split(";"):
                src, _, rw = m.partition("|")
                if src.startswith("/"):
                    self.mounts.append((os.path.normpath(src), "container %s" % name.lstrip("/"), rw == "true"))

    def who(self, path):
        """Who uses `path` (or anything inside it), or None."""
        if path in self.paths:
            return self.paths[path]
        prefix = path.rstrip("/") + "/"
        i = bisect.bisect_left(self.sorted, prefix)
        if i < len(self.sorted) and self.sorted[i].startswith(prefix):
            return self.paths[self.sorted[i]]
        for src, who, rw in self.mounts:
            if inside(src, path):
                return who
            if rw and inside(path, src) and src not in (HOME, "/") and not inside(HOME, src):
                return who
        return None


# ---------------------------------------------------------------------------------------
# jobs: one at a time, in the background, with progress in job.json

class Job:
    def __init__(self, data):
        self.data = data
        self.cancelled = False
        self._last = 0.0

    def update(self, force=False, **kw):
        self.data.update(kw)
        t = time.time()
        if force or t - self._last >= 1.0:
            self.data["updated"] = now()
            write_json(JOB, self.data)
            self._last = t
        if self.cancelled:
            raise Cancelled()


def current_job():
    job = read_json(JOB, {}) or {}
    if job.get("state") == "running" and not alive(job.get("pid")):
        job["state"] = "failed"
        job["error"] = "The job stopped unexpectedly."
        job["updated"] = now()
        write_json(JOB, job)
    return job


def start_job(kind, request):
    ensure_dir(STATE)
    if not os.path.exists(SCRIPT):
        raise Fail("The client didn't install storage.py first (see docs/STORAGE.md).")
    with open(LOCK, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        job = current_job()
        if job.get("state") == "running":
            raise Fail("A %s is already running." % job.get("op", "job"))
        jid = "%d-%s" % (now(), os.urandom(3).hex())
        req_path = os.path.join(STATE, "request.json")
        write_json(req_path, request)
        data = {"v": VERSION, "id": jid, "op": kind, "state": "running", "pid": os.getpid(), "started": now(),
                "updated": now(), "phase": "starting", "progress": 0.0}
        write_json(JOB, data)
        log = open(os.path.join(STATE, "worker.log"), "w")
        cmd = [sys.executable, "-I", SCRIPT, "--worker", jid]
        if which("ionice"):
            cmd = ["ionice", "-c", "3"] + cmd
        p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True,
                             close_fds=True, env=dict(os.environ, HOSTDECK_STORAGE=""))
        cur = read_json(JOB, {}) or {}
        if cur.get("id") == jid and cur.get("pid") == os.getpid():
            cur["pid"] = p.pid
            write_json(JOB, cur)
            data = cur
        else:
            data["pid"] = p.pid
        return data


def worker(jid):
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    try:
        os.nice(10)
    except OSError:
        pass
    request = read_json(os.path.join(STATE, "request.json"), {}) or {}
    job = Job(read_json(JOB, {}) or {})
    if job.data.get("id") != jid:
        job.data = {"v": VERSION, "id": jid, "op": request.get("op"), "started": now()}
    job.data.update({"state": "running", "pid": os.getpid()})

    def on_term(_sig, _frm):
        job.cancelled = True

    signal.signal(signal.SIGTERM, on_term)
    try:
        auto_purge(job)
        op = request.get("op")
        if op == "scan":
            summary = do_scan(request, job)
        elif op == "clean":
            summary = do_clean(request, job)
        elif op == "purge":
            summary = do_purge(request.get("ids"), job)
        else:
            raise Fail("Unknown job %r." % op)
        job.data.update(state="done", progress=1.0, phase="done", result=summary)
    except Cancelled:
        job.data.update(state="cancelled", phase="cancelled")
    except Fail as e:
        job.data.update(state="failed", error=str(e))
    except Exception as e:  # report, don't hide
        import traceback
        traceback.print_exc()
        job.data.update(state="failed", error="%s: %s" % (type(e).__name__, e))
    job.cancelled = False
    job.update(force=True, finished=now())


# ---------------------------------------------------------------------------------------
# disks and sudo-only hints

REAL_FS = {"ext2", "ext3", "ext4", "xfs", "btrfs", "zfs", "f2fs", "vfat", "exfat", "ntfs", "ntfs3",
           "fuseblk", "jfs", "reiserfs", "bcachefs", "nfs", "nfs4", "cifs", "smb3"}


def disks():
    seen, out = set(), []
    try:
        with open("/proc/self/mounts") as f:
            lines = f.read().splitlines()
    except OSError:
        lines = []
    for line in lines:
        parts = line.split()
        if len(parts) < 4:
            continue
        dev, mnt, fs = parts[0], parts[1].replace("\\040", " "), parts[2]
        if fs not in REAL_FS or mnt.startswith(("/snap", "/var/snap", "/boot/efi", "/run", "/proc", "/sys")):
            continue
        try:
            sv = os.statvfs(mnt)
        except OSError:
            continue
        size = sv.f_blocks * sv.f_frsize
        if size < 1 << 30 or dev in seen:
            continue
        seen.add(dev)
        free = sv.f_bavail * sv.f_frsize
        out.append({"mount": mnt, "device": dev, "fs": fs, "size": size, "free": free,
                    "used": size - sv.f_bfree * sv.f_frsize, "readonly": "ro" in parts[3].split(",")})
    home_mount = max((d for d in out if inside(HOME, d["mount"])), key=lambda d: len(d["mount"]), default=None)
    for d in out:
        d["home"] = d is home_mount
    return out


def du(path, timeout=20):
    rc, out, _ = run(["du", "-sxk", path], timeout=timeout)
    try:
        return int(out.split()[0]) * 1024 if rc in (0, 1) and out else None
    except (ValueError, IndexError):
        return None


def hints():
    """Space only root can free: reported with the command, never run."""
    out = []
    if os.path.isdir("/var/cache/apt/archives") and which("apt-get"):
        s = du("/var/cache/apt/archives")
        if s and s > 50 * MB:
            out.append({"id": "hint.apt", "title": "APT package downloads", "size": s, "command": "sudo apt-get clean",
                        "detail": "Installed packages' .deb files. Safe to remove."})
    if which("journalctl"):
        rc, o, e = run(["journalctl", "--disk-usage"], timeout=10)
        m = re.search(r"take up ([\d.]+)([KMGT])", o + e)
        if m:
            s = int(float(m.group(1)) * {"K": 1 << 10, "M": 1 << 20, "G": 1 << 30, "T": 1 << 40}[m.group(2)])
            if s > 500 * MB:
                out.append({"id": "hint.journal", "title": "System journal", "size": s,
                            "command": "sudo journalctl --vacuum-size=500M",
                            "detail": "Old system logs. The command keeps the newest 500 MB."})
    if which("snap"):
        rc, o, _ = run(["snap", "list", "--all"], timeout=15)
        old = []
        for line in o.splitlines()[1:]:
            f = line.split()
            if len(f) >= 3 and "disabled" in line:
                old.append((f[0], f[2]))
        if old:
            size = 0
            for name, rev in old:
                try:
                    size += os.stat("/var/lib/snapd/snaps/%s_%s.snap" % (name, rev)).st_size
                except OSError:
                    pass
            cmd = "; ".join("sudo snap remove %s --revision=%s" % (n, r) for n, r in old)
            out.append({"id": "hint.snap", "title": "Old snap versions", "size": size or None, "command": cmd,
                        "detail": "%d disabled snap revision%s kept after updates." % (len(old), "" if len(old) == 1 else "s")})
    if os.path.isdir("/var/lib/systemd/coredump"):
        s = du("/var/lib/systemd/coredump")
        if s and s > 100 * MB:
            out.append({"id": "hint.coredump", "title": "System crash dumps", "size": s,
                        "command": "sudo rm -f /var/lib/systemd/coredump/*", "detail": "Core dumps of crashed programs."})
    return out


# ---------------------------------------------------------------------------------------
# the scan: one pass over every root, then Docker, Ollama and the checks


class Stats(object):
    __slots__ = ("size", "linked", "files", "mtime", "atime")

    def __init__(self):
        self.size = self.linked = self.files = 0
        self.mtime = self.atime = 0

    def add(self, o):
        self.size += o.size
        self.linked += o.linked
        self.files += o.files
        if o.mtime > self.mtime:
            self.mtime = o.mtime
        if o.atime > self.atime:
            self.atime = o.atime


class Walker:
    MAP_DEPTH = 5

    def __init__(self, settings, job, tracked, covered, est_total):
        self.job = job
        self.exclude = set(expand(p) for p in settings["exclude"])
        self.large_min = int(settings["large_mb"]) * MB
        self.model_min = int(settings["model_mb"]) * MB
        self.file_min = min(self.large_min, self.model_min)
        self.tracked = tracked        # paths whose totals we want (caches, model stores)
        self.covered = covered        # paths whose files aren't listed as large/model files
        self.no_match = set(os.path.join(HOME, p) for p in NO_MATCH_UNDER) | set(covered)
        self.stats = {}               # tracked path -> Stats
        self.hits = []                # project folder hits
        self.hf = []                  # Hugging Face repos found anywhere
        self.files = []               # large or model files
        self.unreadable = []
        self.seen_links = set()
        self.dirs = self.nfiles = self.bytes = 0
        self.est_total = est_total
        self.top = ""

    def progress(self):
        p = min(0.99, self.bytes / self.est_total) if self.est_total else 0.0
        self.job.update(phase="walk", progress=round(0.05 + 0.8 * p, 3), dirs=self.dirs, files=self.nfiles,
                        bytes=self.bytes, current=abbreviate(self.top))

    def walk(self, root):
        try:
            st = os.lstat(root)
        except OSError:
            return None, None, None
        self.dev = st.st_dev
        return self._dir(root, 0, True, None, False, None)

    def _dir(self, path, depth, match_ok, repo, covered, hit):
        """Returns (dedup Stats, map node or None). Stats count hard-linked files once
        (for totals); items get their own non-deduplicated Stats in self.stats."""
        self.dirs += 1
        if self.dirs % 2000 == 0:
            self.progress()
        if depth == 1:
            self.top = path
        try:
            entries = list(os.scandir(path))
        except OSError as e:
            if len(self.unreadable) < 50:
                self.unreadable.append({"path": abbreviate(path), "error": e.strerror or str(e)})
            return Stats(), Stats(), None
        names = set(e.name for e in entries)
        mine = Stats()        # dedup, for totals and the map
        own = Stats()         # every byte, for items
        track = path in self.tracked or hit == path
        here_repo = path if ".git" in names else repo
        covered = covered or path in self.covered

        # A folder identified by its own contents (a virtualenv, a CMake build tree).
        if match_ok and depth > 0 and hit is None:
            r = rule_self_identified(names)
            if r:
                hit = path
                track = True
                self.hits.append({"path": path, "rule": r["id"], "project": repo or os.path.dirname(path),
                                  "repo": repo})
                match_ok = False

        # Hugging Face cache repos, wherever the cache lives (apps often keep their own).
        base = os.path.basename(path)
        if hit is None and (base.startswith("models--") or base.startswith("datasets--")) and ("blobs" in names or "snapshots" in names):
            self.hf.append(path)
            self.tracked.add(path)
            track = covered = True

        node_children = [] if depth < self.MAP_DEPTH else None
        for e in entries:
            try:
                st = e.stat(follow_symlinks=False)
            except OSError:
                continue
            mode = st.st_mode
            if stat.S_ISDIR(mode):
                child = e.path
                if child in self.exclude or st.st_dev != self.dev:
                    continue
                child_hit, child_match = hit, match_ok
                if match_ok and hit is None and not covered:
                    r = rule_for_child(e.name, child, path, names)
                    if r:
                        child_hit = child
                        child_match = False
                        self.hits.append({"path": child, "rule": r["id"], "project": here_repo or path,
                                          "repo": here_repo})
                if child_match and (e.name.startswith(".") or e.name in NEVER_DESCEND or child in self.no_match):
                    child_match = False
                if child_hit == child:
                    self.tracked.add(child)
                sub, sub_own, node = self._dir(child, depth + 1, child_match, here_repo, covered, child_hit)
                mine.add(sub)
                own.add(sub_own)
                if node_children is not None and node is not None:
                    node_children.append(node)
            else:
                b = blocks(st)
                self.nfiles += 1
                own.files += 1
                own.size += b
                if st.st_mtime > own.mtime:
                    own.mtime = st.st_mtime
                if st.st_atime > own.atime:
                    own.atime = st.st_atime
                if st.st_nlink > 1 and not stat.S_ISLNK(mode):
                    own.linked += b
                    key = (st.st_dev, st.st_ino)
                    if key in self.seen_links:
                        continue
                    self.seen_links.add(key)
                mine.files += 1
                mine.size += b
                self.bytes += b
                if mine.mtime < st.st_mtime:
                    mine.mtime = st.st_mtime
                if b >= self.file_min and not covered and hit is None and stat.S_ISREG(mode):
                    kind = file_kind(e.name)
                    if (kind == "model" and b >= self.model_min) or b >= self.large_min:
                        self.files.append({"path": e.path, "size": b, "mtime": int(st.st_mtime),
                                           "atime": int(st.st_atime), "kind": kind, "nlink": st.st_nlink})
        if track:
            self.stats[path] = own
        node = None
        if depth <= self.MAP_DEPTH:
            node = {"n": os.path.basename(path) or path, "s": mine.size}
            if node_children:
                node["c"] = node_children
        return mine, own, node


def prune_map(node, total, depth=0):
    """Keeps the parts of the map worth drawing: children above 0.1% of the total (and 10 MB),
    at most 40 per folder, the rest folded into one "(other)" entry."""
    kids = node.get("c")
    if not kids:
        node.pop("c", None)
        return node
    floor = max(total * 0.001, 10 * MB)
    kids.sort(key=lambda k: -k["s"])
    keep = [k for k in kids[:40] if k["s"] >= floor]
    rest = node["s"] - sum(k["s"] for k in keep)
    for k in keep:
        prune_map(k, total, depth + 1)
    if keep and rest > floor:
        keep.append({"n": "(other)", "s": rest, "other": True})
    if keep:
        node["c"] = keep
    else:
        node.pop("c", None)
    return node


def project_activity(project):
    """Newest change among a project's own top-level entries and git metadata, ignoring its
    build and dependency folders (an `npm install` isn't real activity)."""
    newest = 0
    try:
        names = os.listdir(project)
    except OSError:
        return None
    for n in names:
        if n in ARTIFACT_NAMES:
            continue
        try:
            newest = max(newest, os.lstat(os.path.join(project, n)).st_mtime)
        except OSError:
            pass
    for g in (".git/index", ".git/HEAD", ".git/FETCH_HEAD", ".git/logs/HEAD"):
        try:
            newest = max(newest, os.lstat(os.path.join(project, g)).st_mtime)
        except OSError:
            pass
    return int(newest) if newest else None


def git_tracked(hits):
    """Marks hits whose folder holds files tracked by git (removing them shows as changes)."""
    if not which("git"):
        return
    by_repo = {}
    for h in hits:
        if h.get("repo"):
            by_repo.setdefault(h["repo"], []).append(h)
    for repo, hs in by_repo.items():
        rels = [os.path.relpath(h["path"], repo) for h in hs]
        tracked = set()
        for i in range(0, len(rels), 200):
            rc, out, _ = run(["git", "-C", repo, "ls-files", "-z", "--"] + rels[i:i + 200], timeout=30)
            if rc == 0:
                tracked.update(p for p in out.split("\0") if p)
        if not tracked:
            continue
        for h, rel in zip(hs, rels):
            pre = rel.rstrip("/") + "/"
            if any(t == rel or t.startswith(pre) for t in tracked):
                h["git_tracked"] = True


def ollama_store():
    """Where Ollama keeps its models: the running server's OLLAMA_MODELS, or the defaults."""
    if os.environ.get("HOSTDECK_OLLAMA_MODELS"):   # tests pin this to a fake store
        p = os.environ["HOSTDECK_OLLAMA_MODELS"]
        return os.path.realpath(p) if os.path.isdir(os.path.join(p, "manifests")) else None
    cands = []
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open("/proc/%s/comm" % pid) as f:
                if f.read().strip() != "ollama":
                    continue
            with open("/proc/%s/environ" % pid, "rb") as f:
                for kv in f.read().split(b"\0"):
                    if kv.startswith(b"OLLAMA_MODELS="):
                        cands.append(kv.split(b"=", 1)[1].decode())
        except OSError:
            continue
    if os.environ.get("OLLAMA_MODELS"):
        cands.append(os.environ["OLLAMA_MODELS"])
    cands += [os.path.join(HOME, ".ollama/models"), "/usr/share/ollama/.ollama/models", "/var/lib/ollama/.ollama/models"]
    for c in cands:
        if os.path.isdir(os.path.join(c, "manifests")):
            return os.path.realpath(c)
    return None


def ollama_models(store):
    """Each model with its manifest, its blobs and the bytes only it uses."""
    mroot = os.path.join(store, "manifests")
    models, refs = [], {}
    for dirpath, _dirs, files in os.walk(mroot):
        for fn in files:
            mp = os.path.join(dirpath, fn)
            rel = os.path.relpath(mp, mroot).split(os.sep)
            if len(rel) < 4:
                continue
            host, ns, model, tag = rel[0], rel[1], "/".join(rel[2:-1]), rel[-1]
            name = "%s:%s" % (model, tag) if (host == "registry.ollama.ai" and ns == "library") else \
                "%s/%s/%s:%s" % (host, ns, model, tag) if host != "registry.ollama.ai" else "%s/%s:%s" % (ns, model, tag)
            m = read_json(mp)
            if not isinstance(m, dict):
                continue
            digests = [l.get("digest") for l in (m.get("layers") or []) + [m.get("config") or {}] if l.get("digest")]
            blobs = [os.path.join(store, "blobs", d.replace(":", "-")) for d in digests]
            models.append({"name": name, "manifest": mp, "blobs": blobs})
            for b in blobs:
                refs[b] = refs.get(b, 0) + 1
    for m in models:
        size = unique = 0
        atime = 0
        for b in m["blobs"]:
            try:
                st = os.stat(b)
            except OSError:
                continue
            size += blocks(st)
            atime = max(atime, int(st.st_atime))
            if refs.get(b) == 1:
                unique += blocks(st)
        m["unique_blobs"] = [b for b in m["blobs"] if refs.get(b) == 1]
        m.update(size=size, unique=unique, atime=atime)
    return models


def http_json(url, timeout=3):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return json.loads(r.read().decode())
    except Exception:
        return None


def model_references(docker_ok):
    """Text where apps name the models they use: containers' environment, compose .env
    files and user services. Used to say "used by" next to an Ollama model."""
    texts = []
    if docker_ok:
        rc, out, _ = run(["docker", "ps", "-aq"], timeout=10)
        ids = out.split()
        if ids:
            rc, out, _ = run(["docker", "inspect", "--format",
                              "{{.Name}}\t{{json .Config.Env}}\t{{index .Config.Labels \"com.docker.compose.project.working_dir\"}}"
                              "\t{{index .Config.Labels \"com.docker.compose.project\"}}"]
                             + ids, timeout=20)
            seen_dirs = set()
            for line in out.splitlines():
                parts = line.split("\t") + ["", "", ""]
                who = ("app " + parts[3]) if parts[3] else ("container " + parts[0].lstrip("/"))
                texts.append((who, parts[1]))
                if parts[2] and parts[2] not in seen_dirs:
                    seen_dirs.add(parts[2])
                    for envf in (".env", "docker-compose.yml", "compose.yaml", "docker-compose.override.yml"):
                        try:
                            with open(os.path.join(parts[2], envf)) as f:
                                texts.append((who, f.read(65536)))
                        except OSError:
                            pass
    ud = os.path.join(HOME, ".config/systemd/user")
    try:
        for n in os.listdir(ud):
            try:
                with open(os.path.join(ud, n)) as f:
                    texts.append(("service " + n, f.read(65536)))
            except OSError:
                pass
    except OSError:
        pass
    return texts


def docker_section(items):
    """Docker images, build cache and stopped containers, cleaned only with docker's own
    commands. Volumes are listed, never offered."""
    rc, out, _ = run(["docker", "system", "df", "--format", "{{json .}}"], timeout=30)
    summary = {}
    for line in out.splitlines():
        try:
            d = json.loads(line)
            summary[d.get("Type")] = d
        except ValueError:
            pass

    def parse_size(s):
        m = re.match(r"([\d.]+)\s*([kKMGT]?B)", s or "")
        if not m:
            return 0
        mult = {"B": 1, "kB": 1e3, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12}[m.group(2)]
        return int(float(m.group(1)) * mult)

    bc = summary.get("Build Cache")
    if bc and parse_size(bc.get("Size")) > 0:
        items.append({"id": "docker:buildcache", "section": "docker", "kind": "command", "group": "Build cache",
                      "title": "Docker build cache", "size": parse_size(bc.get("Size")),
                      "detail": "BuildKit layers from earlier image builds. Builds after this start from scratch once.",
                      "safety": "safe", "action": "command", "argv": ["docker", "builder", "prune", "-af"],
                      "command": "docker builder prune -af", "selected": True,
                      "note": "Docker says %s of it is reclaimable right now." % bc.get("Reclaimable", "").split(" ")[0]})
    rc, out, _ = run(["docker", "ps", "-a", "--format", "{{json .}}"], timeout=20)
    containers = []
    for line in out.splitlines():
        try:
            containers.append(json.loads(line))
        except ValueError:
            pass
    used = set()
    if containers:
        rc, out2, _ = run(["docker", "inspect", "--format", "{{.Image}}"] + [c.get("ID") for c in containers], timeout=20)
        used = set(x.strip().replace("sha256:", "")[:12] for x in out2.split() if x.strip())
    for c in containers:
        if c.get("State") in ("exited", "created", "dead"):
            items.append({"id": item_id("dc", c.get("ID", "")), "section": "docker", "kind": "command",
                          "group": "Stopped containers", "title": c.get("Names", "container"),
                          "size": parse_size((c.get("Size") or "").split(" ")[0]),
                          "detail": "%s, %s. Its volumes are kept." % (c.get("Image", ""), c.get("Status", "").lower()),
                          "safety": "review", "action": "command", "argv": ["docker", "rm", c.get("ID")],
                          "command": "docker rm %s" % c.get("Names", c.get("ID")), "selected": False})
    rc, out, _ = run(["docker", "image", "ls", "--format", "{{json .}}"], timeout=20)
    for line in out.splitlines():
        try:
            im = json.loads(line)
        except ValueError:
            continue
        repo, tag, iid = im.get("Repository"), im.get("Tag"), im.get("ID", "")
        ref = "%s:%s" % (repo, tag)
        if iid.replace("sha256:", "")[:12] in used:
            continue
        dangling = repo == "<none>"
        items.append({"id": item_id("di", iid + ref), "section": "docker", "kind": "command",
                      "group": "Unused images", "title": "Untagged image %s" % iid[:12] if dangling else ref,
                      "size": parse_size(im.get("Size")),
                      "detail": ("An old layer left behind by a rebuild." if dangling else
                                 "No container uses it. Pull or build it again to use it. Layers shared with other images aren't freed."),
                      "safety": "safe" if dangling else "review", "action": "command",
                      "argv": ["docker", "image", "rm", iid if dangling else ref],
                      "command": "docker image rm %s" % (iid[:12] if dangling else ref), "selected": dangling,
                      "created": im.get("CreatedSince", "")})
    vol = summary.get("Local Volumes")
    info = None
    if vol:
        info = {"volumes": int(vol.get("TotalCount") or 0), "volumes_size": parse_size(vol.get("Size")),
                "images_size": parse_size((summary.get("Images") or {}).get("Size")),
                "note": "Volumes hold your containers' data. Hostdeck never removes them."}
    return info


def do_scan(request, job):
    settings = dict(DEFAULTS)
    settings.update({k: v for k, v in (request.get("settings") or {}).items() if k in DEFAULTS})
    roots = []
    for r in settings["roots"] or ["~"]:
        p = os.path.realpath(expand(r))
        if os.path.isdir(p) and not any(inside(p, o) for o in roots):
            roots = [o for o in roots if not inside(o, p)] + [p]
    if not roots:
        raise Fail("None of the folders to scan exist.")
    started = time.time()
    job.update(force=True, phase="disks", progress=0.01)
    dk = disks()
    docker_ok = bool(settings["docker"]) and which("docker") is not None and \
        run(["docker", "info", "--format", "{{.ServerVersion}}"], timeout=8)[0] == 0
    store = ollama_store()

    tracked, covered = set(), set()
    for c in CACHES + MODEL_DIRS + SYSTEM:
        for p in c["paths"]:
            tracked.add(expand(p))
            covered.add(expand(p))
    covered.update([TRASH, os.path.join(HOME, ".local/share/Trash"), STATE,
                    os.path.join(HOME, ".lmstudio/models"), os.path.join(HOME, ".cache/lm-studio/models"),
                    os.path.join(HOME, ".cache/huggingface")])
    if store:
        covered.add(store)
        tracked.add(store)
    cache_root = os.path.join(HOME, ".cache")
    try:
        for n in os.listdir(cache_root):
            tracked.add(os.path.join(cache_root, n))
    except OSError:
        pass
    for lm in (os.path.join(HOME, ".lmstudio/models"), os.path.join(HOME, ".cache/lm-studio/models")):
        for dp in _two_levels(lm):
            tracked.add(dp)
    tracked.add(TRASH)

    prev = read_json(LAST, {}) or {}
    est = prev.get("total") or sum(d["used"] for d in dk if any(inside(r, d["mount"]) for r in roots)) or 0
    w = Walker(settings, job, tracked, covered, est)
    maps, total, files = [], 0, 0
    for root in roots:
        st, _own, node = w.walk(root)
        if st is None:
            continue
        total += st.size
        files += st.files
        if node:
            node["n"] = abbreviate(root)
            node["p"] = root
            maps.append(prune_map(node, st.size))
    w.progress()

    job.update(force=True, phase="checks", progress=0.87)
    usage = Usage(docker_ok)
    stale_before = now() - int(settings["stale_days"]) * 86400
    items = []

    # Project folders
    git_tracked(w.hits)
    small = {}
    for h in w.hits:
        st = w.stats.get(h["path"]) or Stats()
        rule = RULE_BY_ID[h["rule"]]
        last = project_activity(h["project"])
        who = usage.who(h["path"])
        it = {"id": item_id("p", h["path"]), "section": "projects", "kind": "folder", "rule": rule["id"],
              "group": ECOSYSTEMS[rule["eco"]], "title": os.path.basename(h["path"]), "path": h["path"],
              "project": h["project"], "size": st.size, "linked": st.linked, "files": st.files,
              "last_used": last, "safety": rule["safety"], "action": "trash", "detail": rule["summary"],
              "restore": rule["regen"], "stale": bool(last and last < stale_before)}
        flags = []
        if h.get("git_tracked"):
            flags.append("git-tracked")
        if who:
            it["in_use"] = who
            flags.append("in-use")
        if it["stale"]:
            flags.append("stale")
        it["flags"] = flags
        it["selected"] = rule["safety"] == "safe" and it["stale"] and not h.get("git_tracked") and not who
        if st.size < int(settings["bundle_mb"]) * MB and not who and not h.get("git_tracked"):
            small.setdefault(rule["id"], []).append(it)
        else:
            items.append(it)
    for rid, group in small.items():
        if len(group) == 1:
            items.append(group[0])
            continue
        rule = RULE_BY_ID[rid]
        name = group[0]["title"]
        items.append({"id": item_id("pb", rid), "section": "projects", "kind": "bundle", "rule": rid,
                      "group": ECOSYSTEMS[rule["eco"]], "title": "%d small %s folders" % (len(group), name),
                      "path": None, "count": len(group), "size": sum(g["size"] for g in group),
                      "linked": sum(g["linked"] for g in group), "files": sum(g["files"] for g in group),
                      "last_used": max([g["last_used"] or 0 for g in group]) or None, "safety": rule["safety"],
                      "action": "trash", "detail": rule["summary"] + ", each under %d MB." % int(settings["bundle_mb"]),
                      "restore": rule["regen"], "stale": all(g["stale"] for g in group),
                      "flags": ["stale"] if all(g["stale"] for g in group) else [],
                      "selected": rule["safety"] == "safe" and all(g["stale"] for g in group),
                      "sample": [abbreviate(g["path"]) for g in group[:5]],
                      "_targets": [g["path"] for g in group]})

    # Caches, model caches and system junk from the catalogue
    claimed = set()
    for section, catalog in (("caches", CACHES), ("models", MODEL_DIRS), ("system", SYSTEM)):
        for c in catalog:
            targets, size, linked, files, atime = [], 0, 0, 0, 0
            for p in c["paths"]:
                ep = expand(p)
                st = w.stats.get(ep)
                if st is None or st.size == 0:
                    continue
                claimed.add(ep)
                targets.append(ep)
                size += st.size
                linked += st.linked
                files += st.files
                atime = max(atime, int(st.atime))
            if not targets or size < 1 * MB:
                continue
            who = None
            for t in targets:
                who = who or usage.who(t)
            it = {"id": item_id("c", c["id"]), "section": section, "kind": "cache", "catalog": c["id"],
                  "group": c["group"], "title": c["title"], "path": targets[0] if len(targets) == 1 else None,
                  "paths": targets, "scope": c["scope"], "size": size, "linked": linked, "files": files,
                  "last_used": atime or None, "safety": c["safety"], "detail": c["detail"],
                  "restore": c["restore"], "action": "trash" if section == "models" else "delete",
                  "flags": ["in-use"] if who else [], "selected": c["selected"] and not who}
            if who:
                it["in_use"] = who
            items.append(it)

    # Every other folder in ~/.cache: one item each, opt-in.
    for p in sorted(x for x in w.stats if os.path.dirname(x) == cache_root):
        if p in claimed or p in covered or os.path.basename(p) in ("hostdeck", "huggingface"):
            continue
        st = w.stats[p]
        if st.size < 20 * MB:
            continue
        who = usage.who(p)
        items.append({"id": item_id("a", p), "section": "apps", "kind": "cache", "group": "App caches",
                      "title": os.path.basename(p), "path": p, "paths": [p], "scope": "folder", "size": st.size,
                      "linked": st.linked, "files": st.files, "last_used": int(st.atime) or None,
                      "safety": "review", "action": "delete",
                      "detail": "An app's cache. Apps rebuild their caches, but quit the app first.",
                      "flags": ["in-use"] if who else [], "in_use": who, "selected": False})

    # AI models: Hugging Face repos (any cache), Ollama, LM Studio, loose model files
    job.update(force=True, phase="models", progress=0.9)
    default_hub = os.path.join(HOME, ".cache/huggingface/hub")
    for repo in w.hf:
        st = w.stats.get(repo) or Stats()
        kind, _, rest = os.path.basename(repo).partition("--")
        name = rest.replace("--", "/")
        own_cache = not inside(repo, default_hub)
        who = usage.who(repo)
        items.append({"id": item_id("hf", repo), "section": "models", "kind": "hf", "group": "Hugging Face",
                      "title": name, "path": repo, "size": st.size, "linked": st.linked, "files": st.files,
                      "last_used": int(st.atime) or None, "safety": "caution" if own_cache else "review",
                      "action": "trash",
                      "detail": ("A %s in %s, an app's own copy." % (kind[:-1], abbreviate(os.path.dirname(repo)))
                                 if own_cache else "A %s downloaded from Hugging Face." % kind[:-1]),
                      "restore": "Downloaded again the next time something loads it.",
                      "flags": (["app-copy"] if own_cache else []) + (["in-use"] if who else []),
                      "in_use": who, "selected": False})
    ollama = None
    if store:
        loaded = set()
        ps = http_json(settings["ollama_url"].rstrip("/") + "/api/ps") if settings["ollama_url"] else None
        for m in (ps or {}).get("models") or []:
            loaded.add(m.get("name") or m.get("model"))
        refs = model_references(docker_ok)
        models = ollama_models(store)
        ollama = {"store": store, "count": len(models), "size": (w.stats.get(store) or Stats()).size,
                  "running": ps is not None}
        for m in models:
            short = m["name"].split(":")[0]
            users = []
            for who, text in refs:
                if m["name"] in text or (m["name"].endswith(":latest") and re.search(r"\b%s\b(?!:)" % re.escape(short), text)):
                    if who not in users:
                        users.append(who)
            flags = []
            if m["name"] in loaded:
                flags.append("in-use")
            if users:
                flags.append("referenced")
            items.append({"id": item_id("ol", m["name"]), "section": "models", "kind": "ollama", "group": "Ollama",
                          "title": m["name"], "path": m["manifest"], "size": m["unique"], "total_size": m["size"],
                          "last_used": m["atime"] or None, "safety": "review", "action": "trash",
                          "detail": "Ollama model. %s of its %s is shared with other models and stays." % (
                              human(m["size"] - m["unique"]), human(m["size"])) if m["size"] > m["unique"] else "Ollama model.",
                          "restore": "ollama pull %s" % m["name"], "flags": flags,
                          "in_use": "loaded in Ollama right now" if m["name"] in loaded else None,
                          "used_by": users, "selected": False})
    for lm in (os.path.join(HOME, ".lmstudio/models"), os.path.join(HOME, ".cache/lm-studio/models")):
        for dp in _two_levels(lm):
            st = w.stats.get(dp)
            if not st or st.size < 50 * MB:
                continue
            who = usage.who(dp)
            items.append({"id": item_id("lm", dp), "section": "models", "kind": "folder", "group": "LM Studio",
                          "title": os.path.relpath(dp, lm), "path": dp, "size": st.size, "linked": st.linked,
                          "files": st.files, "last_used": int(st.atime) or None, "safety": "review",
                          "action": "trash", "detail": "A model downloaded in LM Studio.",
                          "restore": "Download it again in LM Studio.", "flags": ["in-use"] if who else [],
                          "in_use": who, "selected": False})

    # Large files and loose model files (ones this user can't remove are only counted)
    locked = {"count": 0, "size": 0}
    shown = 0
    for f in sorted(w.files, key=lambda f: -f["size"]):
        if not os.access(os.path.dirname(f["path"]), os.W_OK | os.X_OK):
            locked["count"] += 1
            locked["size"] += f["size"]
            continue
        if shown >= 300:
            continue
        shown += 1
        who = usage.who(f["path"])
        model = f["kind"] == "model"
        app = app_owner(f["path"])
        flags = (["in-use"] if who else []) + (["app-data"] if app else []) + \
            (["hard-linked"] if f["nlink"] > 1 else [])
        items.append({"id": item_id("f", f["path"]), "section": "models" if model else "large", "kind": "file",
                      "group": "Model files" if model else f["kind"].capitalize() + "s" if f["kind"] != "file" else "Other files",
                      "title": os.path.basename(f["path"]), "path": f["path"], "size": f["size"],
                      "last_used": f["atime"], "modified": f["mtime"], "file_kind": f["kind"],
                      "safety": "caution" if app else "review", "action": "trash",
                      "detail": ("Part of %s's own files." % app if app else
                                 "A model file outside any model store." if model else
                                 "Last opened %s, changed %s." % (ago(f["atime"]), ago(f["mtime"]))),
                      "flags": flags, "in_use": who, "selected": False})

    # System items: Hostdeck's own trash
    t = trash_item()
    if t:
        items.append(t)

    job.update(force=True, phase="docker", progress=0.93)
    docker = docker_section(items) if docker_ok else None
    job.update(force=True, phase="hints", progress=0.96)
    hs = hints()

    for it in items:
        it.setdefault("flags", [])
        it["frees"] = max(0, (it.get("size") or 0) - (it.get("linked") or 0))
        if it.get("in_use") is None:
            it.pop("in_use", None)
        if it.get("path"):
            it["display"] = abbreviate(it["path"])
    items.sort(key=lambda i: -(i.get("size") or 0))
    result = {"v": VERSION, "host": socket.gethostname(), "home": HOME, "scanned_at": now(),
              "took": round(time.time() - started, 1), "settings": settings, "roots": roots,
              "disks": dk, "total": total, "files": files, "unreadable": w.unreadable,
              "map": maps, "items": items, "hints": hs, "docker": docker, "ollama": ollama, "locked_files": locked,
              "sections": section_totals(items)}
    write_json(LAST, result)
    return {"items": len(items), "total": total, "frees": sum(s["frees"] for s in result["sections"]),
            "took": result["took"]}


def app_owner(path):
    """The app whose own data folder holds `path` (~/.local/share/<app>, ~/.config/<app>,
    ~/.var/app/<app>), or None."""
    for base in (".local/share", ".config", ".var/app"):
        root = os.path.join(HOME, base) + "/"
        if path.startswith(root):
            app = path[len(root):].split("/", 1)[0]
            return None if app in ("Trash", "") else app
    return None


def _two_levels(root):
    out = []
    try:
        for a in os.listdir(root):
            pa = os.path.join(root, a)
            if not os.path.isdir(pa) or os.path.islink(pa):
                continue
            for b in os.listdir(pa):
                pb = os.path.join(pa, b)
                if os.path.isdir(pb) and not os.path.islink(pb):
                    out.append(pb)
    except OSError:
        pass
    return out


SECTIONS = [
    ("projects", "Project folders"), ("caches", "Developer caches"), ("models", "AI models"),
    ("docker", "Docker"), ("apps", "App caches"), ("large", "Large files"), ("system", "System"),
]


def section_totals(items):
    out = []
    for sid, title in SECTIONS:
        its = [i for i in items if i["section"] == sid]
        out.append({"id": sid, "title": title, "count": len(its), "size": sum(i.get("size") or 0 for i in its),
                    "frees": sum(i.get("frees", i.get("size") or 0) for i in its),
                    "selected": sum(i.get("frees", i.get("size") or 0) for i in its if i.get("selected"))})
    return out


def human(n):
    n = float(n or 0)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1000 or unit == "TB":
            return ("%.0f %s" if unit in ("B", "KB") or n >= 100 else "%.1f %s") % (n, unit)
        n /= 1000.0


def ago(t):
    if not t:
        return "never"
    d = (now() - int(t)) / 86400.0
    if d < 1:
        return "today"
    if d < 2:
        return "yesterday"
    if d < 60:
        return "%d days ago" % d
    if d < 730:
        return "%d months ago" % (d / 30)
    return "%d years ago" % (d / 365)


# ---------------------------------------------------------------------------------------
# Hostdeck's trash: <TRASH>/<entry>/payload/..., meta.json

def trash_item():
    """The System section's "Hostdeck trash" item, or None when the trash is empty."""
    tr = trash_summary()
    if not tr["count"]:
        return None
    return {"id": "t:all", "section": "system", "kind": "hostdeck-trash", "group": "System",
            "title": "Hostdeck trash", "path": TRASH, "display": abbreviate(TRASH), "size": tr["size"],
            "frees": tr["size"], "safety": "review", "action": "purge", "flags": [], "selected": False,
            "detail": "What Hostdeck moved to its trash. Purged %d days after cleaning." % TRASH_DAYS}


def refresh_trash_item(last):
    """Puts the trash item in `last` in step with the trash, and the totals with it."""
    last["items"] = [i for i in last.get("items", []) if i.get("kind") != "hostdeck-trash"]
    t = trash_item()
    if t:
        last["items"].append(t)
    last["sections"] = section_totals(last["items"])


def update_last_trash():
    last = read_json(LAST)
    if isinstance(last, dict) and last.get("items") is not None:
        refresh_trash_item(last)
        write_json(LAST, last)


def trash_entries():
    out = []
    try:
        names = os.listdir(TRASH)
    except OSError:
        return out
    for n in sorted(names):
        meta = read_json(os.path.join(TRASH, n, "meta.json"))
        if isinstance(meta, dict):
            meta["id"] = n
            meta["expires"] = int(meta.get("trashed", 0)) + TRASH_DAYS * 86400
            out.append(meta)
    return out


def trash_summary():
    es = trash_entries()
    return {"count": len(es), "size": sum(e.get("size", 0) for e in es),
            "next_purge": min([e["expires"] for e in es]) if es else None}


def move_to_trash(item, paths):
    """Moves paths (absolute) into one new trash entry. Same disk only: a move across disks
    would be a slow copy, so those are refused."""
    ensure_dir(TRASH)
    entry = "%d-%s" % (now(), os.urandom(4).hex())
    edir = os.path.join(TRASH, entry)
    payload = os.path.join(edir, "payload")
    ensure_dir(payload)
    tdev = os.stat(TRASH).st_dev
    moved = []
    try:
        for i, p in enumerate(paths):
            if os.lstat(p).st_dev != tdev:
                raise Fail("%s is on another disk than Hostdeck's trash. Choose it again after the next scan to delete it instead." % abbreviate(p))
            dest = os.path.join(payload, "%d-%s" % (i, os.path.basename(p)))
            os.rename(p, dest)
            moved.append({"from": p, "to": dest})
    except BaseException:
        for m in reversed(moved):
            try:
                os.rename(m["to"], m["from"])
            except OSError:
                pass
        shutil.rmtree(edir, ignore_errors=True)
        raise
    write_json(os.path.join(edir, "meta.json"), {
        "title": item.get("title"), "section": item.get("section"), "kind": item.get("kind"),
        "size": item.get("size", 0), "trashed": now(), "moved": moved,
        "display": item.get("display") or (abbreviate(paths[0]) if len(paths) == 1 else "%d folders" % len(paths)),
        "restore": item.get("restore")})
    return entry


def restore_entry(eid):
    edir = os.path.join(TRASH, os.path.basename(eid))
    meta = read_json(os.path.join(edir, "meta.json"))
    if not isinstance(meta, dict):
        raise Fail("No such item in Hostdeck's trash.")
    for m in meta["moved"]:
        if os.path.lexists(m["from"]):
            raise Fail("%s exists again (it was probably rebuilt). Delete it first or purge this item." % abbreviate(m["from"]))
        if meta.get("kind") == "ollama":
            ensure_dir(os.path.dirname(m["from"]), 0o755)
        if not os.path.isdir(os.path.dirname(m["from"])):
            raise Fail("The folder %s is gone, so it can't be put back." % abbreviate(os.path.dirname(m["from"])))
    for m in meta["moved"]:
        os.rename(m["to"], m["from"])
    shutil.rmtree(edir, ignore_errors=True)
    return meta


def remove_tree(path):
    """Deletes a file, a link or a folder (never following links), fixing read-only folders
    (Go's module cache) on the way."""
    st = os.lstat(path)
    if not stat.S_ISDIR(st.st_mode):
        os.unlink(path)
        return

    def onerror(func, p, exc):
        if func in (os.rmdir, os.unlink, os.remove) or getattr(func, "__name__", "") in ("rmdir", "unlink"):
            try:
                os.chmod(os.path.dirname(p), 0o700)
                if os.path.isdir(p) and not os.path.islink(p):
                    os.chmod(p, 0o700)
                func(p)
                return
            except OSError:
                pass
        raise exc[1] if isinstance(exc, tuple) else exc

    shutil.rmtree(path, onerror=onerror)


def auto_purge(job):
    limit = now() - TRASH_DAYS * 86400
    for e in trash_entries():
        if int(e.get("trashed", 0)) < limit:
            job.update(phase="purging old trash")
            shutil.rmtree(os.path.join(TRASH, e["id"]), ignore_errors=True)
            update_last_trash()


def do_purge(ids, job=None):
    entries = trash_entries()
    if ids:
        entries = [e for e in entries if e["id"] in set(ids)]
    freed = 0
    for i, e in enumerate(entries):
        if job:
            job.update(phase="purge", progress=round(i / max(1, len(entries)), 3), current=e.get("display"))
        shutil.rmtree(os.path.join(TRASH, e["id"]), ignore_errors=True)
        freed += e.get("size", 0)
    log_history({"at": now(), "op": "purge", "freed": freed, "trashed": 0,
                 "items": [{"title": e.get("title"), "display": e.get("display"), "size": e.get("size", 0),
                            "action": "purge", "ok": True} for e in entries]})
    update_last_trash()
    return {"purged": len(entries), "freed": freed}


# ---------------------------------------------------------------------------------------
# cleaning

def log_history(entry):
    ensure_dir(os.path.dirname(HISTORY))
    with open(HISTORY, "a") as f:
        f.write(json.dumps(entry, separators=(",", ":")) + "\n")


def do_clean(request, job):
    last = read_json(LAST)
    if not isinstance(last, dict) or not last.get("items"):
        raise Fail("There's no scan to clean from. Scan first.")
    by_id = dict((i["id"], i) for i in last["items"])
    ids = [i for i in (request.get("ids") or []) if i in by_id]
    missing = [i for i in (request.get("ids") or []) if i not in by_id]
    if not ids:
        raise Fail("None of the chosen items are in the last scan. Scan again.")
    caution_ok = bool(request.get("caution_ok"))
    roots = last.get("roots") or [HOME]
    excluded = [os.path.realpath(expand(p)) for p in (last.get("settings") or {}).get("exclude") or []]
    docker_ok = any(by_id[i]["section"] == "docker" for i in ids)
    job.update(force=True, phase="checks", progress=0.0, total=len(ids), done=0, freed=0, trashed=0)
    usage = Usage(docker_ok)
    outcomes, freed, trashed = [], 0, 0
    done_ids = set()
    for n, iid in enumerate(ids):
        it = by_id[iid]
        job.update(phase="clean", progress=round(n / len(ids), 3), done=n, current=it.get("title"),
                   freed=freed, trashed=trashed)
        try:
            res = clean_item(it, roots, usage, caution_ok, excluded)
            ok, reason = True, res.get("note")
            if res.get("freed"):
                freed += res["freed"]
            if res.get("trashed"):
                trashed += res["trashed"]
            done_ids.add(iid)
        except Fail as e:
            ok, reason, res = False, str(e), {}
        except OSError as e:
            ok, reason, res = False, e.strerror or str(e), {}
        outcomes.append({"id": iid, "title": it.get("title"), "display": it.get("display"), "size": it.get("size", 0),
                         "action": it.get("action"), "ok": ok, "reason": reason, "trash": res.get("trash"),
                         "freed": res.get("freed", 0), "trashed": res.get("trashed", 0)})
    log_history({"at": now(), "op": "clean", "freed": freed, "trashed": trashed, "items": outcomes})
    # The last scan stays useful: drop what's gone, without a rescan.
    last["items"] = [i for i in last["items"] if i["id"] not in done_ids]
    refresh_trash_item(last)
    last["disks"] = disks()
    last["cleaned_at"] = now()
    write_json(LAST, last)
    return {"outcomes": outcomes, "freed": freed, "trashed": trashed, "missing": missing,
            "failed": sum(1 for o in outcomes if not o["ok"])}


def clean_item(it, roots, usage, caution_ok, excluded=()):
    if it.get("safety") == "caution" and not caution_ok:
        raise Fail("It's marked Caution; confirm Caution items to clean it.")
    action = it.get("action")
    if action == "command":
        return run_command(it)
    if action == "purge":
        r = do_purge(None)
        return {"freed": r["freed"]}
    if it.get("kind") == "ollama":
        return trash_ollama(it, usage)
    if it.get("kind") == "bundle":
        paths = it.get("_targets") or []
    elif it.get("paths"):
        paths = it["paths"]
    else:
        paths = [it["path"]]
    checked, skipped = [], []
    for p in paths:
        if not os.path.lexists(p):
            continue
        v = violation(p, roots)
        if v:
            raise Fail(v)
        for ex in excluded:
            if inside(ex, p) or inside(p, ex):
                raise Fail("It holds %s, which you asked Hostdeck to skip." % abbreviate(ex))
        who = usage.who(p)
        if who:
            raise Fail("In use by %s." % who)
        if it["section"] == "projects":
            v = revalidate_project(p, RULE_BY_ID.get(it.get("rule")))
            if v:
                if it.get("kind") == "bundle":
                    skipped.append(p)
                    continue
                raise Fail(v)
        if it.get("kind") == "file":
            st = os.lstat(p)
            if not stat.S_ISREG(st.st_mode) or blocks(st) != it.get("size"):
                raise Fail("The file changed since the scan.")
        checked.append(p)
    if not checked:
        raise Fail("It no longer exists.")
    size = it.get("size", 0)
    note = ("%d of them no longer matched and were left alone." % len(skipped)) if skipped else None
    if action == "trash":
        entry = move_to_trash(it, checked)
        return {"trashed": it.get("frees", size), "trash": entry, "note": note}
    # delete: caches and junk. "contents" keeps the folder itself.
    for p in checked:
        if it.get("scope") == "contents" and os.path.isdir(p) and not os.path.islink(p):
            for n in os.listdir(p):
                remove_tree(os.path.join(p, n))
        else:
            remove_tree(p)
    return {"freed": it.get("frees", size), "note": note}


def run_command(it):
    argv = it.get("argv") or []
    if not argv or argv[0] != "docker":
        raise Fail("Unknown command.")
    if argv[1:3] == ["volume", "rm"] or "volume" in argv[1:2] or "-v" in argv or "--volumes" in argv:
        raise Fail("Hostdeck never removes Docker volumes.")
    rc, out, err = run(argv, timeout=3600)
    if rc != 0:
        raise Fail((err or out).strip().splitlines()[-1] if (err or out).strip() else "docker exited with %d." % rc)
    m = re.search(r"Total(?: reclaimed space)?:\s*([\d.]+\s*[kKMGT]?B)", out)
    return {"freed": it.get("size", 0), "note": ("Docker reclaimed %s." % m.group(1)) if m else None}


def trash_ollama(it, usage):
    """Moves a model's manifest and the blobs no other model uses into Hostdeck's trash.
    Uniqueness is worked out again now, since models may have been pulled since the scan."""
    store = ollama_store()
    if not store:
        raise Fail("Ollama's model folder wasn't found.")
    ps = http_json(os.environ.get("HOSTDECK_OLLAMA_URL", DEFAULTS["ollama_url"]) + "/api/ps")
    for m in (ps or {}).get("models") or []:
        if (m.get("name") or m.get("model")) == it["title"]:
            raise Fail("Ollama has it loaded right now. Try again once it's unloaded.")
    model = next((m for m in ollama_models(store) if m["name"] == it["title"]), None)
    if model is None:
        raise Fail("Ollama no longer has this model.")
    if not os.access(model["manifest"], os.W_OK) or not os.access(os.path.dirname(model["manifest"]), os.W_OK):
        raise Fail("Ollama's files belong to another user. Remove it with `ollama rm %s`." % it["title"])
    paths = [model["manifest"]] + [b for b in model["unique_blobs"] if os.path.exists(b)]
    entry = move_to_trash(dict(it, size=model["unique"]), paths)
    return {"trashed": model["unique"], "trash": entry}


# ---------------------------------------------------------------------------------------
# entry point

def info():
    last = read_json(LAST)
    summary = None
    if isinstance(last, dict):
        summary = {"scanned_at": last.get("scanned_at"), "took": last.get("took"), "total": last.get("total"),
                   "sections": last.get("sections"), "cleaned_at": last.get("cleaned_at")}
    return {"v": VERSION, "host": socket.gethostname(), "home": HOME, "disks": disks(), "job": current_job() or None,
            "last": summary, "trash": trash_summary(), "trash_days": TRASH_DAYS, "defaults": DEFAULTS,
            "python": sys.version.split()[0],
            "caps": {"docker": which("docker") is not None, "git": which("git") is not None}}


def history(limit):
    try:
        with open(HISTORY) as f:
            lines = f.readlines()[-int(limit or 50):]
    except OSError:
        lines = []
    out = []
    for line in reversed(lines):
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out


def public(last):
    for i in last.get("items", []):
        i.pop("_targets", None)
        i.pop("argv", None)
    return last


def main():
    os.umask(0o077)   # the scan lists the whole home folder: keep it private
    if len(sys.argv) >= 3 and sys.argv[1] == "--worker":
        worker(sys.argv[2])
        return 0
    try:
        req = json.loads(os.environ.get("HOSTDECK_STORAGE") or "{}")
    except ValueError:
        req = {}
    op = req.get("op") or "info"
    try:
        if op == "info":
            out = info()
        elif op in ("scan", "clean", "purge"):
            if op == "clean" and not req.get("ids"):
                raise Fail("Choose something to clean.")
            out = {"job": start_job(op, req)}
        elif op == "result":
            last = read_json(LAST)
            out = public(last) if isinstance(last, dict) else {"v": VERSION, "items": None}
        elif op == "job":
            out = {"job": current_job() or None}
        elif op == "cancel":
            job = current_job()
            if job.get("state") == "running":
                os.kill(int(job["pid"]), signal.SIGTERM)
            out = {"job": job or None}
        elif op == "trash":
            out = {"entries": trash_entries(), "trash": trash_summary(), "trash_days": TRASH_DAYS}
        elif op == "restore":
            done, failed = [], []
            for eid in req.get("ids") or []:
                try:
                    restore_entry(eid)
                    done.append(eid)
                except (Fail, OSError) as e:
                    failed.append({"id": eid, "reason": str(e)})
            if done:
                log_history({"at": now(), "op": "restore", "items": [{"id": d, "ok": True} for d in done]})
                update_last_trash()
            out = {"restored": done, "failed": failed, "trash": trash_summary()}
        elif op == "history":
            out = {"entries": history(req.get("limit"))}
        else:
            raise Fail("Unknown op %r." % op)
    except Fail as e:
        print(json.dumps({"v": VERSION, "error": str(e)}))
        return 1
    print(json.dumps(out, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
