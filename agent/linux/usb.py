import glob, json, os, re, subprocess, time

def run(cmd, timeout=5):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout
    except Exception:
        return 1, ""

def read_f(path):
    try:
        return open(path).read().strip()
    except Exception:
        return ""

CLASS_MAP = {
    "00": "Device", "01": "Audio", "02": "Network/Comm", "03": "HID (Keyboard/Mouse)",
    "06": "Imaging", "07": "Printer", "08": "Mass Storage", "09": "USB Hub",
    "0a": "CDC-Data", "0e": "Video/Camera", "e0": "Wireless/Bluetooth", "ef": "Misc", "ff": "Vendor",
}

SPEED_MAP = {
    "1.5": "USB 1.0 (1.5 Mbps)", "12": "USB 1.1 (12 Mbps)", "480": "USB 2.0 (480 Mbps)",
    "5000": "USB 3.0 (5 Gbps)", "10000": "USB 3.2 (10 Gbps)", "20000": "USB 3.2x2 (20 Gbps)",
}

# Map (bus, devnum) and vid:pid from lsusb for full human names
lsusb_names = {}
vidpid_names = {}
rc, out = run(["lsusb"], timeout=3)
if rc == 0:
    for line in out.splitlines():
        m = re.match(r"^Bus (\d+) Device (\d+): ID ([0-9a-fA-F]{4}):([0-9a-fA-F]{4})\s*(.*)$", line)
        if m:
            nm = m.group(5).strip()
            lsusb_names[(int(m.group(1)), int(m.group(2)))] = nm
            if nm:
                vidpid_names[f"{m.group(3).lower()}:{m.group(4).lower()}"] = nm

connected = []
for devdir in sorted(glob.glob("/sys/bus/usb/devices/*")):
    base = os.path.basename(devdir)
    if ":" in base:
        continue
    vid = read_f(os.path.join(devdir, "idVendor"))
    pid = read_f(os.path.join(devdir, "idProduct"))
    if not vid or not pid:
        continue
    busnum = read_f(os.path.join(devdir, "busnum"))
    devnum = read_f(os.path.join(devdir, "devnum"))
    mfr = read_f(os.path.join(devdir, "manufacturer"))
    prod = read_f(os.path.join(devdir, "product"))
    serial = read_f(os.path.join(devdir, "serial"))
    spd_raw = read_f(os.path.join(devdir, "speed"))
    cls = read_f(os.path.join(devdir, "bDeviceClass")).lower()

    # If device class is 00, inspect first interface class
    if cls in ("00", ""):
        ifaces = sorted(glob.glob(os.path.join(devdir, f"{base}:*")))
        if ifaces:
            cls = read_f(os.path.join(ifaces[0], "bInterfaceClass")).lower()

    is_hub = (cls == "09" or vid.lower() == "1d6b")
    b_i = int(busnum) if busnum.isdigit() else 0
    d_i = int(devnum) if devnum.isdigit() else 0
    ls_name = lsusb_names.get((b_i, d_i), "")
    display_name = prod or ls_name or f"{vid}:{pid}"
    if ls_name and prod and prod.lower() not in ls_name.lower():
        display_name = f"{prod} ({ls_name})"
    elif ls_name and not prod:
        display_name = ls_name

    connected.append({
        "bus": busnum.zfill(3),
        "dev_num": devnum.zfill(3),
        "vendor_id": vid,
        "product_id": pid,
        "name": display_name,
        "manufacturer": mfr,
        "product": prod,
        "serial": serial,
        "speed": SPEED_MAP.get(spd_raw, f"{spd_raw} Mbps" if spd_raw else ""),
        "device_class": CLASS_MAP.get(cls, cls or "Unknown"),
        "is_hub": is_hub,
        "port_path": base,
    })

# Last 24h USB connect/disconnect events from kernel journal
events = []
rc, jout = run(["journalctl", "-k", "--since", "24 hours ago", "--no-pager", "-o", "short-unix"], timeout=5)
if rc == 0:
    port_info = {}  # port -> {vendor_id, product_id, name, manufacturer, serial}
    pending = None
    for line in jout.splitlines():
        m = re.match(r"^(\d+\.\d+)\s+\S+\s+kernel:\s+usb\s+([0-9.-]+):\s+(.*)$", line)
        if not m:
            continue
        ts = float(m.group(1))
        port = m.group(2)
        msg = m.group(3)

        if port.startswith("usb"):
            continue  # skip root hub messages

        found = re.search(r"New USB device found, idVendor=([0-9a-fA-F]+), idProduct=([0-9a-fA-F]+)", msg)
        if found:
            vid, pid = found.group(1), found.group(2)
            known = vidpid_names.get(f"{vid.lower()}:{pid.lower()}", "")
            ev = {
                "timestamp": round(ts, 1),
                "action": "connected",
                "port": port,
                "vendor_id": vid,
                "product_id": pid,
                "name": known or f"USB {vid}:{pid}",
                "manufacturer": "",
                "serial": "",
            }
            events.append(ev)
            pending = ev
            port_info[port] = ev
        elif pending and pending["port"] == port and (ts - pending["timestamp"]) < 3.0:
            if msg.startswith("Product:"):
                val = msg.split(":", 1)[1].strip()
                pending["name"] = val
            elif msg.startswith("Manufacturer:"):
                pending["manufacturer"] = msg.split(":", 1)[1].strip()
            elif msg.startswith("SerialNumber:"):
                pending["serial"] = msg.split(":", 1)[1].strip()
        elif "USB disconnect" in msg:
            prev = port_info.get(port, {})
            events.append({
                "timestamp": round(ts, 1),
                "action": "disconnected",
                "port": port,
                "vendor_id": prev.get("vendor_id", ""),
                "product_id": prev.get("product_id", ""),
                "name": prev.get("name", f"USB device on port {port}"),
                "manufacturer": prev.get("manufacturer", ""),
                "serial": prev.get("serial", ""),
            })

events.sort(key=lambda e: e["timestamp"], reverse=True)
print(json.dumps({
    "connected": connected,
    "events_24h": events[:100],
    "checked_at": round(time.time(), 1),
}, separators=(",", ":")))
