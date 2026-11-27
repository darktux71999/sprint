#!/bin/sh -e
# Aplica docker/kernel/docker.config a un arbol de kernel y resuelve
# dependencias con olddefconfig. No compila ni instala nada.
#
# Uso: apply-kernel-config.sh [/usr/src/linux-7.3.4]

tree=${1:-/usr/src/linux-7.3.4}
frag=$(dirname "$0")/docker.config

[ -f "$tree/.config" ] || { echo "no existe $tree/.config" >&2; exit 1; }

cp "$tree/.config" "$tree/.config.pre-docker"

while IFS='=' read -r sym val; do
    case $sym in CONFIG_*) ;; *) continue ;; esac
    [ "$val" = y ] || continue
    "$tree/scripts/config" --file "$tree/.config" --enable "${sym#CONFIG_}"
done < "$frag"

make -C "$tree" olddefconfig

echo "Backup: $tree/.config.pre-docker"
echo "Ahora: make -C $tree -j\$(nproc) bzImage"
