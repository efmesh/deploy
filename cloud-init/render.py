#!/usr/bin/env python3
"""Render the cloud-init user-data, one file per box size, from user-data.head.yaml + host/ + tail.

    python3 cloud-init/render.py                     # write every size's file
    python3 cloud-init/render.py --size yearround    # write one
    python3 cloud-init/render.py --check             # exit 1 if any file is out of date (test/validate.sh)

Sizes (config/size/<size>.env, docs/COST.md):
    yearround      cloud-init/user-data.yearround.yaml     OVHcloud US VPS-3, 6 vCores / 12 GB, all year (primary)
    festival       cloud-init/user-data.yaml               Vultr vc2-4c-8gb, May-July (Vultr: the alternative)
    offseason      cloud-init/user-data.offseason.yaml     Vultr vc2-2c-4gb, the rest of the year
    offseason-2gb  cloud-init/user-data.offseason-2gb.yaml a 2 GB box (tighter; measure first)
The files differ only in the hostname and /etc/efmesh/size (EFMESH_SIZE=<size>), which bootstrap.sh copies
into stack.env. Everything else, the firewall and SSH hardening included, is the same for every size.

host/ is the one source of truth: bootstrap.sh installs the same files from it, so the first boot and a
re-run of bootstrap.sh can't drift apart. The two SSH public keys stay placeholders here; paste them in
the provider's user-data box (or edit the rendered copy you upload), never commit real ones.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# defer: true = written in the final stage, after packages are installed, so package conffiles
# (nftables.conf, unattended-upgrades, docker) never collide with ours and runcmd sees them.
FILES = [  # (repo path, target path, mode)
    ("host/ssh/01-efmesh.conf", "/etc/ssh/sshd_config.d/01-efmesh.conf", "0644"),
    ("host/nftables/nftables.conf", "/etc/nftables.conf", "0755"),
    ("host/nftables/00-efmesh-base.nft", "/etc/nftables.d/00-efmesh-base.nft", "0644"),
    ("host/journald/efmesh.conf", "/etc/systemd/journald.conf.d/efmesh.conf", "0644"),
    ("host/logrotate/efmesh", "/etc/logrotate.d/efmesh", "0644"),
    ("host/docker/daemon.json", "/etc/docker/daemon.json", "0644"),
    ("host/apt/20auto-upgrades", "/etc/apt/apt.conf.d/20auto-upgrades", "0644"),
    ("host/apt/52efmesh-unattended-upgrades", "/etc/apt/apt.conf.d/52efmesh-unattended-upgrades", "0644"),
    ("host/sysctl/90-efmesh.conf", "/etc/sysctl.d/90-efmesh.conf", "0644"),
]


# size -> (rendered file, hostname, plan shown in the header)
SIZES = {
    "yearround": ("cloud-init/user-data.yearround.yaml", "efmesh-yearround",
                  "OVHcloud US VPS-3, 6 vCores / 12 GB, all year"),
    "festival": ("cloud-init/user-data.yaml", "efmesh-ef27", "Vultr vc2-4c-8gb, 4 vCPU / 8 GB, May-July"),
    "offseason": ("cloud-init/user-data.offseason.yaml", "efmesh-offseason", "Vultr vc2-2c-4gb, 2 vCPU / 4 GB"),
    "offseason-2gb": ("cloud-init/user-data.offseason-2gb.yaml", "efmesh-offseason", "a 1 vCPU / 2 GB box"),
}


def render(size: str) -> str:
    _, hostname, plan = SIZES[size]
    if not (ROOT / f"config/size/{size}.env").is_file():
        raise SystemExit(f"no size profile config/size/{size}.env")
    head = (ROOT / "cloud-init/user-data.head.yaml").read_text().rstrip("\n")
    head = head.replace("@SIZE@", size).replace("@PLAN@", plan).replace("@HOSTNAME@", hostname)
    out = [head, "", "write_files:"]
    for src, dst, mode in FILES:
        body = (ROOT / src).read_text()
        out += [f"  - path: {dst}", f"    permissions: '{mode}'", "    owner: root:root",
                "    defer: true", "    content: |"]
        out += [("      " + line) if line else "" for line in body.rstrip("\n").split("\n")]
    out += ["  - path: /etc/efmesh/size", "    permissions: '0644'", "    owner: root:root",
            "    defer: true", "    content: |", f"      EFMESH_SIZE={size}"]
    out.append("")
    out.append((ROOT / "cloud-init/user-data.tail.yaml").read_text().rstrip("\n"))
    return "\n".join(out) + "\n"


def main() -> int:
    args = sys.argv[1:]
    sizes = list(SIZES)
    if "--size" in args:
        i = args.index("--size")
        if i + 1 >= len(args) or args[i + 1] not in SIZES:
            print(f"--size takes one of: {', '.join(SIZES)}", file=sys.stderr)
            return 2
        sizes = [args[i + 1]]
    stale = 0
    for size in sizes:
        text, target = render(size), ROOT / SIZES[size][0]
        if "--check" in args:
            if not target.exists() or target.read_text() != text:
                print(f"{target.relative_to(ROOT)} is out of date: run python3 cloud-init/render.py", file=sys.stderr)
                stale = 1
            continue
        target.write_text(text)
        print(f"wrote {target.relative_to(ROOT)} ({size})")
    return stale


if __name__ == "__main__":
    sys.exit(main())
