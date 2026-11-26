# Image de compilation d'Aseprite (Linux x86_64 / arm64)
#
# Le code source n'est PAS copié dans l'image : il est monté au moment de
# l'exécution par build-with-docker.sh. L'image ne contient que la chaîne de
# compilation et la bibliothèque Skia pré-compilée, ce qui permet de
# recompiler de façon incrémentale sans reconstruire l'image.
#
# Construction manuelle :
#   docker build -t aseprite-build:local -f docker/Dockerfile docker
#
# Voir docker/README.md pour l'utilisation.

# syntax=docker/dockerfile:1

FROM ubuntu:22.04

ARG DEBIAN_FRONTEND=noninteractive

# Version de Skia requise par Aseprite/laf. La valeur par défaut correspond
# au fichier laf/misc/skia-tag.txt de ce dépôt ; build-with-docker.sh la
# transmet automatiquement via --build-arg.
# Paquets disponibles sur https://github.com/aseprite/skia/releases
ARG SKIA_TAG=m124-08a5439a6b

# TARGETARCH est fourni automatiquement par BuildKit/buildah (amd64, arm64...).
ARG TARGETARCH

######################################################################
# Dépendances de compilation

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential \
      clang \
      cmake \
      ninja-build \
      ccache \
      pkg-config \
      file \
      python3 \
      git \
      curl \
      ca-certificates \
      unzip \
      libx11-dev \
      libxcursor-dev \
      libxi-dev \
      libxrandr-dev \
      libgl1-mesa-dev \
      libfontconfig1-dev \
      libpixman-1-dev \
      libfreetype6-dev \
      libharfbuzz-dev \
      zlib1g-dev \
 && rm -rf /var/lib/apt/lists/*

######################################################################
# Skia pré-compilé

RUN set -eux; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    case "$arch" in \
      amd64) skia_arch=x64 ;; \
      arm64) skia_arch=arm64 ;; \
      *) echo "Architecture non supportée : $arch" >&2; exit 1 ;; \
    esac; \
    url="https://github.com/aseprite/skia/releases/download/${SKIA_TAG}/Skia-Linux-Release-${skia_arch}.zip"; \
    echo "Téléchargement de $url"; \
    mkdir -p /opt/skia; \
    curl -fsSL --retry 3 --retry-delay 2 -o /tmp/skia.zip "$url"; \
    unzip -q /tmp/skia.zip -d /opt/skia; \
    rm -f /tmp/skia.zip; \
    test -f "/opt/skia/out/Release-${skia_arch}/libskia.a"; \
    echo "$skia_arch" > /opt/skia-arch

######################################################################
# Script de compilation

COPY build-aseprite.sh /usr/local/bin/build-aseprite
RUN chmod +x /usr/local/bin/build-aseprite

WORKDIR /src

# Par défaut : compile Aseprite. ``docker run <image> bash`` ouvre un shell.
ENTRYPOINT ["/usr/local/bin/build-aseprite"]
