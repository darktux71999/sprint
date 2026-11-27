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
| libnftnl         | 1.3.2    | dependencia de nftables (opcional)         |
| nftables         | 1.1.7    | nft(8) para el backend nftables (opcional) |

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

y un hook de arranque `/etc/rc.d/cgroup-v1.boot` que monta cgroup v1 con el
controlador `devices`. Con cgroup v2, runc falla al programar el filtro de
dispositivos porque el kernel no tiene BPF:

    bpf_prog_query(BPF_CGROUP_DEVICE) failed: bpf: function not implemented

Para tener el Docker completo (overlay2, bridge, límites de memoria):

    docker/kernel/apply-kernel-config.sh /usr/src/linux-7.3.4
    make -C /usr/src/linux-7.3.4 -j"$(nproc)" bzImage
    # instalar el kernel y arrancarlo

Despues de eso se puede borrar `storage-driver`, `bridge`, `iptables`, etc. de
/etc/docker/daemon.json y desactivar el hook cgroup-v1.

Servicios
---------

    ln -s /etc/sv/docker /var/service/docker
    # opcional, si se quiere containerd separado:
    ln -s /etc/sv/containerd /var/service/containerd

dockerd arranca su propio containerd si no encuentra uno en
/var/run/docker.sock; por eso el servicio docker es suficiente.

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
