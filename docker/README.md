docker
________________________________________________________________________________

Empaquetado de Docker Engine para Sprint (musl + LLVM, sin glibc ni systemd).
Todo lo especifico de contenedores vive en este directorio; las bibliotecas
genericas que ya existian (libseccomp, libmnl, libedit) siguen en core/ y
extra/.

Paquetes
--------

| receta           | version  | contenido                                  |
| ---------------- | -------- | ------------------------------------------ |
| runc             | 1.5.3    | runtime OCI de bajo nivel                  |
| containerd       | 2.4.2    | daemon, ctr, shim-runc-v2, containerd-stress |
| tini             | 0.19.0   | tini y tini-static (docker-init)           |
| docker-cli       | 29.10.1  | cliente `docker`, completions y man pages  |
| docker           | 29.10.1  | dockerd, docker-proxy y servicio runit     |
| docker-compose   | 5.8.1    | plugin `docker compose`                    |
| docker-buildx    | 0.39.1   | plugin `docker buildx`                     |
| libnftnl         | 1.3.2    | dependencia de nftables                    |
| nftables         | 1.1.7    | nft(8) para el backend nftables             |

Orden de construccion
---------------------

KISS resuelve el orden solo; basta con anadir el directorio al KISS_PATH:

    export KISS_PATH="$HOME/proyectos/sprint/docker"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/core"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/extra"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/xorg"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/test"
    export KISS_PATH="$KISS_PATH:$HOME/proyectos/sprint/python"

    kiss b tini runc containerd docker-cli docker docker-compose docker-buildx

Estado del kernel (importante)
------------------------------

El kernel 7.3.4 actual no trae las opciones que Docker necesita para su modo
normal:

    OVERLAY_FS, VETH, BRIDGE, BRIDGE_NETFILTER, NF_TABLES,
    IP_NF_*, MEMCG, USER_NS, CGROUP_BPF, BPF_SYSCALL

Por eso el paquete `docker` instala un daemon.json conservador:

    storage-driver = vfs      (sin overlay2)
    bridge = none             (sin red bridge; usar --network host)
    iptables / ip6tables = false

Tambien instala `/etc/sysctl.d/90-docker.conf` con `net.ipv4.ip_forward=1`
(necesario para crear el bridge) y un hook de arranque
`/etc/rc.d/cgroup-v1.boot` que monta cgroup v1 con el controlador `devices`.
Los hooks de `/etc/rc.d` los ejecuta rc.boot con `.` (source), asi que usan
`return`, nunca `exit`, para no abortar los hooks que vienen despues (teclado,
red, etc.). Con cgroup v2, runc falla al programar el filtro de dispositivos
porque el kernel no tiene BPF:

    bpf_prog_query(BPF_CGROUP_DEVICE) failed: bpf: function not implemented

Para tener el Docker completo (overlay2, bridge, límites de memoria y cgroup
v2) se reconstruye el kernel con el fragmento incluido:

    doas docker/kernel/apply-kernel-config.sh /usr/src/linux-7.3.4
    doas make -C /usr/src/linux-7.3.4 -j"$(nproc)" bzImage
    doas docker/kernel/install-kernel.sh /usr/src/linux-7.3.4

El instalador deja `/boot/vmlinuz-7.3.4-docker` y anade una entrada
`/sprint 7.3.4-docker` a Limine sin cambiar la entrada por defecto. Tras
reiniciar y elegir esa entrada:

    doas docker/kernel/post-reboot.sh

Ese script comprueba que el kernel tiene `CONFIG_CGROUP_BPF`, para OpenClaw y
dockerd, conserva `/var/lib/docker` como `/var/lib/docker.vfs`, escribe el
`daemon.json` definitivo:

    {
        "firewall-backend": "nftables",
        "log-driver": "json-file",
        "log-opts": { "max-size": "10m", "max-file": "3" }
    }

y activa `/etc/sv/docker` en runit. El hook `/etc/rc.d/cgroup-v1.boot` detecta
`CONFIG_CGROUP_BPF` en el kernel nuevo y monta cgroup v2 automaticamente; en
el kernel viejo sigue usando cgroup v1. El fragmento tambien habilita
`OVERLAY_FS`, `VETH`, `BRIDGE`, `BRIDGE_NETFILTER`, `NF_TABLES`, `MEMCG`,
`USER_NS` y las familias nftables/iptables que Docker necesita.

Nota al cambiar de vfs a overlay2: Docker no migra el almacenamiento entre
drivers. El script aparta `/var/lib/docker` en vez de borrarlo. Las imagenes
se vuelven a descargar; el estado de OpenClaw vive en `~/openclaw/state` y
`~/openclaw/secrets`, no en `/var/lib/docker`, asi que no se pierde.

Servicios
---------

    ln -s /etc/sv/docker /var/service/docker
    # opcional, si se quiere containerd separado:
    ln -s /etc/sv/containerd /var/service/containerd

dockerd arranca su propio containerd si no encuentra uno escuchando en
/run/containerd/containerd.sock; por eso el servicio docker es suficiente.

Grupo docker
------------

El post-install crea el grupo `docker`. Para usar el socket sin doas:

    adduser <usuario> docker

(y volver a iniciar sesion para refrescar los grupos).

OpenClaw
--------

Con Docker funcionando, un Gateway de OpenClaw se puede levantar con la imagen
oficial. El kernel actual obliga a usar red del host:

    cd ~/openclaw
    doas docker compose up -d

El estado, workspace y secretos quedan en `~/openclaw/state` y
`~/openclaw/secrets`; el token del Control UI esta en `~/openclaw/.env`.
El panel queda en http://127.0.0.1:18789/.
