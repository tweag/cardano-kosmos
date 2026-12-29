"""Interpreting testnet scripts (schema: nickel/schemas/script.ncl)."""
import json
import os
import re
import subprocess
import sys
import time

from testnet import TestnetError
from traces import Matcher, interpolate

PASS, FAIL, INCONCLUSIVE, ERROR = "PASS", "FAIL", "INCONCLUSIVE", "ERROR"
ACTIONS = ("stop", "start", "restart", "signal", "set_config", "set_topology",
           "partition", "heal",
           "wait", "expect", "assume", "echo")
ASSERTIONS = ("present", "absent", "count", "sequence", "checks_pass")
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
POLL = 2.0
# cardano-tracer writes events a little after the node emits them. An
# assertion evaluated at the end of a window waits this long past it.
LOG_LAG = 3.0


class StepFailed(Exception):
    def __init__(self, outcome, detail):
        super().__init__(detail)
        self.outcome, self.detail = outcome, detail


class Result:
    def __init__(self, ok, final, detail, matched=()):
        self.ok, self.final, self.detail, self.matched = ok, final, detail, list(matched)


class Runner:
    def __init__(self, testnet, log, out=sys.stdout):
        self.net = testnet
        self.log = log
        self.out = out
        self.t0 = time.time()
        self.marks = {"start": self.t0}
        self.env = {}
        self.report = []
        self.frozen = set()  # names of the nodes that got a SIGSTOP

    def say(self, msg):
        print(f"[+{time.time() - self.t0:7.1f}s] {msg}", file=self.out, flush=True)

    # Running a script

    def run(self, script):
        self.known_gaps = script.get("known_gaps", [])
        self.say(f"script {script['name']}: {script['description']}")
        outcome, detail = PASS, ""
        for i, step in enumerate(script["steps"], 1):
            entry = {"step": i, "what": describe(step), "at": time.time() - self.t0}
            self.say(f"step {i}: {entry['what']}")
            try:
                info = self.execute(step)
                entry.update(outcome=PASS, detail=info or "")
                if info:
                    self.say(f"  ok: {info}")
            except StepFailed as e:
                entry.update(outcome=e.outcome, detail=e.detail)
                outcome, detail = e.outcome, f"step {i} ({entry['what']}): {e.detail}"
            except (TestnetError, OSError) as e:
                entry.update(outcome=ERROR, detail=str(e))
                outcome, detail = ERROR, f"step {i} ({entry['what']}): {e}"
            self.report.append(entry)
            if outcome != PASS:
                self.say(f"  {outcome}: {entry['detail']}")
                break
        self.thaw()
        if outcome in (PASS, INCONCLUSIVE):
            # Whatever the script did to the testnet, safety must hold.
            violation = self.safety_violation()
            self.report.append({"what": "safety properties", "outcome": FAIL if violation else PASS,
                                "detail": violation or ""})
            if violation:
                outcome, detail = FAIL, violation
        self.say(f"{outcome} {detail}".rstrip())
        return {"script": script["name"], "outcome": outcome, "detail": detail,
                "marks": {k: v - self.t0 for k, v in self.marks.items()},
                "bindings": self.env, "steps": self.report}

    def execute(self, step):
        actions = [a for a in ACTIONS if a in step]
        if len(actions) > 1:
            raise TestnetError(f"a step has one action, found {actions}")
        info = None
        if actions:
            action = actions[0]
            info = getattr(self, f"do_{action}")(step[action])
        if "mark" in step:
            self.marks[step["mark"]] = time.time()
        return info

    # Actions

    def do_stop(self, node):
        self.net.stop(self.net.node(node))

    def do_start(self, node):
        self.net.start(self.net.node(node))

    def do_restart(self, node):
        self.net.restart(self.net.node(node))

    def do_signal(self, arg):
        node = self.net.node(arg["node"])
        self.net.signal(node, arg["signal"])
        if arg["signal"] == "STOP":
            self.frozen.add(node.name)
        else:
            self.frozen.discard(node.name)

    def thaw(self):
        """Let frozen nodes go on: they would not react when the testnet stops."""
        for name in sorted(self.frozen):
            try:
                self.net.signal(self.net.node(name), "CONT")
                self.say(f"thawed {name}")
            except (TestnetError, OSError) as e:
                self.say(f"cannot thaw {name}: {e}")
        self.frozen.clear()

    def do_set_config(self, arg):
        self.net.set_config(self.net.node(arg["node"]), arg["set"])

    def do_set_topology(self, arg):
        self.net.set_topology(self.net.node(arg["node"]), arg["set"], arg.get("reload", True))

    def do_partition(self, groups):
        self.net.partition(groups)

    def do_heal(self, _):
        self.net.heal()

    def do_wait(self, seconds):
        time.sleep(seconds)

    def do_echo(self, text):
        self.say(f"  {interpolate(text, self.env)}")

    def do_expect(self, query):
        return self._check(query, FAIL)

    def do_assume(self, query):
        return self._check(query, INCONCLUSIVE)

    def _check(self, query, on_failure):
        res = self.evaluate(query)
        if not res.ok:
            raise StepFailed(on_failure, res.detail)
        for var, path in (query.get("bind") or {}).items():
            events = reversed(res.matched) if query.get("bind_last") else res.matched
            value = next((v for v in (e.field(path) for e in events) if v is not None), None)
            if value is None:
                raise StepFailed(on_failure, f"no matched event has {path} to bind {var}")
            self.env[var] = value if isinstance(value, str) else json.dumps(value)
        bound = ", ".join(f"{v} = {self.env[v]}" for v in (query.get("bind") or {}))
        return res.detail + (f"; {bound}" if bound else "")

    # Time references

    def time_of(self, ref):
        if ref == "now":
            return time.time()
        m = re.fullmatch(r"(\w+)\s*(?:([+-])\s*(\d+(?:\.\d+)?))?", ref)
        if not m:
            raise TestnetError(f"bad time reference {ref!r}")
        name, sign, offset = m.groups()
        if name == "now":
            base = time.time()
        elif name in self.marks:
            base = self.marks[name]
        else:
            raise TestnetError(f"no mark {name!r} yet; marks: {', '.join(self.marks)}")
        return base + (float(offset) if sign == "+" else -float(offset) if sign else 0)

    # Expectations

    def evaluate(self, query):
        kinds = [k for k in ASSERTIONS if k in query]
        if len(kinds) != 1:
            raise TestnetError(f"an expectation has one of {ASSERTIONS}, found {kinds}")
        kind = kinds[0]
        deadline = time.time() + query.get("within", 0)
        if "until" in query and query["until"] != "now":
            deadline = max(deadline, self.time_of(query["until"]) + LOG_LAG)
        while True:
            res = self._evaluate_once(kind, query)
            if res.final or time.time() >= deadline:
                return res
            time.sleep(min(POLL, max(0.1, deadline - time.time())))

    def _evaluate_once(self, kind, query):
        if kind == "checks_pass":
            return self._checks_pass(query["checks_pass"])
        self.log.refresh()
        nodes = self.net.select(query.get("on"))
        since = self.time_of(query["since"]) if "since" in query else None
        until = self.time_of(query["until"]) if "until" in query else None
        port_of = lambda key: self.net.node(key).port

        # (node, ok, settled, detail, matched). A settled result can no longer
        # change as new events arrive.
        results = []
        if kind == "sequence":
            matchers = [Matcher(s, self.env, port_of) for s in query["sequence"]]
            for n in nodes:
                got = []
                for ev in self.log.window(n.name, since, until):
                    if len(got) < len(matchers) and matchers[len(got)](ev):
                        got.append(ev)
                ok = len(got) == len(matchers)
                d = f"{len(got)}/{len(matchers)} in order"
                if not ok:
                    d += f", next expected {matchers[len(got)].describe()}"
                results.append((n, ok, ok, d, got))
        else:
            spec = query["count"]["event"] if kind == "count" else query[kind]
            m = Matcher(spec, self.env, port_of)
            lo = query["count"].get("min", 0) if kind == "count" else None
            hi = query["count"].get("max") if kind == "count" else None
            for n in nodes:
                hits = [ev for ev in self.log.window(n.name, since, until) if m(ev)]
                c = len(hits)
                if kind == "present":
                    ok = settled = c > 0
                elif kind == "absent":
                    ok = c == 0
                    settled = not ok
                else:
                    ok = c >= lo and (hi is None or c <= hi)
                    settled = (c > hi) if hi is not None else ok
                results.append((n, ok, settled, f"{c} matching", hits))

        each = query.get("quantifier", "each") == "each"
        oks = [r[1] for r in results]
        decided_ok = [r[1] and r[2] for r in results]
        decided_ko = [(not r[1]) and r[2] for r in results]
        if each:
            ok = all(oks)
            final = any(decided_ko) or all(decided_ok)
        else:
            ok = any(oks)
            final = any(decided_ok) or all(decided_ko)
        matched = sorted((e for r in results if r[1] for e in r[4]), key=lambda e: e.t)
        lines = [f"{n.name}: {d}" for n, _, _, d, _ in results]
        detail = "; ".join(lines)
        if not ok:
            # Offending events of an absent/count, or how far a sequence got.
            examples = [f"\n    {n.name}: {e.short()}" for n, nok, _, _, evs in results
                        if not nok for e in evs[:3]]
            detail += "".join(examples[:6])
            if kind in ("present", "sequence"):
                detail += self._nearby(query, kind, results, since, until)
        return Result(ok, final, detail, matched)

    def _nearby(self, query, kind, results, since, until):
        """What the failing nodes traced in the namespace of the missing event."""
        specs = query["sequence"] if kind == "sequence" else [query["present"]]
        out = []
        for n, nok, _, _, got in results:
            if nok:
                continue
            spec = specs[len(got)] if kind == "sequence" else specs[0]
            literal = re.match(r"\^?([\w.\\]*)", spec.get("ns", "")).group(1).replace("\\", "")
            prefix = literal.rsplit(".", 1)[0] if "." in literal else literal
            if not prefix:
                continue
            seen = {}
            for ev in self.log.window(n.name, since, until):
                if ev.ns.startswith(prefix):
                    seen[ev.ns] = seen.get(ev.ns, 0) + 1
            listing = ", ".join(f"{ns} x{c}" for ns, c in sorted(seen.items())) or "nothing"
            out.append(f"\n    {n.name} traced under {prefix}: {listing}")
        return "".join(out[:6])

    def safety_violation(self):
        """What the safety checks over all nodes report, or None if they hold."""
        proc = subprocess.run(
            [sys.executable, os.path.join(REPO, "peras-trace-analyzer", "check_peras_logs.py"),
             self.net.dir, "--safety", *(f"--known-gap={g}" for g in self.known_gaps)], capture_output=True, text=True)
        return None if proc.returncode == 0 else (proc.stdout + proc.stderr).strip()

    def _checks_pass(self, arg):
        ignore = (arg or {}).get("ignore", []) if isinstance(arg, dict) else []
        proc = subprocess.run(
            [sys.executable, os.path.join(REPO, "peras-trace-analyzer", "check_peras_logs.py"),
             self.net.dir, "--no-cooldown"],
            capture_output=True, text=True)
        text = re.sub(r"\x1b\[[0-9;]*m", "", proc.stdout + proc.stderr)
        bad = []
        for status, name in re.findall(r"\[(FAIL|PENDING)\s*\]\s+(.+?)(?:\s{2,}|$)", text, re.M):
            if not any(i in name for i in ignore):
                bad.append(f"{status} {name}")
        ok = not bad and "[PASS" in text
        return Result(ok, ok, "all checks pass" if ok else "; ".join(bad) or text[-300:])


def describe(step):
    parts = []
    for a in ACTIONS:
        if a in step:
            v = step[a]
            if a in ("expect", "assume"):
                kind = next((k for k in ASSERTIONS if k in v), "?")
                what = v[kind]
                if kind == "sequence":
                    what = " -> ".join(e.get("ns", "?") for e in what)
                elif kind == "count":
                    what = f"{what['event'].get('ns', '?')} in [{what.get('min', 0)}, {what.get('max', '∞')}]"
                elif isinstance(what, dict):
                    what = what.get("ns") or json.dumps(what)
                on = v.get("on", "all")
                window = "".join(f" {k} {v[k]}" for k in ("since", "until", "within") if k in v)
                parts.append(f"{a} {kind} {what} on {on}{window}")
            elif isinstance(v, (dict, list)):
                parts.append(f"{a} {json.dumps(v)}")
            else:
                parts.append(f"{a} {v}")
    if "mark" in step:
        parts.append(f"(mark {step['mark']})")
    return " ".join(parts)
