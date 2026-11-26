#!/usr/bin/env bash
#
# Compile Aseprite à l'intérieur du conteneur.
# C'est l'entrypoint par défaut de l'image aseprite-build.
#
# Variables d'environnement :
#   SRC_DIR           sources montées                 (défaut : /src)
#   BUILD_DIR         répertoire de compilation       (défaut : $SRC_DIR/build-docker)
#   BUILD_TYPE        RelWithDebInfo|Release|Debug    (défaut : RelWithDebInfo)
#   JOBS              parallélisme de ninja           (défaut : nproc)
#   TARGET            cible CMake                     (défaut : aseprite)
#   SKIA_DIR          racine de Skia                  (défaut : /opt/skia)
#   SKIA_LIBRARY_DIR  répertoire de libskia.a         (défaut : $SKIA_DIR/out/Release-<arch>)
#   CMAKE_EXTRA_ARGS  arguments CMake supplémentaires
#
# Exemple : docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/src" aseprite-build:local bash

set -euo pipefail

# L'entrypoint accepte :
#   build            -> compile Aseprite (comportement par défaut)
#   <commande...>    -> exécute la commande (ex. bash) sans compiler
if [[ $# -gt 0 ]]; then
  if [[ "$1" == "build" ]]; then
    shift
  else
    exec "$@"
  fi
fi

SRC_DIR="${SRC_DIR:-/src}"
BUILD_DIR="${BUILD_DIR:-$SRC_DIR/build-docker}"
BUILD_TYPE="${BUILD_TYPE:-RelWithDebInfo}"
JOBS="${JOBS:-$(nproc)}"
TARGET="${TARGET:-aseprite}"
SKIA_DIR="${SKIA_DIR:-/opt/skia}"

SKIA_ARCH="$(cat /opt/skia-arch 2>/dev/null || uname -m)"
case "$SKIA_ARCH" in
  x86_64|amd64) SKIA_ARCH=x64 ;;
  aarch64|arm64) SKIA_ARCH=arm64 ;;
esac
SKIA_LIBRARY_DIR="${SKIA_LIBRARY_DIR:-$SKIA_DIR/out/Release-$SKIA_ARCH}"

# HOME est indispensable à CMake/ccache/git. En mode --user, l'UID de l'hôte
# n'a pas forcément d'entrée dans /etc/passwd, on utilise donc un HOME
# inscriptible par n'importe quel UID.
export HOME="${HOME:-/tmp/aseprite-home}"
mkdir -p "$HOME"
export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"
mkdir -p "$CCACHE_DIR"

# Le dépôt monté peut appartenir à un autre UID que celui du conteneur.
git config --global --add safe.directory "$SRC_DIR" >/dev/null 2>&1 || true

######################################################################
# Vérifications

if [[ ! -f "$SRC_DIR/laf/CMakeLists.txt" ]]; then
  cat >&2 <<EOF
Erreur : les sous-modules Git ne sont pas initialisés dans $SRC_DIR.

Depuis la machine hôte, lancez :

    git submodule update --init --recursive

Puis relancez la compilation.
EOF
  exit 1
fi

if [[ ! -f "$SKIA_LIBRARY_DIR/libskia.a" ]]; then
  cat >&2 <<EOF
Erreur : Skia est introuvable dans "$SKIA_LIBRARY_DIR".

L'image a peut-être été construite pour une autre architecture, ou le tag
Skia ne correspond pas. Reconstruisez l'image avec l'option --rebuild-image.
EOF
  exit 1
fi

extra_args=()
if [[ -n "${CMAKE_EXTRA_ARGS:-}" ]]; then
  read -r -a extra_args <<< "$CMAKE_EXTRA_ARGS"
fi

######################################################################
# Configuration et compilation

if git -C "$SRC_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  repo_version="$(git -C "$SRC_DIR" describe --tags --always --dirty 2>/dev/null || true)"
else
  repo_version=""
fi

echo "=========================== ASEPRITE ==============================="
echo "  Sources      : $SRC_DIR${repo_version:+ ($repo_version)}"
echo "  Build        : $BUILD_DIR"
echo "  Type         : $BUILD_TYPE"
echo "  Cible        : $TARGET"
echo "  Jobs         : $JOBS"
echo "  Compilateur  : $CXX ($("$CXX" --version | head -n1))"
echo "  Skia         : $SKIA_LIBRARY_DIR"
echo "===================================================================="

cmake -B "$BUILD_DIR" -S "$SRC_DIR" -G Ninja \
  -DCMAKE_BUILD_TYPE="$BUILD_TYPE" \
  -DCMAKE_CXX_FLAGS:STRING=-stdlib=libstdc++ \
  -DCMAKE_EXE_LINKER_FLAGS:STRING=-stdlib=libstdc++ \
  -DLAF_BACKEND=skia \
  -DSKIA_DIR="$SKIA_DIR" \
  -DSKIA_LIBRARY_DIR="$SKIA_LIBRARY_DIR" \
  "${extra_args[@]}"

echo "=========================== BUILD =================================="
cmake --build "$BUILD_DIR" --target "$TARGET" --parallel "$JOBS"

echo "============================ DONE =================================="
echo "  Binaire : $BUILD_DIR/bin/aseprite"
echo "  Données : $BUILD_DIR/bin/data/"
