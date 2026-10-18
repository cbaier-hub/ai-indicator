#!/usr/bin/env python3
"""agent-monitor: collect agent session status and usage for the panel widgets.

  agent-monitor status [--json]   print the current state as JSON (see .docs/agent-monitor-konzept.md §4.2)
  agent-monitor focus <session>   raise the kitty window of a session
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

STATE_DIR = Path(os.environ.get("AGENT_MONITOR_DIR")
                 or Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "agent-monitor")
CACHE_DIR = Path(os.environ.get("AGENT_MONITOR_CACHE") or Path.home() / ".cache/agent-monitor")
CODEX_HOME = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
PROC = Path("/proc")


def read_json(path):
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return None


def comm(pid):
    try:
        return (PROC / str(pid) / "comm").read_text().strip()
    except OSError:
        return None


def boot_time():
    try:
        return next(int(l.split()[1]) for l in (PROC / "stat").read_text().splitlines() if l.startswith("btime "))
    except (OSError, StopIteration, ValueError):
        return 0


def codex_tuis():
    """Interactive codex processes (with a tty; the app-server daemon has none), oldest first."""
    tuis = []
    btime, hz = boot_time(), os.sysconf("SC_CLK_TCK")
    for p in PROC.iterdir():
        if not p.name.isdigit() or comm(p.name) != "codex":
            continue
        try:
            stat = (p / "stat").read_text().rsplit(")", 1)[1].split()
            if int(stat[4]) == 0:  # tty_nr
                continue
            env = dict(kv.split("=", 1) for kv in (p / "environ").read_text().split("\0") if "=" in kv)
            tuis.append({"pid": int(p.name), "cwd": os.readlink(p / "cwd"), "start": int(stat[19]),
                         "started_at": btime + int(stat[19]) // hz,
                         "kitty_window_id": int(env["KITTY_WINDOW_ID"]) if "KITTY_WINDOW_ID" in env else None,
                         "kitty_listen_on": env.get("KITTY_LISTEN_ON")})
        except (OSError, ValueError, IndexError):
            continue  # process vanished or not ours
    return sorted(tuis, key=lambda t: t["start"])


def load_sessions(tuis=None):
    """Read session files, drop dead ones (and delete their files). Sorted by start."""
    files = {}
    for f in (STATE_DIR / "sessions").glob("*.json"):
        s = read_json(f)
        if s and s.get("session_id"):
            files[f] = s

    alive = {}
    for f, s in files.items():
        if s.get("agent") == "claude" and comm(s.get("pid")) == "claude":
            alive[f] = s

    # Codex hooks run in a shared daemon, so match sessions to TUI processes by cwd:
    # the n newest sessions in a cwd belong to the n newest TUIs running there.
    # ponytail: two codex sessions in one directory are paired by start order, may swap kitty windows.
    # Codex only creates the thread (and fires SessionStart) on the first prompt, so a TUI without
    # a session yet is reported as an idle placeholder.
    codex = [(f, s) for f, s in files.items() if s.get("agent") == "codex"]
    tuis = codex_tuis() if tuis is None else tuis
    placeholders = []
    for cwd in {s.get("cwd") for _, s in codex} | {t["cwd"] for t in tuis}:
        here = [t for t in tuis if t["cwd"] == cwd]
        sessions = sorted((x for x in codex if x[1].get("cwd") == cwd), key=lambda x: x[1].get("started_at", 0))
        for (f, s), t in zip(reversed(sessions), reversed(here)):
            s.update(pid=t["pid"], kitty_window_id=t["kitty_window_id"], kitty_listen_on=t["kitty_listen_on"])
            alive[f] = s
        for t in here[:max(0, len(here) - len(sessions))]:
            placeholders.append({"agent": "codex", "session_id": f"pid-{t['pid']}", "status": "idle", "cwd": cwd,
                                 "project": cwd.rstrip("/").split("/")[-1], "pid": t["pid"],
                                 "kitty_window_id": t["kitty_window_id"], "kitty_listen_on": t["kitty_listen_on"],
                                 "started_at": t["started_at"], "status_since": t["started_at"],
                                 "updated_at": t["started_at"]})

    for f in files.keys() - alive.keys():
        f.unlink(missing_ok=True)
    return sorted([*alive.values(), *placeholders], key=lambda s: s.get("started_at", 0))


def window(used, resets_at, now):
    if resets_at and resets_at <= now:
        return {"used": 0.0, "resets_at": None, "estimated": True}
    return {"used": float(used), "resets_at": resets_at, "estimated": False}


def claude_usage(now):
    u = read_json(CACHE_DIR / "claude-usage.json")
    if not u:
        return None
    return {**{k: window(u[k]["used_percentage"], u[k].get("resets_at"), now)
               for k in ("five_hour", "seven_day") if u.get(k)},
            "updated_at": u.get("updated_at")}


def tail_lines(path, size=1 << 20):
    # ponytail: only the last 1 MiB is read; a rate_limits event further back is missed.
    with open(path, "rb") as fh:
        fh.seek(max(0, os.fstat(fh.fileno()).st_size - size))
        return fh.read().decode(errors="replace").splitlines()


def codex_usage(now, max_files=5):
    files = sorted((CODEX_HOME / "sessions").glob("*/*/*/rollout-*.jsonl"),
                   key=lambda p: p.stat().st_mtime, reverse=True)
    names = {300: "five_hour", 10080: "seven_day"}
    for path in files[:max_files]:
        for line in reversed(tail_lines(path)):
            if '"rate_limits"' not in line:
                continue
            try:
                limits = json.loads(line)["payload"]["rate_limits"]
            except (ValueError, KeyError, TypeError):
                continue
            if not limits:
                continue
            out = {}
            for slot in ("primary", "secondary"):
                w = limits.get(slot) or {}
                if w.get("window_minutes") in names:  # slots can swap: map by window length
                    out[names[w["window_minutes"]]] = window(w["used_percent"], w.get("resets_at"), now)
            out["updated_at"] = int(path.stat().st_mtime)
            return out
    return None


def status():
    now = int(time.time())
    return {"generated_at": now, "sessions": load_sessions(),
            "usage": {"claude": claude_usage(now), "codex": codex_usage(now)}}


def focus(session_id):
    s = next((s for s in load_sessions() if s["session_id"] == session_id), None)
    if not s:
        sys.exit(f"unknown session: {session_id}")
    if not (s.get("kitty_listen_on") and s.get("kitty_window_id")):
        sys.exit("session has no kitty window (kitty remote control off?)")
    r = subprocess.run(["kitten", "@", "--to", s["kitty_listen_on"], "focus-window",
                        "--match", f"id:{s['kitty_window_id']}"], capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stderr.strip() or "kitten focus-window failed")
    pid = ancestor(s.get("pid"), "kitty")
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        hypr_activate(pid)
    else:
        kwin_activate(pid)


def ancestor(pid, name):
    """Nearest process named `name` above pid (inclusive)."""
    while pid and int(pid) > 1:
        if comm(pid) == name:
            return int(pid)
        try:
            pid = int((PROC / str(pid) / "stat").read_text().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            return None
    return None


def kwin_activate(pid):
    """Raise the OS window of pid. Wayland only flags kitty's own activation request as
    'demands attention' (no activation token), but a KWin script may activate any window.
    ponytail: KDE only, matched by pid (one kitty instance per OS window)."""
    if not pid:
        return
    script = STATE_DIR / "focus.js"
    script.write_text("for (const w of workspace.windowList())\n"
                      f"    if (w.pid === {pid}) {{ workspace.activeWindow = w; break; }}\n")
    def kwin(path, method, *args):
        return subprocess.run(["qdbus6", "org.kde.KWin", path, method, *args],
                              capture_output=True, text=True).stdout.strip()
    try:
        kwin("/Scripting", "org.kde.kwin.Scripting.unloadScript", "agent-monitor-focus")
        sid = kwin("/Scripting", "org.kde.kwin.Scripting.loadScript", str(script), "agent-monitor-focus")
        if sid.lstrip("-").isdigit() and int(sid) >= 0:
            kwin(f"/Scripting/Script{sid}", "org.kde.kwin.Script.run")
        kwin("/Scripting", "org.kde.kwin.Scripting.unloadScript", "agent-monitor-focus")
    except FileNotFoundError:
        pass  # no qdbus6: not KDE


def hypr_activate(pid):
    """Hyprland counterpart of kwin_activate (focus_on_activate is off by default).
    Lua configs (0.55+) only take hl.dsp.* dispatchers; legacy configs only the old syntax."""
    if not pid:
        return
    def hypr(*args):
        return subprocess.run(["hyprctl", "dispatch", *args], capture_output=True, text=True).stdout.strip()
    try:
        if hypr(f'hl.dsp.focus({{ window = "pid:{pid}" }})') != "ok":
            hypr("focuswindow", f"pid:{pid}")
    except FileNotFoundError:
        pass


def main(argv):
    if argv[:1] == ["status"]:
        json.dump(status(), sys.stdout)
        print()
    elif argv[:1] == ["focus"] and len(argv) == 2:
        focus(argv[1])
    else:
        sys.exit(__doc__.strip())


if __name__ == "__main__":
    main(sys.argv[1:])
