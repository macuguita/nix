#!/usr/bin/env python3
r"""Sync Bluetooth BR/EDR link keys between BlueZ (Linux) and a mounted Windows install.

Linux keys live in  $BT_DIR/<adapter>/<device>/info        ([LinkKey] Key=...)
Windows keys live in SYSTEM hive: ControlSet001\\Services\\BTHPORT\\Parameters\\Keys\\<adapter>\<device>
Windows stores the 16-byte key byte-reversed compared to BlueZ; this script converts.

Usage:
  sync-bt-keys                 # merge: copy keys that exist on only one side; report conflicts
  sync-bt-keys --prefer linux  # on conflict, Linux key wins (written to Windows)
  sync-bt-keys --prefer windows
  sync-bt-keys --dry-run       # show what would change, change nothing

Env overrides (mainly for testing): BT_DIR, SYSTEM_HIVE, NO_SYSTEMCTL=1
Writes to the Windows hive / BlueZ files require root; uses pkexec when needed.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

BT_DIR = os.environ.get("BT_DIR", "/var/lib/bluetooth")
SYSTEM_HIVE = os.environ.get("SYSTEM_HIVE", "/mnt/windows/Windows/System32/config/SYSTEM")
NO_SYSTEMCTL = os.environ.get("NO_SYSTEMCTL") == "1"
PREFIX = "HKEY_LOCAL_MACHINE\\SYSTEM"
REGED = shutil.which("reged") or "reged"

MAC_RE = re.compile(r"^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$")


def priv(cmd, target=None):
    """Run cmd as root via pkexec if we're not root and the target isn't writable."""
    if os.geteuid() == 0:
        return subprocess.run(cmd, capture_output=True, text=True)
    if target is not None and os.access(target, os.W_OK):
        return subprocess.run(cmd, capture_output=True, text=True)
    return subprocess.run(["pkexec"] + cmd, capture_output=True, text=True)


def adapters():
    out = []
    for name in sorted(os.listdir(BT_DIR)):
        if MAC_RE.match(name) and os.path.isdir(os.path.join(BT_DIR, name)):
            out.append(name)
    return out


def linux_keys(adapter):
    """Return {device_mac_upper: key_hex_upper} from BlueZ info files."""
    keys = {}
    base = os.path.join(BT_DIR, adapter)
    for dev in sorted(os.listdir(base)):
        info = os.path.join(base, dev, "info")
        if not MAC_RE.match(dev) or not os.path.isfile(info):
            continue
        section = None
        with open(info) as f:
            for line in f:
                line = line.strip()
                m = re.match(r"\[(.+)\]", line)
                if m:
                    section = m.group(1)
                    continue
                if section == "LinkKey" and line.startswith("Key="):
                    keys[dev.upper()] = line[4:].strip().upper()
    return keys


def export_windows_keys(adapter):
    """Export the adapter's Keys subkey from the SYSTEM hive to .reg and parse it.

    Returns {device_mac_lower: 'aa,bb,...'} or {} if the subkey doesn't exist.
    """
    win_adapter = adapter.replace(":", "").lower()
    with tempfile.NamedTemporaryFile("w", suffix=".reg", delete=False) as tf:
        reg_path = tf.name
    key = f"\\ControlSet001\\Services\\BTHPORT\\Parameters\\Keys\\{win_adapter}"
    r = subprocess.run(
        [REGED, "-x", SYSTEM_HIVE, PREFIX, key, reg_path],
        capture_output=True, text=True,
    )
    try:
        with open(reg_path) as f:
            raw = f.read()
    except OSError:
        os.unlink(reg_path)
        return {}
    finally:
        if os.path.exists(reg_path):
            os.unlink(reg_path)
    if r.returncode != 0 and "not found" in (r.stdout + r.stderr).lower():
        return {}

    # Join .reg line continuations (lines ending with backslash)
    text = raw.replace("\\\r\n", "").replace("\\\n", "")
    keys = {}
    for m in re.finditer(r'"([0-9a-f]{12})"\s*=\s*hex:([0-9a-fA-F,]+)', text):
        keys[m.group(1)] = m.group(2).lower()
    return keys


def bluez_to_win(key_hex):
    """'00C4...FFE4' -> 'e4,ff,...,00' (byte-reversed, comma-separated)."""
    pairs = [key_hex[i:i + 2] for i in range(0, len(key_hex), 2)]
    return ",".join(reversed(pairs)).lower()


def win_to_bluez(win_hex):
    """'e4,ff,...' -> 'E4FF...' (byte-reversed, upper-case hex)."""
    return "".join(reversed(win_hex.split(","))).upper()


def write_windows(adapter, updates):
    """updates: {device_mac_lower: win_hex}. Import via reged into the offline hive."""
    win_adapter = adapter.replace(":", "").lower()
    lines = [
        "Windows Registry Editor Version 5.00",
        "",
        f"[{PREFIX}\\ControlSet001\\Services\\BTHPORT\\Parameters\\Keys\\{win_adapter}]",
    ]
    for dev, hexval in sorted(updates.items()):
        lines.append(f'"{dev}"=hex:{hexval}')
    with tempfile.NamedTemporaryFile("w", suffix=".reg", delete=False) as tf:
        tf.write("\n".join(lines) + "\n")
        reg_path = tf.name
    os.chmod(reg_path, 0o644)
    r = priv([REGED, "-I", "-C", SYSTEM_HIVE, PREFIX, reg_path], target=SYSTEM_HIVE)
    os.unlink(reg_path)
    # reged exits non-zero even on success; trust its own report
    if "operation SUCCEEDED" not in r.stdout + r.stderr:
        sys.exit(f"ERROR importing into Windows hive: {r.stdout}{r.stderr}")


def set_linux_key(adapter, device, key_hex, dry_run):
    """Set [LinkKey] Key= in the device's info file (append or replace)."""
    info = os.path.join(BT_DIR, adapter, device, "info")
    with open(info) as f:
        content = f.read()
    new_section = f"[LinkKey]\nKey={key_hex}\nType=4\nPINLength=0\n"
    if re.search(r"^\[LinkKey\]", content, re.M):
        content = re.sub(
            r"^\[LinkKey\]\n(?:[^\n\[]*\n)*",
            new_section,
            content,
            count=1,
            flags=re.M,
        )
    else:
        if not content.endswith("\n"):
            content += "\n"
        content += "\n" + new_section
    if dry_run:
        return
    with open(info, "w") as f:
        f.write(content)


def main():
    args = sys.argv[1:]
    dry_run = "--dry-run" in args
    prefer = None
    if "--prefer" in args:
        i = args.index("--prefer")
        prefer = args[i + 1]
        if prefer not in ("linux", "windows"):
            sys.exit("--prefer must be 'linux' or 'windows'")

    adapters_list = adapters()
    if not adapters_list:
        sys.exit(f"No Bluetooth adapters found in {BT_DIR}")

    win_updates = {}   # adapter -> {dev_lower: win_hex}
    lin_updates = {}   # adapter -> {dev_upper: key_hex}
    conflicts = []

    norm = lambda d: d.replace(":", "").lower()
    to_bluez_mac = lambda d: ":".join(d[i:i + 2] for i in range(0, 12, 2)).upper()
    for adapter in adapters_list:
        lin = linux_keys(adapter)
        win = export_windows_keys(adapter)
        lin_by_norm = {norm(d): d for d in lin}
        devices = sorted(set(lin_by_norm) | set(win))
        for dev in devices:
            l = lin.get(lin_by_norm.get(dev, ""))
            w = win.get(dev)
            if l and w:
                if bluez_to_win(l) == w:
                    print(f"  {adapter} {dev}: in sync")
                else:
                    conflicts.append((adapter, dev, l, w))
                    print(f"  {adapter} {dev}: CONFLICT (linux={l} windows={w})")
            elif l and not w:
                print(f"  {adapter} {dev}: only on Linux -> will write to Windows")
                win_updates.setdefault(adapter, {})[dev] = bluez_to_win(l)
            elif w and not l:
                print(f"  {adapter} {dev}: only on Windows -> will write to Linux")
                lin_updates.setdefault(adapter, {})[to_bluez_mac(dev)] = win_to_bluez(w)
            else:
                print(f"  {adapter} {dev}: no key on either side, skipping")

    for adapter, dev, l, w in conflicts:
        if prefer == "linux":
            win_updates.setdefault(adapter, {})[dev] = bluez_to_win(l)
            print(f"  {adapter} {dev}: conflict resolved -> Windows gets Linux key")
        elif prefer == "windows":
            lin_updates.setdefault(adapter, {})[to_bluez_mac(dev)] = win_to_bluez(w)
            print(f"  {adapter} {dev}: conflict resolved -> Linux gets Windows key")
        else:
            print(f"  {adapter} {dev}: conflict NOT resolved (use --prefer linux|windows)")

    if not win_updates and not lin_updates:
        print("All Bluetooth keys already in sync. Nothing to do.")
        return

    if dry_run:
        print("DRY RUN - no changes made.")
        return

    if win_updates:
        for adapter, updates in win_updates.items():
            write_windows(adapter, updates)
            print(f"Wrote {len(updates)} key(s) to Windows hive for adapter {adapter}")

    if lin_updates:
        if not NO_SYSTEMCTL:
            priv(["systemctl", "stop", "bluetooth"])
        try:
            for adapter, updates in lin_updates.items():
                written = 0
                for dev, key in updates.items():
                    info = os.path.join(BT_DIR, adapter, dev, "info")
                    if not os.path.isfile(info):
                        print(f"  WARNING: no info file for {adapter}/{dev}, skipping")
                        continue
                    set_linux_key(adapter, dev, key, dry_run=False)
                    written += 1
                if written:
                    print(f"Wrote {written} key(s) to BlueZ for adapter {adapter}")
        finally:
            if not NO_SYSTEMCTL:
                priv(["systemctl", "start", "bluetooth"])

    print("Sync complete.")


if __name__ == "__main__":
    main()
