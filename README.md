<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Hostdeck icon">
</p>

<h1 align="center">Hostdeck</h1>

<p align="center">
  <b>One deck for every machine you can SSH into.</b><br>
  Control and watch your Linux boxes and Macs from a native Mac, Android or iOS app, or a browser tab.<br>
  Nothing to install on the hosts. No cloud, no account, no open ports.
</p>

<p align="center">
  <a href="https://hostdeck.servewell.site/">Website</a> ·
  <a href="https://github.com/OpenVibes/hostdeck/releases/latest">Download</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#security">Security</a>
</p>

<p align="center">
  <a href="https://github.com/OpenVibes/hostdeck/releases/latest/download/Hostdeck_demo.mp4">Watch the 62-second launch film (MP4)</a>
</p>

<p align="center">
  <img src="docs/images/mac-control.jpg" alt="Hostdeck controlling a Linux desktop: sound, media, power, containers and services">
</p>

---

Hostdeck is a remote control for the computers you already reach with `ssh`: a gaming PC under the desk, a home server, a Raspberry Pi, a Mac mini in another room, a work laptop. Pick a host in the sidebar and you get its live stats and the controls that actually work there: volume, brightness, lock and unlock, media keys, open a link in a browser, stay awake, power mode, Docker containers, systemd or launchd services, sleep and shut down. Switch to the next host with one click.

It works in every direction SSH does:

| You're on | You control | Use |
|---|---|---|
| macOS | Linux, macOS | the Mac app, or the web client |
| Android | Linux, macOS | the native Kotlin Android app (`Hostdeck-<version>.apk`) |
| iOS / iPadOS | Linux, macOS | the native SwiftUI iOS app (`ios/Hostdeck.xcodeproj`) |
| Linux | Linux, macOS | the web client |
| Windows | Linux, macOS | the web client (with Windows' built-in OpenSSH) |
| Mac, Linux | the computer you're on | add the host `local`, no SSH involved |

## Features

- **Many hosts, one sidebar.** Each host shows a live dot (online, offline, connecting). Hosts come from your `~/.ssh/config`, so aliases, jump hosts, ports and keys just work.
- **Controls that adapt.** Every host reports what it can do (`caps=`). A headless server shows stats, services and containers; a desktop also gets sound, display, lock and media. Buttons that wouldn't work aren't shown.
- **Live stats.** CPU, memory, swap, disk, GPU (NVIDIA), temperatures, fans, battery, network speed, Wi-Fi, VPN address, uptime and the top processes.
- **Health tab.** Your services and checks (HTTP, TCP port, systemd, launchd), who is logged in right now and from where, recent logins and failed SSH attempts, failed units, whether a restart is pending, and what is using the CPU and GPU, grouped by container or service.
- **Network tab (Linux).** Per-interface traffic, listening ports and the processes behind them. With the optional monitor: Wi-Fi signal over 24 hours and a log of internet outages. The Mac app can also take a short packet capture (needs `tcpdump` with capture rights on the host).
- **USB tab.** What's plugged in, with speeds and classes, and (on Linux) a 24-hour connect and disconnect log.
- **Storage tab (Linux hosts; Mac app and web client so far).** A scan finds what takes space and what can go: build folders in old projects (`node_modules`, `target`, `.venv`, `build`… for about 90 kinds of project), developer caches (npm, bun, pip, uv, Cargo, Gradle, Go, Hugging Face…), AI models (Ollama, Hugging Face, loose model files) with the apps that use them, Docker images and build cache, app caches and large files, plus a map of the disk. Anything a running process, service, timer or container uses is marked and left alone. Caches are deleted; project folders, models and large files go to a trash on the host for 7 days, so you can put them back. Space only `sudo` can free is shown as commands to copy, never run. Details in [docs/STORAGE.md](docs/STORAGE.md).
- **Media.** Play, pause, next and previous for whatever is playing: any MPRIS player on Linux (Spotify, browsers, VLC…), Music or Spotify on a Mac.
- **Containers and services.** Start, stop and restart Docker containers, `systemctl --user` and system units, and launchd jobs.
- **Menu bar panel** (Mac app): the selected host's stats and the most-used controls without opening the window.
- **Demo hosts.** Add a host with the target `demo-linux` or `demo-mac` to try everything without a server.

<table>
<tr>
<td colspan="2"><img src="docs/images/mac-storage.jpg" alt="Storage tab: sections, project folders and what cleaning frees"></td>
</tr>
<tr>
<td colspan="2" align="center">Storage: what takes space, what is in use, what cleaning frees</td>
</tr>
<tr>
<td><img src="docs/images/mac-health.jpg" alt="Health tab: services, sessions, logins and processes"></td>
<td><img src="docs/images/mac-macos-host.jpg" alt="Controlling a Mac from Hostdeck"></td>
</tr>
<tr>
<td align="center">Health: services, sessions, logins, processes</td>
<td align="center">A Mac as a host</td>
</tr>
<tr>
<td><img src="docs/images/web-control.jpg" alt="The web client in a browser"></td>
<td><img src="docs/images/mac-usb.jpg" alt="USB tab"></td>
</tr>
<tr>
<td align="center">The web client, for Linux and Windows</td>
<td align="center">USB devices</td>
</tr>
</table>

## Quick start

### 1. Make sure `ssh <host>` works without a prompt

Hostdeck runs `ssh` in batch mode, so it never types a password for you. Set up a key once:

```bash
ssh-keygen -t ed25519            # if you don't have a key yet
ssh-copy-id you@studio.local     # copy it to the host
```

and give the host a short name in `~/.ssh/config`:

```
Host studio
  HostName studio.local
  User you
```

`ssh studio true` should now return straight away. Keys with a passphrase are fine as long as an agent holds them (on a Mac, `UseKeychain yes` and `AddKeysToAgent yes`).

To control a **Mac** as a host, turn on System Settings → General → Sharing → **Remote Login**.

### 2a. Mac app

Download `Hostdeck-<version>.dmg` from [Releases](https://github.com/OpenVibes/hostdeck/releases/latest), open it and drag Hostdeck to Applications. The build is ad-hoc signed, not notarised, so the first time, right-click the app and choose **Open**.

Or build it yourself (needs Xcode or the Command Line Tools, macOS 14 or later):

```bash
git clone https://github.com/OpenVibes/hostdeck.git
cd hostdeck/macos && ./build.sh     # writes dist/Hostdeck.app and dist/Hostdeck-<version>.dmg
```

Click **Add Host**, pick an entry from your SSH config (or *This computer*), press **Test connection**, and save.

### 2b. Android & iOS apps

- **Android (Kotlin + Jetpack Compose):** download `Hostdeck-<version>.apk` from [Releases](https://github.com/OpenVibes/hostdeck/releases/latest) and install it, or build from source (`cd hostdeck/android && ./build.sh release`).
- **iOS / iPadOS (Swift + SwiftUI):** build and install from source on a Mac with Xcode (zero external dependencies):

  ```bash
  git clone https://github.com/OpenVibes/hostdeck.git
  cd hostdeck/ios && ./build.sh ios
  # or open ios/Hostdeck.xcodeproj in Xcode, pick your Team under Signing & Capabilities, and run on your iPhone or iPad
  ```

On first launch, both apps generate an **Ed25519 SSH key** in your device's secure storage (Android Keystore / iOS Keychain), or let you paste an existing OpenSSH private key. Copy the public key into `~/.ssh/authorized_keys` on each host, tap **Add SSH host**, enter `user@address` (such as a LAN or Tailscale IP), tap **Test**, and save.

### 2c. Web client (Linux, Windows, macOS)

Needs Python 3.9 or later and an OpenSSH client. No packages to install.

```bash
git clone https://github.com/OpenVibes/hostdeck.git
python3 hostdeck/web/hostdeck.py
```

It prints an address like `http://127.0.0.1:7878/#token=…` and opens it. Use `--port 9000` for another port and `--no-browser` to just print the address.

The Mac app and the web client share one hosts file, so hosts you add in one show up in the other.

## Supported hosts

| | Linux | macOS | Windows |
|---|---|---|---|
| Stats, top processes | ✓ | ✓ | not yet |
| Sound, media keys, open a link, quit a browser | ✓ (with a desktop session) | ✓ | |
| Brightness | ✓ (logind or `brightnessctl`) | | |
| Lock / unlock | ✓ / ✓ | ✓ / — | |
| Log in from the login screen | optional helper, GDM | | |
| Stay awake | ✓ (GNOME) | ✓ (`caffeinate`) | |
| Night light, Do Not Disturb | ✓ (GNOME) | | |
| Power mode | ✓ (`powerprofilesctl`) | | |
| Notifications | ✓ | ✓ | |
| Docker | ✓ | ✓ | |
| Services | systemd (user and system) | launchd | |
| Sleep, shut down | ✓ | ✓ | |
| Health tab | ✓ | ✓ | |
| Network tab | ✓ | | |
| USB tab | ✓ (with event log) | ✓ | |
| Storage tab (scan and clean) | ✓ | not yet | |

**Linux:** any systemd distro. Desktop controls are tuned for GNOME on Wayland or X11 and use standard tools (`wpctl`, `pactl` or `amixer` for sound; MPRIS over D-Bus for media; `loginctl` for lock), so most of them work on KDE and others too. The agent needs `bash` and `python3` for the Health, Network and USB tabs; `jq` is used if present.

**macOS:** the agent uses only what ships with macOS (`osascript`, `pmset`, `caffeinate`, `launchctl`, `system_profiler`). The first volume or media command may trigger an Automation prompt on the host's screen; allow it once. Unlocking a Mac remotely isn't possible on purpose.

## How it works

```
  Hostdeck (Mac, Android, iOS or web client)
        │   ssh <host> bash -s
        │   ┌──────────────────────────────┐
        └──▶│ agent/<os>/control.sh        │   piped over stdin, never written to disk
            │ hd status   (or: hd volume 40)│
            └──────────────────────────────┘
                     │
                     ▼   key=value lines (os, cpu, mem, volume, caps=…, end=1)
```

1. The first time it meets a host, Hostdeck runs `uname -s` there to pick the agent: `agent/linux/` or `agent/macos/`.
2. Every refresh pipes `control.sh` plus one line, `hd status`, into `ssh <host> bash -s`. The answer is plain `key=value` lines; `caps=` lists what the host can do, and the UI shows only those controls.
3. A button runs the same script with another line, such as `hd volume 40` or `hd docker restart jellyfin`. Arguments are shell-quoted on the client.
4. The Health, Network and USB tabs pipe a small Python script (Linux) or JavaScript for Automation (macOS) the same way, and get JSON back.
5. SSH connections are reused (`ControlMaster`, kept for two minutes), so refreshing every few seconds is cheap.

The Storage tab is the one exception to "never written to disk": a scan can take minutes, so the client writes `storage.py` to `~/.cache/hostdeck/storage/` (mode 700) and it runs there in the background at low priority, keeping its progress and last result beside it; the trash lives in `~/.local/share/hostdeck/trash`. Clients only ever send the ids of items from the last scan, and the host checks every item again (still there, unchanged, not in use, inside the scanned folders) before it removes anything.

Nothing is installed on the hosts and nothing listens on them besides `sshd`. Removing Hostdeck from a host means removing it from your hosts list.

### Hosts file

Both clients keep hosts in `~/.config/hostdeck/hosts.json` (set `HOSTDECK_CONFIG` to use another file). You can edit it by hand:

```json
{
  "hosts": [
    {
      "id": "studio",
      "name": "Studio",
      "target": "studio",
      "services": ["user:syncthing", "system:docker"],
      "checks": [
        { "name": "Jellyfin", "url": "http://127.0.0.1:8096" },
        { "name": "Postgres", "url": "tcp://127.0.0.1:5432" },
        { "name": "Backups",  "url": "systemd-user://restic-backup.timer" }
      ]
    },
    { "id": "air", "name": "MacBook Air", "target": "air",
      "services": ["user:com.example.backup"],
      "checks": [{ "name": "Web", "url": "launchd://com.example.web" }] },
    { "id": "this", "name": "This computer", "target": "local" }
  ],
  "selected": "studio"
}
```

- `target` is anything `ssh` accepts as a host (an alias from `~/.ssh/config`, `user@host`), or `local` for the computer the client runs on.
- `services` appear in the Control tab with start, stop and restart: `user:<unit>` or `system:<unit>` for systemd, `user:<label>` for a launchd agent on a Mac.
- `checks` appear in the Health tab. URL forms: `http(s)://…` (checked from the host itself, so `127.0.0.1` means the host), `tcp://host:port`, `systemd://unit`, `systemd-user://unit`, `launchd://label`.

## Optional helpers (Linux)

Hostdeck works without these. Each is one script, and each says how to undo it.

- **`helpers/linux/install-monitor.sh`** (no sudo): a small `systemd --user` service that samples temperatures, network totals, Wi-Fi signal and battery every few seconds, checks every 15 seconds whether the internet is reachable (a plain TCP connect to 1.1.1.1, 8.8.8.8 or 9.9.9.9), and keeps 24 hours. With it the Health tab shows thermal history (the average, with a faint band up to the hottest reading), time above 90 °C and a battery card (charge, charging, power draw, health, 24-hour chart), and the Network tab shows daily totals and a Wi-Fi and internet card: signal history and every outage, marked as "Wi-Fi dropped" or "Wi-Fi up, no internet". Run it again to update an installed monitor.

  ```bash
  sh helpers/linux/install-monitor.sh
  ```

- **`helpers/linux/install-desktop-login.sh`** (needs sudo once): adds a **Log in** button for when the host sits at the GDM login screen, for example after a reboot. It turns on GDM automatic login for exactly one login, restarts GDM, turns it off again as soon as the session exists and locks the screen. A `sudoers` rule allows that one root-owned script, with no arguments, and nothing else. A normal boot still asks for the password. Read the script before you install it.

  ```bash
  sudo bash helpers/linux/install-desktop-login.sh
  ```

## Security

- **SSH does all of it.** Hostdeck has no server, daemon or port of its own on the hosts. It can do what your SSH user can do there, no more. It never runs `sudo` with a password; system services fall back to `sudo -n`, which only works if you allowed it.
- **The web client listens on `127.0.0.1` only.** Every start makes a new random token. The browser gets it in the URL fragment (which is never sent over the network) and sends it back in a header on every request. Requests with a wrong token, or a `Host` header other than localhost (DNS rebinding), are refused. Actions are a fixed list with a fixed number of arguments; the page can't run arbitrary commands. The page has a strict Content Security Policy and loads nothing from other sites.
- **Host names are validated** before they reach `ssh` (letters, digits, `.`, `_`, `@`, `-`), so a hosts file can't smuggle in SSH options.
- **No telemetry.** Neither client talks to anything but your hosts.

If you want to reach your machines away from home, put them on a private network such as Tailscale or WireGuard rather than opening SSH to the internet.

## Project layout

```
agent/linux/     control.sh, health.py, network.py, usb.py, storage.py   (piped to Linux hosts)
agent/macos/     control.sh, health.js, usb.js               (piped to Mac hosts)
android/         the Kotlin + Jetpack Compose Android app and build.sh
ios/             the Swift + SwiftUI iOS and iPadOS app (Hostdeck.xcodeproj, pure-Swift SSH2) and build.sh
macos/           the SwiftUI Mac app (Swift package, no Xcode project) and build.sh
web/             hostdeck.py (stdlib Python server) and ui/ (vanilla JS, no build step)
helpers/linux/   the optional monitor and login helpers
site/            the website, deployed to GitHub Pages
```

The native apps embed the agent scripts at build time (`macos/gen-agent.py` and `ios/gen-agent.py` write `AgentFiles.swift`; `android/` syncs `agent/` into its assets via Gradle); the web client reads them from `agent/`.

### Adding an OS

An agent is a bash script that defines `hd`, answers `hd status` with `key=value` lines ending in `end=1`, and lists what it supports in `caps=`. Look at `agent/macos/control.sh` for a compact example. Windows hosts (through OpenSSH and PowerShell) would be a welcome contribution.

## Contributing

Issues and pull requests are welcome. Please test against a real host of the OS you changed, and keep the agents free of anything that has to be installed on the host.

## License

[MIT](LICENSE)
