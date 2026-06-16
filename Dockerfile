# syntax=docker/dockerfile:1.7

# Sova builder image. Pairs the Sova compiler with a Go toolchain so
# `sova build` (which shells out to `go build` under the hood) works
# inside the container without any additional setup. Designed for CI
# and reproducible Sova builds — bind-mount a project under
# /workspace and run `docker run … sova:<version> build`.
#
# Two build args control what gets baked in:
#   SOVA_VERSION  — git tag of the Sova release to download
#                   (defaults to "latest" → resolves the most recent
#                   release from the sova-lang/sova GitHub API)
#   GO_VERSION    — Go toolchain version (default tracks Sova's own
#                   go.mod requirement; bump in lockstep when Sova
#                   raises its floor)
#
# The image is intentionally multi-arch — `linux/amd64` and
# `linux/arm64` builds resolve to the matching Sova release asset
# automatically.

ARG GO_VERSION=1.25
ARG ALPINE_VERSION=3.21
ARG SOVA_VERSION=latest

# Stage 1: pull the Sova release binary + std/ for the target arch.
# Kept on Alpine so the download stage is tiny (~10 MB) — the actual
# builder image inherits from golang:alpine which already has Alpine.
FROM alpine:${ALPINE_VERSION} AS sova-download
ARG SOVA_VERSION
ARG TARGETARCH

RUN apk add --no-cache curl tar ca-certificates

RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) ARCH_ALIAS=x64 ;; \
        arm64) ARCH_ALIAS=arm64 ;; \
        *) echo "unsupported arch: ${TARGETARCH}"; exit 1 ;; \
    esac; \
    if [ "${SOVA_VERSION}" = "latest" ]; then \
        SOVA_VERSION=$(curl -fsSL https://api.github.com/repos/sova-lang/sova/releases/latest \
            | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
            | head -n1); \
        [ -n "$SOVA_VERSION" ] || { echo "could not resolve latest Sova release"; exit 1; }; \
    fi; \
    echo "downloading sova ${SOVA_VERSION} for linux-${ARCH_ALIAS}"; \
    curl -fsSL -o /tmp/sova.tar.gz \
        "https://github.com/sova-lang/sova/releases/download/${SOVA_VERSION}/sova-linux-${ARCH_ALIAS}.tar.gz"; \
    mkdir -p /sova; \
    tar -xzf /tmp/sova.tar.gz -C /sova; \
    chmod +x /sova/sova; \
    rm /tmp/sova.tar.gz; \
    echo "${SOVA_VERSION}" > /sova/.version

# Stage 2: final builder. Go toolchain + Sova binary + a few CI
# essentials (git for go-mod, ca-certificates for HTTPS, tzdata for
# the user app's runtime if it touches IANA zones).
FROM golang:${GO_VERSION}-alpine${ALPINE_VERSION} AS builder

RUN apk add --no-cache git ca-certificates tzdata

COPY --from=sova-download /sova /sova
ENV PATH=/sova:${PATH}

# CGO off by default — produces fully-static Go binaries that drop
# into FROM scratch / distroless runtime images without further
# fiddling. Users who need cgo can override with `-e CGO_ENABLED=1`.
ENV CGO_ENABLED=0
ENV GOFLAGS=-buildvcs=false

LABEL org.opencontainers.image.source="https://github.com/sova-lang/docker"
LABEL org.opencontainers.image.description="Sova compiler with Go toolchain, for compiling Sova projects in CI."
LABEL org.opencontainers.image.licenses="MIT"

WORKDIR /workspace

# Default to printing help so `docker run sova:latest` is a no-op
# discovery command. Override with any sova subcommand:
#   docker run … sova:latest build
#   docker run … sova:latest check src/main.sova
#   docker run … -p 8080:8080 sova:latest dev
ENTRYPOINT ["sova"]
CMD ["--help"]
