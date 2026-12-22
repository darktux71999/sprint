#!/bin/sh
# build-class: perfil de compilación por clase de paquete para el repo sprint.
#
# Uso: tools/build-class.sh <clase> [campo] [paquete]
#
# Clases:
#   light   C pequeño (librerías y herramientas ligeras)
#   medium  C/C++ mediano (chawan, go, python)
#   heavy   C++/Rust pesado (firefox, llvm, mesa, kicad)
#   link    una sola tarea de enlace, hilos de lld limitados
#
# Campos: jobs | cflags | cxxflags | ldflags | rustflags | goamd64 |
#         makeflags | env
# (por defecto: jobs).
#
# Si se pasa <paquete>, se aplican las reglas de tools/kiss_flags (o de
# KISS_FLAGS_FILE) para ese paquete y sus lotes, en el orden del archivo.
# Los trabajos se calculan con la RAM disponible real, menos una reserva
# para el sistema. BUILD_CLASS_MEM_KB fija la RAM disponible (KB) de forma
# determinista y BUILD_CLASS_NPROC fija los hilos visibles; ambas existen
# para pruebas herméticas.

set -e

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
flags_file=${KISS_FLAGS_FILE:-$here/kiss_flags}

die() { printf '%s\n' "$*" >&2; exit 2; }

class=${1:-}
field=${2:-jobs}
pkg=${3:-}

case $class in
    light|medium|heavy|link) ;;
    *) die "clase desconocida: ${class:-<vacía>} (esperado light|medium|heavy|link)" ;;
esac

case $field in
    jobs|cflags|cxxflags|ldflags|rustflags|goamd64|makeflags|env) ;;
    *) die "campo desconocido: $field" ;;
esac

if [ -n "${KISS_FLAGS_FILE:-}" ] && [ ! -f "$flags_file" ]; then
    die "KISS_FLAGS_FILE no existe: $flags_file"
fi

# Devuelve las flags extra de un paquete para un campo de tools/kiss_flags.
kiss_flags_for() {
    _kf_pkg=$1
    _kf_field=$2
    [ -n "$_kf_pkg" ] || return 0
    [ -f "$flags_file" ] || return 0

    awk -v pkg="$_kf_pkg" -v field="$_kf_field" '
    function trim(s) {
        sub(/^[ \t]+/, "", s)
        sub(/[ \t]+$/, "", s)
        return s
    }
    { lines[NR] = $0 }
    END {
        bad = 0
        for (i = 1; i <= NR; i++) {
            line = trim(lines[i])
            if (line == "" || line ~ /^#/) continue
            n = split(line, a, /[ \t]+/)
            if (a[1] == "batch") {
                if (n < 3) {
                    print "kiss_flags: linea batch invalida: " line > "/dev/stderr"
                    bad = 1
                } else {
                    for (j = 3; j <= n; j++)
                        if (a[j] == pkg) member[a[2]] = 1
                }
                continue
            }
            if (n < 3) {
                print "kiss_flags: linea invalida: " line > "/dev/stderr"
                bad = 1
                continue
            }
            if (a[2] != "cflags" && a[2] != "cxxflags" &&
                a[2] != "ldflags" && a[2] != "rustflags" &&
                a[2] != "goamd64") {
                print "kiss_flags: campo desconocido: " a[2] > "/dev/stderr"
                bad = 1
            }
        }
        if (bad) exit 2

        out = ""
        for (i = 1; i <= NR; i++) {
            line = trim(lines[i])
            if (line == "" || line ~ /^#/) continue
            n = split(line, a, /[ \t]+/)
            if (a[1] == "batch" || n < 3 || a[2] != field) continue
            sel = a[1]
            if (sel ~ /^@/) {
                if (!(substr(sel, 2) in member)) continue
            } else if (sel != pkg) continue
            flags = ""
            for (j = 3; j <= n; j++)
                flags = flags (j > 3 ? " " : "") a[j]
            out = out (out == "" ? "" : " ") flags
        }
        if (out != "") print out
    }
    ' "$flags_file"
}

add_flags() {
    if [ -n "$2" ]; then
        if [ -n "$1" ]; then printf '%s %s' "$1" "$2"; else printf '%s' "$2"; fi
    else
        printf '%s' "$1"
    fi
}

# --- presupuesto de RAM ----------------------------------------------------
# Reserva para el sistema (shells, X, servicios) más un margen de seguridad
# para picos de enlace antes de que el zram absorba.
reserve_kb=786432   # 768 MiB

mem_kb=${BUILD_CLASS_MEM_KB:-}
if [ -z "$mem_kb" ]; then
    mem_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
fi
[ -n "$mem_kb" ] || die 'no se pudo leer MemAvailable'

usable_kb=$((mem_kb - reserve_kb))
[ "$usable_kb" -gt 0 ] || usable_kb=0

nproc=${BUILD_CLASS_NPROC:-$(nproc 2>/dev/null || echo 4)}

# --- modelo por clase ------------------------------------------------------
# ram_job_kb: RAM estimada por trabajo de compilación en paquetes de la clase.
# cap: tope de trabajos simultáneos de esa clase.
#
# Los valores salen de mediciones reales del pico de RSS (VmHWM) por trabajo
# en esta máquina, con un factor de seguridad:
#   light  = 68-74 MB medidos (C pequeño)  -> 256 MiB por trabajo, tope nproc
#   medium = sin medicion directa          -> 512 MiB por trabajo, tope 8
#   heavy  = 230-384 MB medidos (C++ de LLVM con -O2) -> 768 MiB, tope 4
# El tope de heavy son 4 porque el enlace de un binario grande (libLLVM.so,
# libxul con ThinLTO) pide del orden de 3 GB y debe caber junto a los
# trabajos que sigan compilando.
case $class in
    light)  ram_job_kb=262144  cap=$nproc ;;
    medium) ram_job_kb=524288  cap=8 ;;
    heavy)  ram_job_kb=786432  cap=4 ;;
esac

if [ "$class" = link ]; then
    # El enlace grande es el que tumba la máquina: un solo trabajo.
    jobs=1
else
    jobs=$((usable_kb / ram_job_kb))
    [ "$jobs" -ge 1 ] || jobs=1
    [ "$jobs" -le "$cap" ] || jobs=$cap
fi

# Hilos de lld para el enlace: nunca más de 4 ni más que los trabajos.
# jobs >= 1 siempre, así que lld_threads >= 1.
lld_threads=$((jobs < 4 ? jobs : 4))

# --- flags por clase -------------------------------------------------------
base_cflags='-pipe -march=native -mtune=native'

case $class in
    light)  cflags="-O3 $base_cflags" ;;
    medium) cflags="-O2 $base_cflags" ;;
    heavy)  cflags="-O2 $base_cflags" ;;
    link)   cflags="-O2 $base_cflags" ;;
esac
cxxflags=$cflags
ldflags="-fuse-ld=lld -Wl,--threads=$lld_threads -Wl,-O2 -Wl,-s"
rustflags=${RUSTFLAGS:-}
goamd64=${GOAMD64:-}
makeflags="-j$jobs"

# --- flags por paquete o lote ---------------------------------------------
if [ -n "$pkg" ]; then
    extra=$(kiss_flags_for "$pkg" cflags)
    cflags=$(add_flags "$cflags" "$extra")
    extra=$(kiss_flags_for "$pkg" cxxflags)
    cxxflags=$(add_flags "$cxxflags" "$extra")
    extra=$(kiss_flags_for "$pkg" ldflags)
    ldflags=$(add_flags "$ldflags" "$extra")
    extra=$(kiss_flags_for "$pkg" rustflags)
    rustflags=$(add_flags "$rustflags" "$extra")
    extra=$(kiss_flags_for "$pkg" goamd64)
    goamd64=$(add_flags "$goamd64" "$extra")
fi

case $field in
    jobs)      printf '%s\n' "$jobs" ;;
    cflags)    printf '%s\n' "$cflags" ;;
    cxxflags)  printf '%s\n' "$cxxflags" ;;
    ldflags)   printf '%s\n' "$ldflags" ;;
    rustflags) printf '%s\n' "$rustflags" ;;
    goamd64)   printf '%s\n' "$goamd64" ;;
    makeflags) printf '%s\n' "$makeflags" ;;
    env)
        printf 'export CFLAGS="%s"\n' "$cflags"
        printf 'export CXXFLAGS="%s"\n' "$cxxflags"
        printf 'export LDFLAGS="%s"\n' "$ldflags"
        [ -z "$rustflags" ] || printf 'export RUSTFLAGS="%s"\n' "$rustflags"
        [ -z "$goamd64" ] || printf 'export GOAMD64="%s"\n' "$goamd64"
        printf 'export KISS_JOBS="%s"\n' "$jobs"
        printf 'export CMAKE_BUILD_PARALLEL_LEVEL="%s"\n' "$jobs"
        printf 'export CARGO_BUILD_JOBS="%s"\n' "$jobs"
        printf 'export MAKEFLAGS="%s"\n' "$makeflags"
        ;;
    *)
        # La validación de arriba ya lo impide; este caso evita que un
        # campo nuevo que se añadiera solo a la lista se quede mudo.
        die "campo desconocido: $field"
        ;;
esac
