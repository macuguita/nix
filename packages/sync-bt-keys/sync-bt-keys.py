#!/usr/bin/env python3
r"""Sync Bluetooth BR/EDR link keys between BlueZ (Linux) and a mounted Windows install.

Linux keys live in  $BT_DIR/<adapter>/<device>/info        ([LinkKey] Key=...)
Windows keys live in SYSTEM hive: ControlSet00N\Services\BTHPORT\Parameters\Keys\<adapter>
Both store the 16 bytes in the same order; only the spelling differs.

Run as root with Windows shut down completely (no hibernation, no Fast Startup).
Every file is backed up before it is changed.

Env overrides (mainly for testing): BT_DIR, SYSTEM_HIVE, BACKUP_DIR, NO_SYSTEMCTL=1
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

BT_DIR = os.environ.get("BT_DIR", "/var/lib/bluetooth")
SYSTEM_HIVE = os.environ.get("SYSTEM_HIVE", "/mnt/windows/Windows/System32/config/SYSTEM")
BACKUP_DIR = os.environ.get("BACKUP_DIR", "/var/lib/sync-bt-keys/backups")
NO_SYSTEMCTL = os.environ.get("NO_SYSTEMCTL") == "1"
PREFIX = "HKEY_LOCAL_MACHINE\\SYSTEM"

MAC_RE = re.compile(r"^([0-9A-F]{2}:){5}[0-9A-F]{2}$", re.I)
KEY_RE = re.compile(r"^[0-9A-F]{32}$")
SECTION_RE = re.compile(r"^\[(.*)\]$")


class SyncError(Exception):
    pass


def short(mac):
    """'AA:BB:...' -> 'aabb...', the way Windows names adapters and devices."""
    return mac.replace(":", "").lower()


def linux_devices(adapter):
    """Return {short_mac: (info_path, key or None)} for every BlueZ device."""
    devices = {}
    base = os.path.join(BT_DIR, adapter)
    for name in sorted(os.listdir(base)):
        info = os.path.join(base, name, "info")
        if not MAC_RE.match(name) or not os.path.isfile(info):
            continue
        section = key = None
        with open(info) as f:
            for line in f:
                line = line.strip()
                m = SECTION_RE.match(line)
                if m:
                    section = m.group(1)
                elif section == "LinkKey" and line.startswith("Key="):
                    key = line[4:].strip().upper()
        if key is not None and not KEY_RE.match(key):
            raise SyncError(f"malformed link key in {info}")
        devices[short(name)] = (info, key)
    return devices


def export_key(hive, path):
    """Export a registry key. Return {section_path_lower: [value lines]}.

    Raises unless the export really contains the requested key: a failed read
    must never be mistaken for "Windows has no keys".
    """
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "export.reg")
        r = subprocess.run(
            ["reged", "-x", hive, PREFIX, path, out],
            capture_output=True, text=True, errors="replace",
        )
        try:
            with open(out, errors="replace") as f:
                text = f.read()
        except FileNotFoundError:
            text = ""

    # Long hex values continue on the next line after a trailing backslash.
    text = re.sub(r",\\\r?\n\s*", ",", text)
    sections = {}
    current = None
    for line in text.splitlines():
        line = line.strip()
        m = SECTION_RE.match(line)
        if m:
            name = m.group(1)[len(PREFIX):].strip("\\").lower()
            current = sections.setdefault(name, [])
        elif line and current is not None:
            current.append(line)

    wanted = path.lower()
    if not any(s == wanted or s.startswith(wanted + "\\") for s in sections):
        raise SyncError(
            f"could not read {path} from {hive}\n{(r.stdout + r.stderr).strip()}"
        )
    return sections


def keys_path(hive):
    """Registry path of the Bluetooth keys in the control set Windows boots."""
    for line in export_key(hive, "Select").get("select", []):
        m = re.match(r'"Current"=dword:([0-9a-f]{8})$', line, re.I)
        if m:
            number = int(m.group(1), 16)
            return f"ControlSet{number:03d}\\Services\\BTHPORT\\Parameters\\Keys"
    raise SyncError("could not determine the current control set of the Windows hive")


def windows_keys(sections, path, adapter):
    """Return {short_mac: key} for an adapter, or None if Windows never saw it."""
    lines = sections.get(f"{path}\\{short(adapter)}".lower())
    if lines is None:
        return None
    keys = {}
    for line in lines:
        # Other values (MasterIRK, …) don't have a MAC address as their name.
        m = re.match(r'"([0-9a-f]{12})"=hex:([0-9a-f,]+)$', line, re.I)
        if not m:
            continue
        key = m.group(2).replace(",", "").upper()
        if not KEY_RE.match(key):
            raise SyncError(f"unexpected key length in Windows for device {m.group(1)}")
        keys[m.group(1).lower()] = key
    return keys


def reg_value(key):
    """'00C4...' -> 'hex:00,c4,...' (same byte order)."""
    return "hex:" + ",".join(key[i:i + 2] for i in range(0, len(key), 2)).lower()


def backup(source, backup_root, name):
    target = os.path.join(backup_root, name)
    shutil.copy2(source, target)
    os.chmod(target, 0o600)
    return target


def write_windows(path, updates, backup_root):
    """updates: {adapter: {short_mac: key}}. All or nothing: restores on failure."""
    saved = backup(SYSTEM_HIVE, backup_root, "SYSTEM")
    lines = ["Windows Registry Editor Version 5.00", ""]
    for adapter, keys in updates.items():
        lines.append(f"[{PREFIX}\\{path}\\{short(adapter)}]")
        lines += [f'"{dev}"={reg_value(key)}' for dev, key in sorted(keys.items())]
        lines.append("")
    try:
        with tempfile.TemporaryDirectory() as tmp:
            reg = os.path.join(tmp, "import.reg")
            with open(reg, "w") as f:
                f.write("\n".join(lines) + "\n")
            # -N -E keeps the hive at its original size. reged's exit status is
            # not a plain success flag, so read the keys back instead.
            r = subprocess.run(
                ["reged", "-N", "-E", "-I", "-C", SYSTEM_HIVE, PREFIX, reg],
                capture_output=True, text=True, errors="replace",
            )
        sections = export_key(SYSTEM_HIVE, path)
        for adapter, keys in updates.items():
            now = windows_keys(sections, path, adapter) or {}
            if any(now.get(dev) != key for dev, key in keys.items()):
                raise SyncError(
                    f"reged did not store the keys\n{(r.stdout + r.stderr).strip()}"
                )
    except BaseException:
        shutil.copyfile(saved, SYSTEM_HIVE)
        print(f"Windows hive restored from {saved}", file=sys.stderr)
        raise


def with_link_key(content, key):
    """Return the info file with the link key set, keeping Type and PINLength."""
    section = re.search(r"^\[LinkKey\][^\n]*(?:\n(?!\[)[^\n]*)*", content, re.M)
    if not section:
        return content.rstrip("\n") + f"\n\n[LinkKey]\nKey={key}\nType=4\nPINLength=0\n"
    body, found = re.subn(r"^Key=.*$", f"Key={key}", section.group(0), flags=re.M)
    if not found:
        body = body.replace("\n", f"\nKey={key}\n", 1) if "\n" in body else f"{body}\nKey={key}"
    return content[: section.start()] + body + content[section.end():]


def write_linux(info, key, backup_root):
    backup(info, backup_root, "-".join(info.split(os.sep)[-3:]))
    with open(info) as f:
        content = f.read()
    stat = os.stat(info)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(info), prefix=".info-")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(with_link_key(content, key))
        os.chmod(tmp, stat.st_mode & 0o777)
        if os.geteuid() == 0:
            os.chown(tmp, stat.st_uid, stat.st_gid)
        os.replace(tmp, info)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def check_windows_writable():
    # <root>/Windows/System32/config/SYSTEM -> <root>/hiberfil.sys
    root = SYSTEM_HIVE
    for _ in range(4):
        root = os.path.dirname(root)
    try:
        with open(os.path.join(root, "hiberfil.sys"), "rb") as f:
            hibernated = f.read(4).lower() == b"hibr"
    except FileNotFoundError:
        hibernated = False
    if hibernated:
        raise SyncError(
            "Windows is hibernated (or used Fast Startup). Boot it, run "
            "`shutdown /s /t 0`, and try again."
        )
    if not os.access(SYSTEM_HIVE, os.W_OK):
        raise SyncError(f"{SYSTEM_HIVE} is not writable (partition mounted read-only?)")


def systemctl(action):
    if NO_SYSTEMCTL:
        return
    if subprocess.run(["systemctl", action, "bluetooth"]).returncode != 0:
        raise SyncError(f"`systemctl {action} bluetooth` failed")


def parse_args():
    parser = argparse.ArgumentParser(
        prog="sync-bt-keys",
        description="Copy Bluetooth BR/EDR link keys between BlueZ and Windows. "
        "Keys present on only one side are copied to the other.",
        allow_abbrev=False,
    )
    parser.add_argument(
        "--prefer", choices=["linux", "windows"], help="which key wins a conflict"
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="show what would change, change nothing"
    )
    return parser.parse_args()


def plan(path, sections, prefer):
    """Compare both sides. Return (windows updates, linux updates, conflicts left)."""
    adapters = sorted(
        n for n in os.listdir(BT_DIR)
        if MAC_RE.match(n) and os.path.isdir(os.path.join(BT_DIR, n))
    )
    if not adapters:
        raise SyncError(f"no Bluetooth adapters found in {BT_DIR}")

    win_updates = {}  # adapter -> {short_mac: key}
    lin_updates = {}  # info path -> key
    unresolved = 0
    for adapter in adapters:
        win = windows_keys(sections, path, adapter)
        if win is None:
            print(f"  {adapter}: Windows has never paired with this adapter, skipping")
            continue
        lin = linux_devices(adapter)
        for dev in sorted(set(lin) | set(win)):
            info, l = lin.get(dev, (None, None))
            w = win.get(dev)
            label = f"  {adapter} {dev}:"
            if l and w and l == w:
                print(label, "in sync")
            elif l and w:
                mirrored = bytes.fromhex(l) == bytes.fromhex(w)[::-1]
                note = " (byte-reversed copies; an old version of this script did that)"
                print(label, "CONFLICT" + (note if mirrored else ""))
                if prefer == "linux":
                    win_updates.setdefault(adapter, {})[dev] = l
                    print(label, "-> Windows gets the Linux key")
                elif prefer == "windows":
                    lin_updates[info] = w
                    print(label, "-> Linux gets the Windows key")
                else:
                    unresolved += 1
            elif l:
                print(label, "only on Linux -> Windows gets it")
                win_updates.setdefault(adapter, {})[dev] = l
            elif w and info:
                print(label, "only on Windows -> Linux gets it")
                lin_updates[info] = w
            elif w:
                print(label, "unknown to Linux; pair it here once, then sync again")
    return win_updates, lin_updates, unresolved


def run(args):
    if not os.access(BT_DIR, os.R_OK | os.X_OK):
        raise SyncError(f"cannot read {BT_DIR}: run with sudo")
    if not os.path.isfile(SYSTEM_HIVE):
        raise SyncError(f"{SYSTEM_HIVE} not found: is the Windows partition mounted?")

    path = keys_path(SYSTEM_HIVE)
    win_updates, lin_updates, unresolved = plan(
        path, export_key(SYSTEM_HIVE, path), args.prefer
    )

    if args.dry_run:
        print("Dry run: nothing changed.")
    elif win_updates or lin_updates:
        if win_updates:
            check_windows_writable()
        os.makedirs(BACKUP_DIR, mode=0o700, exist_ok=True)
        backup_root = tempfile.mkdtemp(
            dir=BACKUP_DIR, prefix=time.strftime("%Y%m%d-%H%M%S-")
        )
        print(f"Backups in {backup_root}")
        if win_updates:
            write_windows(path, win_updates, backup_root)
            print(f"Wrote {sum(map(len, win_updates.values()))} key(s) to Windows")
        if lin_updates:
            # bluetoothd rewrites info files on exit, so it must be stopped.
            systemctl("stop")
            try:
                for info, key in lin_updates.items():
                    write_linux(info, key, backup_root)
            finally:
                systemctl("start")
            print(f"Wrote {len(lin_updates)} key(s) to BlueZ")
        print("Sync complete.")
    elif not unresolved:
        print("Nothing to change.")

    if unresolved:
        print(f"{unresolved} conflict(s) left: rerun with --prefer linux|windows")
        return 1
    return 0


def main():
    args = parse_args()
    try:
        sys.exit(run(args))
    except (SyncError, OSError) as error:
        sys.exit(f"ERROR: {error}")


if __name__ == "__main__":
    main()
