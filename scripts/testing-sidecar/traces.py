"""Reading and matching the nodes' trace events.

cardano-tracer writes the events of each node, one JSON object per line, to
logs/<host>_<port>/node-<timestamp>.json, with a new file each time the node
(re)connects. TraceLog reads them incrementally, so it can be polled while the
testnet runs.
"""
import glob
import json
import os
import re
from datetime import datetime, timezone

from testnet import TestnetError


def parse_time(at):
    """'2026-12-14T06:27:47.082572479Z' -> seconds since the epoch."""
    at = at.rstrip("Z")
    if "." in at:
        main, frac = at.split(".", 1)
        at = f"{main}.{frac[:6]}"
    return datetime.fromisoformat(at).replace(tzinfo=timezone.utc).timestamp()


class Event:
    __slots__ = ("t", "ns", "raw")

    def __init__(self, t, ns, raw):
        self.t, self.ns, self.raw = t, ns, raw

    def field(self, path):
        """The value at a dotted path of the event, or None."""
        v = self.raw
        for part in path.split("."):
            if isinstance(v, dict):
                v = v.get(part)
            elif isinstance(v, list) and part.isdigit() and int(part) < len(v):
                v = v[int(part)]
            else:
                return None
        return v

    def short(self):
        at = datetime.fromtimestamp(self.t, timezone.utc).strftime("%H:%M:%S.%f")[:-3]
        data = self.raw.get("data") or {}
        brief = {k: data[k] for k in ("kind", "slot", "round", "block", "decision") if k in data}
        text = json.dumps(brief)
        return f"{at} {self.ns} {text[:160]}"


class TraceLog:
    def __init__(self, logs_dir, ports):
        """`ports` maps a node key to the port its logs directory is named after."""
        self.logs_dir = logs_dir
        self.ports = ports
        self.events = {node: [] for node in ports}
        self._offsets = {}  # file -> bytes read
        self._partial = {}  # file -> incomplete last line

    def refresh(self):
        for node, port in self.ports.items():
            new = []
            for path in sorted(glob.glob(os.path.join(self.logs_dir, f"*_{port}", "node-*.json"))):
                new.extend(self._read_new(path))
            if new:
                self.events[node].extend(new)
                self.events[node].sort(key=lambda e: e.t)

    def _read_new(self, path):
        offset = self._offsets.get(path, 0)
        try:
            with open(path, "rb") as f:
                f.seek(offset)
                chunk = f.read()
        except OSError:
            return []
        self._offsets[path] = offset + len(chunk)
        text = self._partial.pop(path, "") + chunk.decode("utf-8", errors="replace")
        lines = text.split("\n")
        if lines and lines[-1]:
            self._partial[path] = lines[-1]
        out = []
        for line in lines[:-1]:
            if not line.strip():
                continue
            try:
                raw = json.loads(line)
                out.append(Event(parse_time(raw["at"]), raw.get("ns", ""), raw))
            except (ValueError, KeyError):
                continue
        return out

    def window(self, node, since=None, until=None):
        return [e for e in self.events[node]
                if (since is None or e.t >= since) and (until is None or e.t <= until)]


def interpolate(text, env):
    return re.sub(r"\$\{(\w+)\}", lambda m: str(env[m.group(1)]) if m.group(1) in env else m.group(0), text)


def value_matcher(pattern):
    """A test for the value of a field: "> 5" or "< -0.5" compares numbers,
    anything else is a regular expression to search for. One that starts with a
    literal < or > is written "^<", so that a bad comparison is an error."""
    if pattern[:1] in ("<", ">"):
        m = re.fullmatch(r"([<>])\s*(-?\d+(?:\.\d+)?)", pattern)
        if not m:
            raise TestnetError(f"bad comparison {pattern!r}: expected < or > and a number")
        op, number = m.groups()
        bound = float(number) if "." in number else int(number)
        return lambda v: isinstance(v, (int, float)) and (v > bound if op == ">" else v < bound)
    rx = re.compile(pattern)
    return lambda v: rx.search(v if isinstance(v, str) else json.dumps(v)) is not None


class Matcher:
    """A compiled Event spec of the script schema."""

    def __init__(self, spec, env, port_of):
        self.spec = spec
        self.ns = re.compile(interpolate(spec["ns"], env)) if "ns" in spec else None
        self.where = [(path, value_matcher(interpolate(rx, env)))
                      for path, rx in (spec.get("where") or {}).items()]
        self.peer = None
        if "peer" in spec:
            self.peer = re.compile(rf":{port_of(spec['peer'])}\b")

    def __call__(self, ev):
        if self.ns and not self.ns.search(ev.ns):
            return False
        for path, ok in self.where:
            v = ev.field(path)
            if v is None:
                return False
            if not ok(v):
                return False
        if self.peer:
            data = ev.raw.get("data") or {}
            if not self.peer.search(json.dumps(data.get("peer", data))):
                return False
        return True

    def describe(self):
        return json.dumps(self.spec, sort_keys=True)
