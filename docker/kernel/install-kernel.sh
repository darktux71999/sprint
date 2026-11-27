#!/bin/sh -e
# Instala el kernel recien construido como 7.3.4-docker y anade una entrada
# a Limine. No cambia la entrada por defecto: se elige en el menu de arranque.
#
# Uso (como root): docker/kernel/install-kernel.sh [/usr/src/linux-7.3.4]

tree=${1:-/usr/src/linux-7.3.4}
img="$tree/arch/x86/boot/bzImage"
tag=7.3.4-docker

[ -f "$img" ] || { echo "falta $img (compila con make bzImage)" >&2; exit 1; }

cp -f "$img" "/boot/vmlinuz-$tag"
cp -f "$tree/System.map" "/boot/System.map-$tag"
cp -f "$tree/.config" "/boot/config-$tag"

if ! grep -q "/sprint $tag" /boot/limine.conf 2>/dev/null; then
    cat >> /boot/limine.conf <<EOF

/sprint $tag
    protocol: linux
    path: boot():/vmlinuz-$tag
    cmdline: root=/dev/nvme0n1p3 rw console=tty0
EOF
fi

echo "Instalado /boot/vmlinuz-$tag"
echo "Entrada nueva en /boot/limine.conf; la entrada por defecto no cambia."
