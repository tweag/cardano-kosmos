#!/usr/bin/env python3
"""Drive a running Kosmos testnet from scripts or interactively.

  runner.py run SCRIPT       run a script (.ncl, or JSON exported from one)
  runner.py repl             interactive session
  runner.py check QUERY      evaluate one expectation (JSON) against the logs

Exit code of `run`: 0 PASS, 1 FAIL, 2 ERROR, 3 INCONCLUSIVE.
"""
import argparse
import cmd
import json
import os
import shlex
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from script import ERROR, FAIL, INCONCLUSIVE, PASS, Runner, StepFailed, describe  # noqa: E402
from testnet import Testnet, TestnetError  # noqa: E402
from traces import TraceLog  # noqa: E402

EXIT = {PASS: 0, FAIL: 1, ERROR: 2, INCONCLUSIVE: 3}


def load_script(path):
    if path.endswith(".ncl"):
        out = subprocess.run(["nickel", "export", "--format", "json", path],
                             capture_output=True, text=True)
        if out.returncode != 0:
            sys.exit(f"nickel export {path} failed:\n{out.stderr}")
        return json.loads(out.stdout)
    with open(path) as f:
        return json.load(f)


def make_runner(args):
    net = Testnet(args.dir, args.process_compose)
    log = TraceLog(os.path.join(args.dir, "logs"), {n.name: n.port for n in net.nodes})
    return Runner(net, log)


def cmd_run(args):
    script = load_script(args.script)
    try:
        runner = make_runner(args)
    except TestnetError as e:
        print(f"ERROR {e}", file=sys.stderr)
        return EXIT[ERROR]
    report = runner.run(script)
    report_path = args.report or os.path.join(args.dir, "script-report.json")
    with open(report_path, "w") as f:
        json.dump(report, f, indent=2)
    runner.say(f"report: {report_path}")
    return EXIT[report["outcome"]]


def cmd_check(args):
    runner = make_runner(args)
    res = runner.evaluate(json.loads(args.query))
    print(("PASS " if res.ok else "FAIL ") + res.detail)
    return 0 if res.ok else 1


class Repl(cmd.Cmd):
    intro = "Kosmos testnet console. `help` lists the commands, `nodes` the nodes."
    prompt = "kosmos> "

    def __init__(self, runner):
        super().__init__()
        self.r = runner

    def _step(self, step):
        try:
            self.r.say(describe(step))
            info = self.r.execute(step)
            print(info or "ok")
        except StepFailed as e:
            print(f"{e.outcome}: {e.detail}")
        except (TestnetError, OSError, KeyError, ValueError) as e:
            print(f"error: {e}")

    def _mark(self, rest):
        """Splits off a trailing `as NAME`, which marks the time of the action."""
        words = shlex.split(rest)
        if len(words) >= 2 and words[-2] == "as":
            return words[:-2], words[-1]
        return words, None

    def _node_action(self, action, rest):
        words, mark = self._mark(rest)
        if len(words) != 1:
            print(f"usage: {action} NODE [as MARK]")
            return
        step = {action: words[0]}
        if mark:
            step["mark"] = mark
        self._step(step)

    def do_nodes(self, _):
        """nodes: list the nodes and their process state."""
        for n in self.r.net.nodes:
            try:
                s = self.r.net.state(n)
                state = f"{s.get('status')} pid {s.get('pid')}"
            except TestnetError as e:
                state = str(e)
            print(f"  {n.name:10} {n.label:8} node{n.idx:<3} :{n.port:<6} {state}")

    def do_stop(self, rest):
        """stop NODE [as MARK]: stop a node."""
        self._node_action("stop", rest)

    def do_start(self, rest):
        """start NODE [as MARK]: start a node."""
        self._node_action("start", rest)

    def do_restart(self, rest):
        """restart NODE [as MARK]: restart a node."""
        self._node_action("restart", rest)

    def do_signal(self, rest):
        """signal NODE HUP|STOP|CONT|TERM|KILL [as MARK]: signal a node."""
        words, mark = self._mark(rest)
        if len(words) != 2:
            print("usage: signal NODE SIGNAL [as MARK]")
            return
        step = {"signal": {"node": words[0], "signal": words[1].upper().removeprefix("SIG")}}
        if mark:
            step["mark"] = mark
        self._step(step)

    def _set(self, action, rest):
        words, mark = self._mark(rest)
        if len(words) < 2 or not all("=" in w for w in words[1:]):
            print(f"usage: {action} NODE PATH=VALUE... [as MARK]")
            return None
        changes = {}
        for w in words[1:]:
            path, value = w.split("=", 1)
            try:
                changes[path] = json.loads(value)
            except ValueError:
                changes[path] = value
        step = {action: {"node": words[0], "set": changes}}
        if mark:
            step["mark"] = mark
        return step

    def do_config(self, rest):
        """config NODE PATH=VALUE...: change the node's configuration, for its next start.
        e.g. config pool1 Configuration.Peras.PerasEnabled=false"""
        step = self._set("set_config", rest)
        if step:
            self._step(step)

    def do_topology(self, rest):
        """topology NODE PATH=VALUE... [as MARK]: change the node's topology and SIGHUP it.
        e.g. topology pool1 localRoots.0.hotValency=0"""
        step = self._set("set_topology", rest)
        if step:
            self._step(step)

    def do_partition(self, rest):
        """partition NODE,NODE... NODE,NODE... [as MARK]: split the network into these groups.
        e.g. partition pool1,relay1 pool2,relay2"""
        words, mark = self._mark(rest)
        if len(words) < 2:
            print("usage: partition NODE,NODE... NODE,NODE... [as MARK]")
            return
        step = {"partition": [w.split(",") for w in words]}
        if mark:
            step["mark"] = mark
        self._step(step)

    def do_heal(self, rest):
        """heal [as MARK]: undo a partition, also one that a script left behind."""
        words, mark = self._mark(rest)
        if words:
            print("usage: heal [as MARK]")
            return
        step = {"heal": True}
        if mark:
            step["mark"] = mark
        self._step(step)

    def do_mark(self, rest):
        """mark NAME: record the current time as NAME."""
        if not rest.strip():
            for k, v in self.r.marks.items():
                print(f"  {k}: +{v - self.r.t0:.1f}s")
            return
        self._step({"mark": rest.strip()})

    def do_wait(self, rest):
        """wait SECONDS"""
        self._step({"wait": float(rest)})

    def do_expect(self, rest):
        """expect QUERY-JSON: evaluate an expectation, as in a script.
        e.g. expect {"on": "pool1", "since": "t1", "present": {"ns": "Forge.Loop.ForgedBlock"}, "within": 60}"""
        try:
            self._step({"expect": json.loads(rest)})
        except ValueError as e:
            print(f"bad JSON: {e}")

    def do_events(self, rest):
        """events NODE NS-REGEX [SINCE] [N]: the last N (default 10) matching events of a node."""
        words = shlex.split(rest)
        if len(words) < 2:
            print("usage: events NODE NS-REGEX [SINCE] [N]")
            return
        try:
            from traces import Matcher
            node = self.r.net.node(words[0])
            since = self.r.time_of(words[2]) if len(words) > 2 else None
            n = int(words[3]) if len(words) > 3 else 10
            self.r.log.refresh()
            m = Matcher({"ns": words[1]}, self.r.env, lambda k: self.r.net.node(k).port)
            for ev in [e for e in self.r.log.window(node.name, since) if m(e)][-n:]:
                print(f"  {ev.short()}")
        except (TestnetError, ValueError) as e:
            print(f"error: {e}")

    def do_run(self, rest):
        """run SCRIPT: run a script file."""
        report = self.r.run(load_script(rest.strip()))
        print(report["outcome"])

    def do_quit(self, _):
        """quit"""
        return True

    do_EOF = do_quit

    def emptyline(self):
        pass


def cmd_repl(args):
    Repl(make_runner(args)).cmdloop()
    return 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--dir", default="devnet-env", help="testnet directory (default: devnet-env)")
    p.add_argument("--process-compose", default="http://localhost:3030", help="process-compose API URL")
    sub = p.add_subparsers(dest="command", required=True)
    r = sub.add_parser("run", help="run a script")
    r.add_argument("script")
    r.add_argument("--report", help="where to write the JSON report (default: DIR/script-report.json)")
    r.set_defaults(func=cmd_run)
    c = sub.add_parser("check", help="evaluate one expectation against the logs")
    c.add_argument("query", help='e.g. \'{"present": {"ns": "Forge.Loop.ForgedBlock"}}\'')
    c.set_defaults(func=cmd_check)
    sub.add_parser("repl", help="interactive session").set_defaults(func=cmd_repl)
    args = p.parse_args()
    sys.exit(args.func(args))


if __name__ == "__main__":
    main()
