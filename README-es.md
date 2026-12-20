# Sprint — recetas KISS Linux (musl + LLVM)

Repositorio personal de recetas para KISS Linux sobre musl y LLVM/Clang.
No es una distribución lista para instalar ni un proyecto con soporte: sirve
como referencia y para reutilizar paquetes.

La configuración personal del sistema (red, teclado, zram, sysctl, servicios
de hardware, etc.) no está incluida. Cada usuario parte de un KISS base y
aporta la suya; las recetas de `core/`, `extra/`, `xorg/`, `docker/`,
`python/` y `test/` son la parte reutilizable.

- `main`: recetas verificadas.
- `testing`: candidatos en verificación antes de pasar a `main`.

## Paquete

```
paquete/
├── version      # "1.2.3 1" (versión release)
├── sources      # URLs HTTPS y archivos locales, uno por línea
├── checksums    # Blake3 33 bytes (66 hex), uno por source no-git
├── depends      # runtime: "libfoo"; build-only: "cmake make"
├── build        # #!/bin/sh -e, $1=DESTDIR, $2=versión
├── patches/     # parches, aplicados con -p1
└── files/       # archivos auxiliares
```

Regenerar checksums con `kiss checksum <paquete>` (`kiss c`). Se usa Blake3
de 33 bytes, nunca SHA256. `install` es el de BusyBox (sin `-C` ni `-T`), el
toolchain es clang (`CC=cc`, `CXX=c++`) y libc es musl.

Los paquetes con servicio runit instalan su `/etc/sv/<servicio>/run`; el
enlace en `/var/service` y la configuración concreta quedan del lado del
usuario.
