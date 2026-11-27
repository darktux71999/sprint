#!/bin/sh -e
# Ejecutar DESPUES de arrancar el kernel /sprint 7.3.4-docker.
#
# Deja Docker con overlay2, bridge y cgroup v2:
#   - comprueba que el kernel arrancado tiene CGROUP_BPF
#   - para OpenClaw/dockerd
#   - conserva /var/lib/docker actual como /var/lib/docker.vfs
#   - escribe daemon.json con el backend nftables
#   - activa el servicio runit

OPENCLAW_DIR=${OPENCLAW_DIR:-/home/darktux/openclaw}

if ! gzip -dc /proc/config.gz 2>/dev/null | grep -q '^CONFIG_CGROUP_BPF=y'; then
    echo "El kernel arrancado no tiene CONFIG_CGROUP_BPF." >&2
    echo "Arranca /sprint 7.3.4-docker en Limine y vuelve a ejecutar." >&2
    exit 1
fi

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    [ -f "$OPENCLAW_DIR/docker-compose.yml" ] &&
        docker compose -f "$OPENCLAW_DIR/docker-compose.yml" down || :
fi

pkill dockerd 2>/dev/null || :
pkill containerd 2>/dev/null || :

# Docker no migra vfs -> overlay2. Se conserva el arbol viejo en lugar de
# borrarlo; cuando todo funcione se puede eliminar.
if [ -d /var/lib/docker ] && [ ! -e /var/lib/docker.vfs ]; then
    mv /var/lib/docker /var/lib/docker.vfs
fi

mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<'EOF'
{
    "firewall-backend": "nftables",
    "log-driver": "json-file",
    "log-opts": { "max-size": "10m", "max-file": "3" }
}
EOF

# El fichero se aplica en cada arranque via rc.boot; aqui se adelanta para
# que dockerd pueda crear el bridge en este mismo script.
sysctl -p /etc/sysctl.d/90-docker.conf 2>/dev/null || :

ln -sfn /etc/sv/docker /var/service/docker
sleep 3
sv start docker 2>/dev/null || :

sleep 2
docker info 2>/dev/null | grep -E 'Server Version|Storage Driver|Cgroup Version|Firewall Backend' || :
echo "Docker reconfigurado. /var/lib/docker.vfs conserva los datos de vfs."
