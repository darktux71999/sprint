#!/bin/sh
# Jerarquia de cgroups para Docker/containerd.
#
# - Kernel con CONFIG_CGROUP_BPF: monta cgroup v2 (overlay2, limits reales).
# - Kernel 7.3.4 actual, sin BPF_SYSCALL/CGROUP_BPF: monta cgroup v1 con el
#   controlador devices. Con v2 runc falla en:
#     bpf_prog_query(BPF_CGROUP_DEVICE) failed: bpf: function not implemented
#
# rc.boot lo ejecuta con "." (source): usar return, nunca exit, para no
# abortar el resto de hooks (.boot de teclado, red, etc.).

[ -f /sys/fs/cgroup/cgroup.controllers ] && return 0

has_cgroup_bpf() {
    [ -r /proc/config.gz ] || return 1
    gzip -dc /proc/config.gz 2>/dev/null | grep -q '^CONFIG_CGROUP_BPF=y'
}

if has_cgroup_bpf; then
    mountpoint -q /sys/fs/cgroup ||
        mount -t cgroup2 cgroup2 /sys/fs/cgroup 2>/dev/null || return 0

    for c in cpuset cpu io memory pids; do
        grep -qw "$c" /sys/fs/cgroup/cgroup.controllers 2>/dev/null || continue
        echo "+$c" > /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || :
    done
    return 0
fi

# Fallback cgroup v1 (kernel sin BPF).
mountpoint -q /sys/fs/cgroup && return 0
[ -d /sys/fs/cgroup ] || return 0
mount -t tmpfs -o mode=755 tmpfs /sys/fs/cgroup 2>/dev/null || return 0

for c in devices cpuacct freezer net_cls perf_event; do
    mkdir -p "/sys/fs/cgroup/$c"

    mount -t cgroup -o "$c" cgroup "/sys/fs/cgroup/$c" 2>/dev/null ||
        rmdir "/sys/fs/cgroup/$c" 2>/dev/null || :
done
