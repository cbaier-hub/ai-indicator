"""Backend tests against the captured fixtures. Run: python3 -m unittest discover -s tests"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIX = ROOT / "tests/fixtures"
sys.path.insert(0, str(ROOT / "backend"))
import agent_monitor as am  # noqa: E402


class Tmp(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)


class HookTest(Tmp):
    def hook(self, agent, name):
        fx = json.loads((FIX / "hooks" / f"{agent}-{name}.json").read_text())
        env = {"PATH": os.environ["PATH"], "AGENT_MONITOR_DIR": str(self.tmp), **fx["env"]}
        r = subprocess.run([ROOT / "backend/agent-hook", agent], input=json.dumps(fx["input"]),
                           env=env, capture_output=True, text=True)
        self.assertEqual((r.returncode, r.stdout), (0, ""))
        f = self.tmp / "sessions" / f"{agent}-{fx['input']['session_id']}.json"
        return json.loads(f.read_text()) if f.exists() else None

    def test_claude_lifecycle(self):
        s = self.hook("claude", "SessionStart-startup")
        self.assertEqual(s["status"], "idle")
        self.assertEqual((s["pid"], s["kitty_window_id"], s["project"]), (54024, 1, "test"))
        self.assertEqual(s["kitty_listen_on"], "unix:/tmp/kitty-46980")
        started = s["started_at"]
        steps = [("UserPromptSubmit", "working"), ("PreToolUse", "working"), ("PermissionRequest", "waiting"),
                 ("Notification", "waiting"), ("PostToolUse", "working"), ("Stop", "done"), ("SubagentStop", "done")]
        for event, want in steps:
            s = self.hook("claude", event)
            self.assertEqual(s["status"], want, event)
            self.assertEqual(s["started_at"], started)
        self.assertIsNone(self.hook("claude", "SessionEnd-prompt_input_exit"))

    def test_status_since_only_changes_on_transition(self):
        f = self.tmp / "sessions"
        self.hook("claude", "UserPromptSubmit")
        path = next(f.iterdir())
        s = json.loads(path.read_text())
        path.write_text(json.dumps({**s, "status_since": 1}))
        self.assertEqual(self.hook("claude", "PreToolUse")["status_since"], 1)
        self.assertNotEqual(self.hook("claude", "Stop")["status_since"], 1)

    def test_codex_ignores_daemon_env(self):
        s = self.hook("codex", "PermissionRequest")
        self.assertEqual(s["status"], "waiting")
        self.assertEqual((s["pid"], s["kitty_window_id"], s["kitty_listen_on"]), (None, None, None))

    def test_garbage_input_is_silent(self):
        r = subprocess.run([ROOT / "backend/agent-hook", "claude"], input="not json",
                           env={**os.environ, "AGENT_MONITOR_DIR": str(self.tmp)}, capture_output=True, text=True)
        self.assertEqual((r.returncode, r.stdout, r.stderr), (0, "", ""))


class StatuslineTest(Tmp):
    def run_sl(self, fixture):
        return subprocess.run([ROOT / "backend/agent-monitor-statusline", "cat"],
                              input=(FIX / fixture).read_text(), capture_output=True, text=True,
                              env={**os.environ, "AGENT_MONITOR_CACHE": str(self.tmp)})

    def test_mirrors_rate_limits_and_passes_input_through(self):
        r = self.run_sl("statusline.json")
        self.assertEqual(json.loads(r.stdout), json.loads((FIX / "statusline.json").read_text()))
        u = json.loads((self.tmp / "claude-usage.json").read_text())
        self.assertEqual(u["five_hour"], json.loads((FIX / "statusline.json").read_text())["rate_limits"]["five_hour"])

    def test_no_rate_limits_keeps_cache_untouched(self):
        self.run_sl("statusline-no-rate-limits.json")
        self.assertFalse((self.tmp / "claude-usage.json").exists())


class MonitorTest(Tmp):
    def setUp(self):
        super().setUp()
        (self.tmp / "sessions").mkdir()
        for attr, val in (("STATE_DIR", self.tmp), ("CACHE_DIR", self.tmp), ("CODEX_HOME", self.tmp)):
            orig = getattr(am, attr)
            setattr(am, attr, val)
            self.addCleanup(setattr, am, attr, orig)

    def session(self, agent, sid, **kw):
        s = {"agent": agent, "session_id": sid, "status": "idle", "cwd": "/p", "pid": None, "started_at": 0, **kw}
        (self.tmp / "sessions" / f"{agent}-{sid}.json").write_text(json.dumps(s))

    def test_dead_claude_session_is_removed(self):
        self.session("claude", "alive", pid=os.getpid(), started_at=2)
        (self.tmp / "sessions" / "broken.json").write_text("{")
        orig = am.comm
        am.comm = lambda pid: "claude" if pid == os.getpid() else None
        self.addCleanup(setattr, am, "comm", orig)
        self.session("claude", "dead", pid=999999999)
        self.assertEqual([s["session_id"] for s in am.load_sessions()], ["alive"])
        self.assertEqual(sorted(p.name for p in (self.tmp / "sessions").iterdir()), ["broken.json", "claude-alive.json"])

    def test_codex_sessions_pair_with_newest_tuis_by_cwd(self):
        self.session("codex", "old", started_at=1)
        self.session("codex", "new", started_at=5)
        self.session("codex", "elsewhere", cwd="/q")
        tuis = [{"pid": 7, "cwd": "/p", "start": 1, "started_at": 1, "kitty_window_id": 3, "kitty_listen_on": "unix:/tmp/kitty-1"}]
        out = am.load_sessions(tuis)
        self.assertEqual([(s["session_id"], s["pid"], s["kitty_window_id"]) for s in out], [("new", 7, 3)])
        self.assertEqual([p.name for p in (self.tmp / "sessions").iterdir()], ["codex-new.json"])

    def test_codex_tui_without_session_is_idle_placeholder(self):
        self.session("codex", "s", started_at=5)
        tuis = [{"pid": 7, "cwd": "/p", "start": 1, "started_at": 1, "kitty_window_id": 3, "kitty_listen_on": None},
                {"pid": 8, "cwd": "/p", "start": 2, "started_at": 2, "kitty_window_id": 4, "kitty_listen_on": None},
                {"pid": 9, "cwd": "/q/r", "start": 3, "started_at": 3, "kitty_window_id": 5, "kitty_listen_on": None}]
        out = am.load_sessions(tuis)
        self.assertEqual([(s["session_id"], s["pid"], s["status"], s["cwd"]) for s in out],
                         [("pid-7", 7, "idle", "/p"), ("pid-9", 9, "idle", "/q/r"), ("s", 8, "idle", "/p")])

    def test_codex_usage_maps_by_window_minutes(self):
        d = self.tmp / "sessions/2026/10/18"
        d.mkdir(parents=True)
        lines = (FIX / "rollout-tail.jsonl").read_text().splitlines()
        swapped = json.loads(lines[0])
        rl = swapped["payload"]["rate_limits"]
        rl["primary"], rl["secondary"] = rl["secondary"], rl["primary"]
        (d / "rollout-x.jsonl").write_text("\n".join(lines[:-1] + [json.dumps(swapped), lines[-1]]) + "\n")
        u = am.codex_usage(now=0)
        self.assertEqual((u["five_hour"]["used"], u["seven_day"]["used"]), (1.0, 0.0))
        self.assertEqual(am.codex_usage(now=1792351438)["five_hour"],
                         {"used": 0.0, "resets_at": None, "estimated": True})

    def test_claude_usage_from_cache(self):
        (self.tmp / "claude-usage.json").write_text(json.dumps({
            "five_hour": {"used_percentage": 12, "resets_at": 100},
            "seven_day": {"used_percentage": 2, "resets_at": 900}, "updated_at": 50}))
        u = am.claude_usage(now=200)
        self.assertEqual(u["five_hour"], {"used": 0.0, "resets_at": None, "estimated": True})
        self.assertEqual(u["seven_day"], {"used": 2.0, "resets_at": 900, "estimated": False})


if __name__ == "__main__":
    unittest.main()
