#!/usr/bin/env bash
#
# Compile Aseprite dans un conteneur Linux et laisse le binaire sur l'hôte.
#
# Utilisation :
#   ./build-with-docker.sh              # compilation (RelWithDebInfo)
#   ./build-with-docker.sh --release    # compilation optimisée (Release)
#   ./build-with-docker.sh --debug      # compilation Debug
#   ./build-with-docker.sh --clean      # repart de zéro (supprime build-docker/)
#   ./build-with-docker.sh --export     # copie le résultat dans dist/
#   ./build-with-docker.sh --shell      # shell interactif dans le conteneur
#   ./build-with-docker.sh --rebuild-image
#   ./build-with-docker.sh -- -DENABLE_PSD=ON   # options CMake supplémentaires
#
# Variables d'environnement :
#   CONTAINER_ENGINE       docker ou podman (détection automatique)
#   ASEPRITE_DOCKER_IMAGE  nom de l'image (défaut : aseprite-build:local)
#   BUILD_TYPE             type de build CMake
#   JOBS                   nombre de tâches de compilation
#   ASEPRITE_DOCKER_CCACHE répertoire de cache ccache
#
# Le résultat est écrit dans build-docker/bin/ (aseprite + data/).
# Pour distribuer le binaire, utilisez --export : dist/aseprite-linux-<arch>/

set -euo pipefail

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$repo_dir"

IMAGE="${ASEPRITE_DOCKER_IMAGE:-aseprite-build:local}"
BUILD_TYPE="${BUILD_TYPE:-RelWithDebInfo}"
JOBS="${JOBS:-}"
CMAKE_EXTRA_ARGS="${CMAKE_EXTRA_ARGS:-}"

DO_CLEAN=0
DO_SHELL=0
DO_REBUILD=0
DO_EXPORT=0

usage() {
  cat <<'EOF'
Compile Aseprite dans un conteneur Linux (Docker ou Podman).

Usage : ./build-with-docker.sh [options] [-- options-cmake...]

Options :
  --release           Compilation optimisée (CMAKE_BUILD_TYPE=Release).
  --debug             Compilation de débogage (CMAKE_BUILD_TYPE=Debug).
                      Défaut : RelWithDebInfo.
  --clean             Supprime build-docker/ avant de compiler.
  --export            Copie build-docker/bin/ dans dist/aseprite-linux-<arch>/.
  --shell             Ouvre un shell dans le conteneur (au lieu de compiler).
  --rebuild-image     Reconstruit l'image (dépendances + Skia).
  -j, --jobs N        Nombre de tâches de compilation (défaut : nproc).
  -h, --help          Affiche cette aide.

Tout ce qui suit « -- » est passé tel quel à CMake, par exemple :
  ./build-with-docker.sh -- -DENABLE_PSD=ON -DENABLE_TESTS=ON

Variables d'environnement : CONTAINER_ENGINE, ASEPRITE_DOCKER_IMAGE,
BUILD_TYPE, JOBS, ASEPRITE_DOCKER_CCACHE.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --release)         BUILD_TYPE=Release ;;
    --debug)           BUILD_TYPE=Debug ;;
    --clean)           DO_CLEAN=1 ;;
    --export)          DO_EXPORT=1 ;;
    --shell)           DO_SHELL=1 ;;
    --rebuild-image)   DO_REBUILD=1 ;;
    -j|--jobs)
      [[ $# -ge 2 ]] || { echo "Erreur : --jobs attend un nombre." >&2; exit 1; }
      JOBS="$2"
      shift
      ;;
    -h|--help)         usage; exit 0 ;;
    --)
      shift
      CMAKE_EXTRA_ARGS="$*"
      break
      ;;
    *)
      echo "Erreur : option inconnue « $1 »." >&2
      echo >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

if [[ -n "$JOBS" && ! "$JOBS" =~ ^[0-9]+$ ]]; then
  echo "Erreur : --jobs doit être un nombre entier." >&2
  exit 1
fi

######################################################################
# Moteur de conteneur

engine_ready() {
  "$1" info >/dev/null 2>&1
}

if [[ -n "${CONTAINER_ENGINE:-}" ]]; then
  engine="$CONTAINER_ENGINE"
  command -v "$engine" >/dev/null 2>&1 || {
    echo "Erreur : CONTAINER_ENGINE=$engine est introuvable." >&2
    exit 1
  }
  if ! engine_ready "$engine"; then
    echo "Erreur : le moteur $engine est installé mais injoignable." >&2
    echo "Vérifiez qu'il est démarré (par ex. : sudo systemctl start docker)." >&2
    exit 1
  fi
elif command -v docker >/dev/null 2>&1 && engine_ready docker; then
  engine=docker
elif command -v podman >/dev/null 2>&1 && engine_ready podman; then
  engine=podman
elif command -v docker >/dev/null 2>&1; then
  engine=docker
  echo "Attention : le démon Docker ne répond pas, tentative quand même." >&2
elif command -v podman >/dev/null 2>&1; then
  engine=podman
  echo "Attention : Podman ne répond pas, tentative quand même." >&2
else
  echo "Erreur : ni docker ni podman n'est installé." >&2
  echo "Installez Docker (https://docs.docker.com/engine/install/) ou Podman." >&2
  exit 1
fi
echo "==> Moteur de conteneur : $engine"

######################################################################
# Sous-modules Git

submodule_paths() {
  sed -n 's/^[[:space:]]*path[[:space:]]*=[[:space:]]*//p' "$1"
}

missing_submodule=""
if [[ -f .gitmodules ]]; then
  while IFS= read -r module; do
    [[ -z "$module" ]] && continue
    if [[ ! -f "$module/CMakeLists.txt" &&
          ! -f "$module/Makefile" &&
          ! -f "$module/makefile" &&
          ! -f "$module/Makefile.am" ]]; then
      missing_submodule="$module"
      break
    fi
  done < <(
    submodule_paths .gitmodules
    if [[ -f laf/.gitmodules ]]; then
      submodule_paths laf/.gitmodules | sed 's|^|laf/|'
    fi
  )
fi

if [[ -n "$missing_submodule" ]]; then
  if [[ ! -d .git ]]; then
    echo "Erreur : sous-module « $missing_submodule » manquant." >&2
    echo "Récupérez les sources avec : git clone --recursive <url>" >&2
    exit 1
  fi
  echo "==> Initialisation des sous-modules Git (peut prendre plusieurs minutes)..."
  git submodule update --init --recursive
  if [[ ! -f "$missing_submodule/CMakeLists.txt" &&
        ! -f "$missing_submodule/Makefile" &&
        ! -f "$missing_submodule/makefile" &&
        ! -f "$missing_submodule/Makefile.am" ]]; then
    echo "Erreur : le sous-module « $missing_submodule » est toujours incomplet." >&2
    exit 1
  fi
fi

######################################################################
# Image

skia_tag=""
if [[ -f laf/misc/skia-tag.txt ]]; then
  skia_tag="$(xargs < laf/misc/skia-tag.txt)"
fi

image_exists=0
if "$engine" image inspect "$IMAGE" >/dev/null 2>&1; then
  image_exists=1
fi

if [[ $DO_REBUILD -eq 1 || $image_exists -eq 0 ]]; then
  build_args=(build -t "$IMAGE" -f docker/Dockerfile)
  if [[ -n "$skia_tag" ]]; then
    build_args+=(--build-arg "SKIA_TAG=$skia_tag")
  fi
  echo "==> Construction de l'image $IMAGE..."
  "$engine" "${build_args[@]}" docker
fi

######################################################################
# Options d'exécution

# Relabel SELinux si nécessaire (Fedora/RHEL) pour que le conteneur puisse
# lire/écrire le dépôt monté.
mount_suffix=""
if command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null)" == "Enforcing" ]]; then
  mount_suffix=":Z"
fi

# Faire correspondre l'UID du conteneur à celui de l'hôte pour que les
# fichiers produits dans build-docker/ appartiennent à l'utilisateur.
user_args=()
rootless=0
case "$engine" in
  podman)
    if [[ "$(podman info --format '{{.Host.Security.Rootless}}' 2>/dev/null || echo false)" == "true" ]]; then
      rootless=1
      user_args+=(--userns=keep-id)
    fi
    ;;
  docker)
    if docker info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q 'rootless'; then
      rootless=1
    fi
    ;;
esac
if [[ $rootless -eq 0 ]]; then
  user_args+=(--user "$(id -u):$(id -g)")
fi

run_args=(run --rm)
if [[ $DO_SHELL -eq 1 ]]; then
  if [[ ! -t 0 || ! -t 1 ]]; then
    echo "Erreur : --shell nécessite un terminal interactif." >&2
    exit 1
  fi
  run_args+=(-i -t)
elif [[ -t 0 && -t 1 ]]; then
  run_args+=(-i -t)
fi

ccache_dir="${ASEPRITE_DOCKER_CCACHE:-$repo_dir/.docker-cache/ccache}"
mkdir -p "$ccache_dir"

if [[ $DO_CLEAN -eq 1 ]]; then
  echo "==> Suppression de build-docker/..."
  rm -rf -- "$repo_dir/build-docker"
fi

container_cmd=(build)
if [[ $DO_SHELL -eq 1 ]]; then
  container_cmd=(bash)
fi

run_common=(
  "${run_args[@]}"
  "${user_args[@]}"
  --workdir /src
  -e HOME=/tmp/aseprite-home
  -e BUILD_TYPE="$BUILD_TYPE"
  -e BUILD_DIR=/src/build-docker
  -e JOBS="${JOBS:-$(nproc)}"
  -e CCACHE_DIR=/ccache
  -e CMAKE_EXTRA_ARGS="$CMAKE_EXTRA_ARGS"
  -v "$repo_dir:/src$mount_suffix"
  -v "$ccache_dir:/ccache$mount_suffix"
)

if [[ $DO_SHELL -eq 1 ]]; then
  echo "==> Shell dans $IMAGE (tapez « exit » pour quitter)"
else
  echo "==> Compilation d'Aseprite ($BUILD_TYPE, ${JOBS:-$(nproc)} jobs)..."
fi

"$engine" "${run_common[@]}" "$IMAGE" "${container_cmd[@]}"

# En mode shell, on s'arrête là : il n'y a pas forcément de binaire à vérifier.
if [[ $DO_SHELL -eq 1 ]]; then
  exit 0
fi

######################################################################
# Résultat

binary="$repo_dir/build-docker/bin/aseprite"
if [[ ! -x "$binary" ]]; then
  echo "Erreur : le binaire $binary est introuvable." >&2
  exit 1
fi

echo
echo "==> Terminé."
echo "    Binaire : $binary"
echo "    Données : $repo_dir/build-docker/bin/data/"
echo
echo "    Lancement : $binary"
echo "    (le dossier data/ doit rester à côté du binaire)"

if [[ $DO_EXPORT -eq 1 ]]; then
  dest="$repo_dir/dist/aseprite-linux-$(uname -m)"
  rm -rf -- "$dest"
  mkdir -p -- "$dest"
  cp -a "$repo_dir/build-docker/bin/." "$dest/"
  echo
  echo "==> Export : $dest/aseprite"
fi
