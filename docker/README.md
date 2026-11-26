# Compilation d'Aseprite avec Docker / Podman

Cette configuration compile Aseprite dans un conteneur Linux (Ubuntu 22.04)
et laisse le binaire exécutable directement sur la machine hôte, dans le
répertoire `build-docker/bin/`.

Elle fonctionne avec **Docker** et **Podman**, en rootless comme en rootful.

## Prérequis

- Docker ou Podman installé et fonctionnel.
- `git` (pour récupérer les sous-modules du dépôt).
- Environ 10 Go d'espace disque libre (image, Skia, objets de compilation).
- Une connexion Internet lors de la première construction (paquets Ubuntu et
  Skia pré-compilé depuis GitHub).

Aucune dépendance de compilation n'est nécessaire sur l'hôte : `clang`,
`cmake`, `ninja`, les bibliothèques X11/fontconfig, etc. sont dans l'image.

## Démarrage rapide

Depuis la racine du dépôt :

```bash
./build-with-docker.sh
```

La première exécution :

1. initialise les sous-modules Git s'ils ne le sont pas ;
2. construit l'image Docker (dépendances + Skia) ;
3. compile Aseprite.

Le binaire est ensuite disponible sur l'hôte :

```bash
./build-docker/bin/aseprite
```

La première compilation prend généralement entre 10 et 30 minutes selon la
machine ; les suivantes sont incrémentales (quelques secondes si rien n'a
changé) grâce au répertoire `build-docker/` et au cache `ccache` conservés.

Le dossier `build-docker/bin/data/` doit rester à côté du binaire : Aseprite
y lit ses thèmes, polices, palettes, traductions, etc. Pour transporter
l'application, copiez tout le dossier `build-docker/bin/`.

Pour obtenir une copie propre dans `dist/` :

```bash
./build-with-docker.sh --export
# → dist/aseprite-linux-x86_64/aseprite
#   dist/aseprite-linux-x86_64/data/...
```

## Options

```
--release           Compilation optimisée (Release).
--debug             Compilation de débogage (Debug).
                    Défaut : RelWithDebInfo.
--clean             Supprime build-docker/ avant de compiler.
--export            Copie le résultat dans dist/aseprite-linux-<arch>/.
--shell             Ouvre un shell dans le conteneur.
--rebuild-image     Reconstruit l'image (utile si Skia change).
-j, --jobs N        Nombre de tâches de compilation (défaut : nproc).
-h, --help          Aide.
```

Les options CMake supplémentaires se passent après `--` :

```bash
./build-with-docker.sh -- -DENABLE_PSD=ON -DENABLE_TESTS=ON
```

Variables d'environnement utiles :

| Variable                 | Défaut                  | Rôle                          |
|--------------------------|-------------------------|-------------------------------|
| `CONTAINER_ENGINE`       | détection auto          | `docker` ou `podman`          |
| `ASEPRITE_DOCKER_IMAGE`  | `aseprite-build:local`  | nom/tag de l'image            |
| `BUILD_TYPE`             | `RelWithDebInfo`        | type de build CMake           |
| `JOBS`                   | `nproc`                 | parallélisme                  |
| `ASEPRITE_DOCKER_CCACHE` | `.docker-cache/ccache`  | cache de compilation          |

Exemples :

```bash
# Utiliser explicitement Podman
CONTAINER_ENGINE=podman ./build-with-docker.sh

# Compilation Release avec 8 tâches
./build-with-docker.sh --release -j 8

# Repartir de zéro
./build-with-docker.sh --clean
```

## Comment ça marche

- `docker/Dockerfile` construit une image contenant uniquement la chaîne de
  compilation et la bibliothèque **Skia pré-compilée** de
  [aseprite/skia](https://github.com/aseprite/skia/releases). Le tag Skia est
  lu automatiquement dans `laf/misc/skia-tag.txt` et transmis via
  `--build-arg`.
- `build-with-docker.sh` monte le dépôt dans `/src` et lance
  `docker/build-aseprite.sh` (l'entrypoint de l'image). Le script configure
  CMake puis compile la cible `aseprite`.
- Le répertoire de compilation est `build-docker/` **dans le dépôt**, donc
  visible sur l'hôte et conservé entre deux exécutions : seuls les fichiers
  modifiés sont recompilés. Un cache `ccache` est également conservé dans
  `.docker-cache/ccache/`.
- L'UID/GID de l'hôte est réutilisé dans le conteneur (via `--user` ou
  `--userns=keep-id` pour Podman rootless) afin que les fichiers produits
  appartiennent à votre utilisateur et non à `root`.

## Compatibilité du binaire

Le binaire est compilé sous Ubuntu 22.04 avec `clang` et **libstdc++**. Il
utilise la glibc 2.35 : il fonctionne sur les distributions hôtes avec une
glibc au moins aussi récente (Ubuntu 22.04+, Debian 12+, Fedora 36+, Arch,
etc.). Sur une distribution plus ancienne, il faudra adapter l'image de base
(`FROM ubuntu:...`) et vérifier la compatibilité de Skia.

Le binaire reste lié dynamiquement aux bibliothèques graphiques de l'hôte
(X11, Xcursor, Xi, Xrandr, OpenGL, fontconfig). Installez-les si nécessaire :

```bash
# Debian/Ubuntu
sudo apt install libx11-6 libxcursor1 libxi6 libxrandr2 libgl1 libfontconfig1 libfreetype6

# Fedora
sudo dnf install libX11 libXcursor libXi libXrandr mesa-libGL fontconfig freetype
```

L'architecture est détectée automatiquement : sur x86_64, l'image télécharge
Skia x64 ; sur arm64, Skia arm64. Pour compiler pour une autre architecture
que celle de l'hôte, utilisez `podman build --platform` / `docker buildx` et
adaptez la commande d'exécution.

## Dépannage

**Les sous-modules ne sont pas initialisés**

```bash
git submodule update --init --recursive
```

**Erreur réseau pendant la construction de l'image**

La construction télécharge les paquets Ubuntu et Skia. Relancez la commande ;
les couches déjà construites sont réutilisées.

**Skia a changé (mise à jour du fork)**

Le tag est relu à chaque construction de l'image, mais l'image existante
n'est pas reconstruite automatiquement :

```bash
./build-with-docker.sh --rebuild-image
```

**Permission refusée sur les fichiers de `build-docker/`**

Cela peut arriver si une compilation a été lancée en root (par exemple avec
`sudo docker`). Corrigez avec :

```bash
sudo chown -R "$USER":"$(id -g)" build-docker .docker-cache
```

## Fichiers

```
build-with-docker.sh        script principal (hôte)
docker/Dockerfile           image de compilation
docker/build-aseprite.sh    script exécuté dans le conteneur
docker/README.md            ce document
build-docker/               objets de compilation et binaire (ignoré par Git)
dist/                       export du binaire via --export (ignoré par Git)
.docker-cache/ccache/       cache de compilation (ignoré par Git)
```
