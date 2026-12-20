# Sprint — KISS Linux recipes (musl + LLVM)

Personal repository of recipes for KISS Linux on musl and LLVM/Clang.
It is not a ready-to-install distribution and has no support: it serves as a
reference and for reusing packages.

Personal system configuration (network, keyboard, zram, sysctl, hardware
services, etc.) is not included. Each user starts from a base KISS system and
provides their own; the recipes under `core/`, `extra/`, `xorg/`, `docker/`,
`python/` and `test/` are the reusable part.

- `main`: verified recipes.
- `testing`: candidates being verified before moving to `main`.

## Package

```
package/
├── version      # "1.2.3 1" (version release)
├── sources      # HTTPS URLs and local files, one per line
├── checksums    # Blake3 33 bytes (66 hex), one per non-git source
├── depends      # runtime: "libfoo"; build-only: "cmake make"
├── build        # #!/bin/sh -e, $1=DESTDIR, $2=version
├── patches/     # patches, applied with -p1
└── files/       # auxiliary files
```

Regenerate checksums with `kiss checksum <package>` (`kiss c`). Blake3 of
33 bytes is used, never SHA256. `install` is BusyBox's (no `-C` or `-T`), the
toolchain is clang (`CC=cc`, `CXX=c++`) and libc is musl.

Packages with a runit service install their `/etc/sv/<service>/run`; the
link in `/var/service` and specific configuration remain with the user.

Spanish version: [README-es.md](README-es.md).
