#!/usr/bin/env python3
"""Size-profile checks for test/validate.sh (config/size/*.env, docs/COST.md "Two sizes").

    sizes.py keys SIZE_DIR              same keys in every size, sizing keys only
    sizes.py caps SIZE_DIR SCRATCH      merged compose per size: caps fit the budget, festival unchanged,
                                        each sizing value reaches its service
    sizes.py same SCRATCH               merged compose models differ ONLY in sizing between sizes

SCRATCH holds size-<name>.yaml, the output of `docker compose config` for each size.
"""
import difflib
import json
import re
import sys
from pathlib import Path

import yaml

SIZES = ("yearround", "offseason", "offseason-2gb", "festival")  # festival last (the reference)
MiB = 2**20
# Every key a size file may set. Nothing about privacy or security: retention, k >= 5, ACLs, TLS, the wipe
# and the compose profiles are not size settings.
ALLOWED = re.compile(r"^(EFMESH_MIN_MEMTOTAL_MIB|EFMESH_CAP_BUDGET_MIB|[A-Z_]+_MEM|JOBS_MEMORY_LIMIT|TSDB_[A-Z_]+"
                     r"|SONORAN_WEB_WORKERS|SONORAN_JOBS_MEMORY_LIMITS|INGEST_BATCH_SIZE)$")
# Postgres settings that are sizing (the rest of the timescaledb command, e.g. telemetry off, must match).
SIZING_PG = re.compile(r"^(shared_buffers|effective_cache_size|maintenance_work_mem|work_mem|max_connections"
                       r"|max_worker_processes|timescaledb\.max_background_workers|max_parallel_workers"
                       r"|max_parallel_workers_per_gather)=")
# Festival caps before size profiles existed (old stack.env.example; docs/COST.md): with organiser, and with
# Sonoran ingest as well.
FESTIVAL_TOTALS = (4720, 5232)


def env(size_dir: Path, size: str) -> dict:
    lines = (size_dir / f"{size}.env").read_text().splitlines()
    return dict(l.split("=", 1) for l in lines if l and not l.startswith("#"))


def services(scratch: Path, size: str) -> dict:
    return yaml.safe_load((scratch / f"size-{size}.yaml").read_text())["services"]


def keys(size_dir: Path) -> list:
    probs, sets = [], {}
    for s in SIZES:
        kv = env(size_dir, s)
        sets[s] = frozenset(kv)
        probs += [f"{s}: {k} is not a sizing key" for k in kv if not ALLOWED.match(k)]
        probs += [f"{s}: {k}={v!r} has a space or a quote" for k, v in kv.items() if re.search(r"[\s'\"]", v)]
    if len(set(sets.values())) != 1:
        probs.append("key sets differ: " + ", ".join(f"{s}: {sorted(sets[s] ^ sets['festival'])}" for s in SIZES))
    probs += [f"unexpected size file {p.name}" for p in size_dir.glob("*.env") if p.stem not in SIZES]
    return probs


def caps(size_dir: Path, scratch: Path) -> list:
    probs = []
    for size in SIZES:
        e, svc = env(size_dir, size), services(scratch, size)
        cap = {n: int(s.get("mem_limit", 0)) // MiB for n, s in svc.items()}
        # migrate is one-shot and exits before web, ingest and jobs start (they wait for it to complete).
        longrun = {n: c for n, c in cap.items() if n != "migrate"}
        total, budget = sum(longrun.values()), int(e["EFMESH_CAP_BUDGET_MIB"])
        print(f"   {size:14} total {total} MiB of {budget}: " + " ".join(f"{n}={c}" for n, c in sorted(cap.items())))
        if total > budget:
            probs.append(f"{size}: caps total {total} MiB > budget {budget} MiB")
        if size == "festival":
            got = (total - longrun["ingest"], total)
            if got != FESTIVAL_TOTALS:
                probs.append(f"festival caps changed: {got}, expected {FESTIVAL_TOTALS}")
        else:
            probs += [f"{size}: {n} has no memory cap" for n, c in cap.items() if c <= 0]
            if cap["migrate"] > cap["web"] + cap["ingest"] + cap["jobs"]:
                probs.append(f"{size}: migrate's cap is larger than the services it runs before")
        cmd = svc["timescaledb"]["command"]
        for k, pg in (("TSDB_SHARED_BUFFERS", "shared_buffers"), ("TSDB_EFFECTIVE_CACHE_SIZE", "effective_cache_size"),
                      ("TSDB_WORK_MEM", "work_mem"), ("TSDB_MAX_CONNECTIONS", "max_connections")):
            if f"{pg}={e[k]}" not in cmd:
                probs.append(f"{size}: timescaledb command lacks {pg}={e[k]}")
        if "timescaledb.telemetry_level=off" not in cmd:
            probs.append(f"{size}: timescaledb telemetry not off")
        if svc["web"]["environment"].get("WEB_WORKERS") != e["SONORAN_WEB_WORKERS"]:
            probs.append(f"{size}: web WEB_WORKERS is not the size's")
        if svc["jobs"]["environment"].get("JOBS_MEMORY_LIMITS") != e["SONORAN_JOBS_MEMORY_LIMITS"]:
            probs.append(f"{size}: jobs JOBS_MEMORY_LIMITS is not the size's")
        if f"--batch-size={e['INGEST_BATCH_SIZE']}" not in svc["efmesh-ingest"]["command"]:
            probs.append(f"{size}: efmesh-ingest --batch-size is not the size's")
    return probs


def normalised(scratch: Path, size: str) -> list:
    svc = services(scratch, size)
    for n, s in svc.items():
        s.pop("mem_limit", None)
        if n == "timescaledb":
            c = s["command"]
            s["command"] = [a for i, a in enumerate(c) if not SIZING_PG.match(a)
                            and not (a == "-c" and i + 1 < len(c) and SIZING_PG.match(c[i + 1]))]
        if n == "web":
            s["environment"].pop("WEB_WORKERS", None)
        if n == "jobs":
            s["environment"].pop("JOBS_MEMORY_LIMITS", None)
        if n == "efmesh-ingest":
            s["command"] = [a for a in s["command"] if not a.startswith("--batch-size=")]
    return json.dumps(svc, sort_keys=True, indent=1).splitlines()


def same(scratch: Path) -> list:
    base, probs = normalised(scratch, "festival"), []
    for size in SIZES[:-1]:
        other = normalised(scratch, size)
        if other != base:
            diff = list(difflib.unified_diff(base, other, "festival", size, lineterm="", n=1))
            probs.append(f"{size} differs from festival in more than sizing:\n" + "\n".join(diff[:40]))
    return probs


def main() -> int:
    cmd, args = sys.argv[1], [Path(a) for a in sys.argv[2:]]
    probs = {"keys": keys, "caps": caps, "same": same}[cmd](*args)
    if probs:
        print("\n".join(probs))
    return 1 if probs else 0


if __name__ == "__main__":
    sys.exit(main())
