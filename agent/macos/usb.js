// Hostdeck USB view for macOS hosts, run with `osascript -l JavaScript`.
// Lists connected USB devices from System Information. macOS keeps no simple
// connect/disconnect history, so events_24h is empty here.

ObjC.import("Foundation");
const app = Application.currentApplication();
app.includeStandardAdditions = true;
function sh(cmd) {
  try { return app.doShellScript(cmd, { alteringLineEndings: false }); } catch (e) { return ""; }
}

let data = {};
for (const type of ["SPUSBHostDataType", "SPUSBDataType"]) {
  try { data = JSON.parse(sh(`system_profiler -json ${type} 2>/dev/null`) || "{}"); } catch (e) { data = {}; }
  if ((data[type] || []).length) { data = data[type]; break; }
}
if (!Array.isArray(data)) data = [];

// Older macOS uses vendor_id/product_id/serial_num; newer uses USBDeviceKey... names.
function pick(o, ...names) {
  for (const k of Object.keys(o)) {
    const lk = k.toLowerCase().replace(/[^a-z]/g, "");
    if (names.some((n) => lk.endsWith(n))) return String(o[k]);
  }
  return "";
}
function hex(v) {
  const m = String(v).match(/0x([0-9a-f]+)/i);
  return m ? m[1].toLowerCase().padStart(4, "0").slice(-4) : String(v);
}
const connected = [];
function walk(items, bus) {
  for (const it of items || []) {
    const vid = pick(it, "vendorid");
    if (vid) {
      const loc = pick(it, "locationid");
      const name = pick(it, "productname") || it._name || "USB device";
      const mfr = pick(it, "vendorname", "manufacturer") || (vid.match(/\((.*)\)/) || [])[1] || "";
      const lower = name.toLowerCase();
      connected.push({
        bus: String(bus).padStart(3, "0"), dev_num: "", vendor_id: hex(vid), product_id: hex(pick(it, "productid")),
        name, manufacturer: mfr, product: name, serial: pick(it, "serialnumber", "serialnum"),
        speed: pick(it, "linkspeed", "speed"), device_class: lower.includes("hub") ? "USB Hub" : "Device",
        is_hub: lower.includes("hub"), port_path: loc,
      });
    }
    walk(it._items, bus);
  }
}
data.forEach((b, i) => walk(b._items, i + 1));

JSON.stringify({ connected, events_24h: [], checked_at: Math.round(Date.now() / 100) / 10 });
