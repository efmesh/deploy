#!/usr/bin/env python3
"""Render cloud-init/user-data.yaml from cloud-init/user-data.head.yaml + the host/ files.

    python3 cloud-init/render.py            # write user-data.yaml
    python3 cloud-init/render.py --check    # exit 1 if user-data.yaml is out of date (test/validate.sh)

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


def render() -> str:
    out = [(ROOT / "cloud-init/user-data.head.yaml").read_text().rstrip("\n"), "", "write_files:"]
    for src, dst, mode in FILES:
        body = (ROOT / src).read_text()
        out += [f"  - path: {dst}", f"    permissions: '{mode}'", "    owner: root:root",
                "    defer: true", "    content: |"]
        out += [("      " + line) if line else "" for line in body.rstrip("\n").split("\n")]
    out.append("")
    out.append((ROOT / "cloud-init/user-data.tail.yaml").read_text().rstrip("\n"))
    return "\n".join(out) + "\n"


def main() -> int:
    text = render()
    target = ROOT / "cloud-init/user-data.yaml"
    if "--check" in sys.argv:
        if not target.exists() or target.read_text() != text:
            print("cloud-init/user-data.yaml is out of date: run python3 cloud-init/render.py", file=sys.stderr)
            return 1
        return 0
    target.write_text(text)
    print(f"wrote {target.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
