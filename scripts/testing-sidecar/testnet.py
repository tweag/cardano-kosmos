"""Controlling a running testnet: its nodes, their processes and files.

Nodes come from <dir>/topologies.json, written by scripts/setup-testnet-env.sh.
Processes are driven through the process-compose HTTP API.
"""
import json
import os
import signal as signals
import subprocess
import time
import urllib.error
import urllib.request


class TestnetError(Exception):
    pass


class Node:
    def __init__(self, entry):
        self.idx = entry["idx"] + 1  # node-data/node<idx>
        self.name = entry["node"]["name"]
        self.role = entry["node"]["role"]
        self.label = entry["label"]
        self.port = entry["port"]
        self.proxy_port = entry.get("proxy_port")
        # Must match mk_node_name in nickel/mk-process-compose.ncl.
        self.process = f"node{entry['idx']}-{self.role}-{self.name}"

    def __repr__(self):
        return self.name


class Testnet:
    def __init__(self, directory="devnet-env", pc_url="http://localhost:3030"):
        self.dir = directory
        self.pc_url = pc_url.rstrip("/")
        path = os.path.join(directory, "topologies.json")
        try:
            with open(path) as f:
                entries = json.load(f)
        except OSError as e:
            raise TestnetError(f"cannot read {path}; is the testnet set up? ({e})")
        self.nodes = [Node(e) for e in entries]
        self._by_key = {}
        for n in self.nodes:
            for key in (n.name, n.label, f"node{n.idx}"):
                self._by_key[key] = n

    # Nodes

    def node(self, key):
        try:
            return self._by_key[key]
        except KeyError:
            raise TestnetError(f"unknown node {key!r}; nodes: "
                               + ", ".join(f"{n.name} ({n.label}, node{n.idx})" for n in self.nodes))

    def select(self, selector):
        """Nodes named by a script's `on` field."""
        if selector is None or selector == "all":
            return list(self.nodes)
        if isinstance(selector, str):
            return [self.node(selector)]
        if isinstance(selector, list):
            return [self.node(k) for k in selector]
        if isinstance(selector, dict) and "except" in selector:
            excluded = {self.node(k).name for k in selector["except"]}
            return [n for n in self.nodes if n.name not in excluded]
        raise TestnetError(f"bad node selector {selector!r}")

    # process-compose

    def _pc(self, method, path):
        req = urllib.request.Request(self.pc_url + path, method=method)
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                body = r.read()
        except urllib.error.HTTPError as e:
            raise TestnetError(f"process-compose {method} {path}: {e.code} {e.read().decode(errors='replace')}")
        except urllib.error.URLError as e:
            raise TestnetError(f"process-compose is not reachable at {self.pc_url}: {e.reason}")
        return json.loads(body) if body else None

    def state(self, node):
        return self._pc("GET", f"/process/{node.process}")

    def stop(self, node, timeout=60):
        self._pc("PATCH", f"/process/stop/{node.process}")
        self._wait_status(node, lambda s: not s.get("is_running"), timeout, "stop")

    def start(self, node, timeout=60):
        self._pc("POST", f"/process/start/{node.process}")
        self._wait_status(node, lambda s: s.get("is_running"), timeout, "start")

    def restart(self, node, timeout=60):
        self._pc("POST", f"/process/restart/{node.process}")
        self._wait_status(node, lambda s: s.get("is_running"), timeout, "restart")

    def _wait_status(self, node, ok, timeout, what):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if ok(self.state(node)):
                return
            time.sleep(0.2)
        raise TestnetError(f"{node} did not {what} within {timeout}s")

    def pid(self, node):
        """The pid of the cardano-node process of `node`."""
        s = self.state(node)
        if not s.get("is_running"):
            raise TestnetError(f"{node} is not running")
        pid = s["pid"]
        # The node command is `exec cardano-node ...`, so the pid is normally
        # cardano-node's own. Fall back on searching for it otherwise.
        if b"cardano-node" in _cmdline(pid):
            return pid
        out = subprocess.run(["pgrep", "-f", f"cardano-node run.*node-data/node{node.idx}/"],
                             capture_output=True, text=True).stdout.split()
        if not out:
            raise TestnetError(f"cannot find the cardano-node process of {node}")
        return int(out[0])

    def signal(self, node, name):
        os.kill(self.pid(node), getattr(signals, f"SIG{name}"))

    # Files

    def config_path(self, node):
        return os.path.join(self.dir, "node-data", f"node{node.idx}", "configuration.yaml")

    def topology_path(self, node):
        return os.path.join(self.dir, "node-data", f"node{node.idx}", "topology.json")

    def whole_path(self, node):
        """The topology from before a partition. It is a file, so that another
        process can heal the network."""
        return self.topology_path(node) + ".whole"

    def set_config(self, node, changes):
        _patch_json(self.config_path(node), changes)

    def set_topology(self, node, changes, reload=True):
        _patch_json(self.topology_path(node), changes)
        if reload:
            self.signal(node, "HUP")

    def partition(self, groups):
        """Split the network: each node only keeps the peers of its own group.

        A node drops a connection once it is no longer among its local roots,
        whoever opened it, so this has to change every node.
        """
        groups = [self.select(g) for g in groups]
        members = [n for g in groups for n in g]
        if sorted(n.idx for n in members) != [n.idx for n in self.nodes]:
            raise TestnetError("a partition puts every node in exactly one group")
        if any(os.path.exists(self.whole_path(n)) for n in self.nodes):
            raise TestnetError("the network is already partitioned")
        for n in self.nodes:
            with open(self.topology_path(n)) as f:
                _write(self.whole_path(n), f.read())
        for group in groups:
            ports = {p for n in group for p in (n.port, n.proxy_port)}
            for n in group:
                with open(self.topology_path(n)) as f:
                    topology = json.load(f)
                for root in topology["localRoots"]:
                    root["accessPoints"] = [a for a in root["accessPoints"] if a["port"] in ports]
                    for valency in ("hotValency", "warmValency"):
                        root[valency] = min(root[valency], len(root["accessPoints"]))
                _write(self.topology_path(n), json.dumps(topology, indent=2))
        self._reload_topologies()
        # Chains stop crossing the partition at once, but an ObjectDiffusion
        # client that waits for the server may still get one more vote or
        # certificate. It ends at the latest with the next MsgServerIdle, which
        # servers send every 20 s.
        time.sleep(22)

    def heal(self):
        """Undo `partition`."""
        split = [n for n in self.nodes if os.path.exists(self.whole_path(n))]
        if not split:
            raise TestnetError("the network is not partitioned")
        for n in split:
            os.replace(self.whole_path(n), self.topology_path(n))
        self._reload_topologies()

    def _reload_topologies(self):
        # Nodes that are down read their topology when they start.
        for n in self.nodes:
            if self.state(n).get("is_running"):
                self.signal(n, "HUP")


def _write(path, text):
    with open(path + ".tmp", "w") as f:
        f.write(text)
    os.replace(path + ".tmp", path)


def _cmdline(pid):
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            return f.read()
    except OSError:
        return b""


def _patch_json(path, changes):
    """Set fields at dotted paths of a JSON file, keeping a .orig copy."""
    with open(path) as f:
        doc = json.load(f)
    if not os.path.exists(path + ".orig"):
        with open(path + ".orig", "w") as f:
            json.dump(doc, f, indent=2)
    for dotted, value in changes.items():
        _set_path(doc, dotted.split("."), value, dotted)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(doc, f, indent=2)
    os.replace(tmp, path)


def _set_path(doc, parts, value, dotted):
    head, rest = parts[0], parts[1:]
    if isinstance(doc, list):
        if not head.isdigit() or int(head) >= len(doc):
            raise TestnetError(f"{dotted}: no index {head}")
        key = int(head)
    elif isinstance(doc, dict):
        key = head
    else:
        raise TestnetError(f"{dotted}: {head} is not inside an object or array")
    if rest:
        if isinstance(doc, dict) and key not in doc:
            doc[key] = {}
        _set_path(doc[key], rest, value, dotted)
    else:
        doc[key] = value
