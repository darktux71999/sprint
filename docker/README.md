docker
________________________________________________________________________________

Docker Engine packaging for Sprint (musl + LLVM, no glibc or systemd).
Everything container-specific lives in this directory; the generic libraries
that already existed (libseccomp, libmnl, libedit) remain in core/ and extra/.

Packages
--------

| recipe           | version  | contents                                   |
| ---------------- | -------- | ------------------------------------------ |
| runc             | 1.6.1    | low-level OCI runtime                      |
| containerd       | 2.4.3    | daemon, ctr, shim-runc-v2, containerd-stress |
| tini             | 0.19.0   | tini and tini-static (docker-init)         |
| docker-cli       | 29.10.2  | `docker` client, completions and man pages |
| docker           | 29.10.2  | dockerd, docker-proxy and runit service    |
| docker-compose   | 5.8.1    | `docker compose` plugin                    |
| docker-buildx    | 0.39.1   | `docker buildx` plugin                     |
| libnftnl         | 1.3.2    | nftables dependency                        |
| nftables         | 1.1.7    | nft(8) for the nftables backend            |

Build order
-----------

KISS resolves the order by itself; just add the directory to KISS_PATH:

    export KISS_PATH="$HOME/proyectos/sprint/docker"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/core"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/extra"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/xorg"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/test"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/python"

    kiss b tini runc containerd docker-cli docker docker-compose docker-buildx

Kernel state (important)
------------------------

The current 7.3.4 kernel does not include the options Docker needs for its
normal mode:

    OVERLAY_FS, VETH, BRIDGE, BRIDGE_NETFILTER, NF_TABLES,
    IP_NF_*, MEMCG, USER_NS, CGROUP_BPF, BPF_SYSCALL

That is why the `docker` package installs a conservative daemon.json:

    storage-driver = vfs      (no overlay2)
    bridge = none             (no bridge network; use --network host)
    iptables / ip6tables = false

It also installs `/etc/sysctl.d/90-docker.conf` with `net.ipv4.ip_forward=1`
(needed to create the bridge) and a boot hook
`/etc/rc.d/cgroup-v1.boot` that mounts cgroup v1 with the `devices`
controller. Hooks in `/etc/rc.d` are sourced by rc.boot with `.`, so they use
`return`, never `exit`, to avoid aborting the hooks that come after them
(keyboard, network, etc.). With cgroup v2, runc fails to program the device
filter because the kernel has no BPF:

    bpf_prog_query(BPF_CGROUP_DEVICE) failed: bpf: function not implemented

To get full Docker (overlay2, bridge, memory limits and cgroup v2), rebuild
the kernel with the included fragment:

    doas docker/kernel/apply-kernel-config.sh /usr/src/linux-7.3.4
    doas make -C /usr/src/linux-7.3.4 -j"$(nproc)" bzImage
    doas docker/kernel/install-kernel.sh /usr/src/linux-7.3.4

The installer leaves `/boot/vmlinuz-7.3.4-docker` and adds a
`/sprint 7.3.4-docker` entry to Limine without changing the default entry.
After rebooting and selecting that entry:

    doas docker/kernel/post-reboot.sh

That script verifies the kernel has `CONFIG_CGROUP_BPF`, for OpenClaw and
dockerd, keeps `/var/lib/docker` as `/var/lib/docker.vfs`, writes the final
`daemon.json`:

    {
        "firewall-backend": "nftables",
        "log-driver": "json-file",
        "log-opts": { "max-size": "10m", "max-file": "3" }
    }

and enables `/etc/sv/docker` in runit. The `/etc/rc.d/cgroup-v1.boot` hook
detects `CONFIG_CGROUP_BPF` on the new kernel and mounts cgroup v2
automatically; on the old kernel it keeps using cgroup v1. The fragment also
enables `OVERLAY_FS`, `VETH`, `BRIDGE`, `BRIDGE_NETFILTER`, `NF_TABLES`,
`MEMCG`, `USER_NS` and the nftables/iptables families Docker needs.

Note when switching from vfs to overlay2: Docker does not migrate storage
between drivers. The script moves `/var/lib/docker` aside instead of deleting
it. Images are downloaded again; OpenClaw state lives in `~/openclaw/state`
and `~/openclaw/secrets`, not in `/var/lib/docker`, so it is not lost.

Services
--------

    ln -s /etc/sv/docker /var/service/docker
    # optional, if a separate containerd is wanted:
    ln -s /etc/sv/containerd /var/service/containerd

dockerd starts its own containerd if it does not find one listening on
/run/containerd/containerd.sock; the docker service is enough.

Docker group
------------

The post-install script creates the `docker` group. To use the socket without
doas:

    adduser <user> docker

(and log in again to refresh groups).

OpenClaw
--------

With Docker working, an OpenClaw Gateway can be started with the official
image. The current kernel requires using the host network:

    cd ~/openclaw
    doas docker compose up -d

State, workspace and secrets live in `~/openclaw/state` and
`~/openclaw/secrets`; the Control UI token is in `~/openclaw/.env`.
The panel is at http://127.0.0.1:18789/.

Spanish version: [README-es.md](README-es.md).
