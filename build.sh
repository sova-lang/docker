#!/usr/bin/env bash
# Local helper for building the Sova Docker image. Wraps `docker buildx`
# with sane defaults so you don't have to remember the multi-arch
# flags. Builds amd64 + arm64 by default; pass --load to keep the
# build local (single-arch only), or --push to publish to a registry.
#
# Usage:
#   ./build.sh                            # build multi-arch, no push, no load (cache-only)
#   ./build.sh --load                     # build current-arch, load into the local docker daemon
#   ./build.sh --push                     # build multi-arch, push to ghcr.io/sova-lang/sova
#   SOVA_VERSION=v1.2.3 ./build.sh --push # pin the bundled Sova version
#   IMAGE=myrepo/sova ./build.sh --push   # publish to a different registry

set -euo pipefail

REPO="${IMAGE:-ghcr.io/sova-lang/sova}"
SOVA_VERSION="${SOVA_VERSION:-latest}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
ACTION="cache"

for arg in "$@"; do
    case "$arg" in
        --push)  ACTION=push ;;
        --load)  ACTION=load ;;
        --cache) ACTION=cache ;;
        -h|--help)
            sed -n '2,15p' "$0"; exit 0 ;;
        *)
            echo "unknown flag: $arg" >&2; exit 1 ;;
    esac
done

if [ "$ACTION" = "load" ]; then
    # --load only supports a single platform — pick the host's arch.
    HOST_ARCH=$(uname -m)
    case "$HOST_ARCH" in
        x86_64|amd64) PLATFORMS=linux/amd64 ;;
        aarch64|arm64) PLATFORMS=linux/arm64 ;;
        *) echo "unsupported host arch: $HOST_ARCH" >&2; exit 1 ;;
    esac
fi

TAGS=()
case "$SOVA_VERSION" in
    latest)
        TAGS+=(--tag "${REPO}:latest") ;;
    v*)
        # Strip leading "v" for SemVer-style sub-tags.
        VER="${SOVA_VERSION#v}"
        MAJOR="${VER%%.*}"
        MINOR_REST="${VER#${MAJOR}.}"
        MINOR="${MINOR_REST%%.*}"
        TAGS+=(--tag "${REPO}:${SOVA_VERSION}")
        TAGS+=(--tag "${REPO}:${MAJOR}.${MINOR}")
        TAGS+=(--tag "${REPO}:${MAJOR}")
        TAGS+=(--tag "${REPO}:latest")
        ;;
    *)
        TAGS+=(--tag "${REPO}:${SOVA_VERSION}") ;;
esac

echo "==> building ${REPO} (sova=${SOVA_VERSION}, platforms=${PLATFORMS}, action=${ACTION})"

ARGS=(
    buildx build
    --build-arg "SOVA_VERSION=${SOVA_VERSION}"
    --platform "${PLATFORMS}"
    "${TAGS[@]}"
)

case "$ACTION" in
    push)  ARGS+=(--push) ;;
    load)  ARGS+=(--load) ;;
    cache) ARGS+=(--output=type=cacheonly) ;;
esac

ARGS+=(.)

exec docker "${ARGS[@]}"
