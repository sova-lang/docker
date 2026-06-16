# Sova Docker images

Multi-arch Docker images for the [Sova](https://github.com/sova-lang/sova)
language. Bundles the Sova compiler with a Go toolchain so
`sova build` works inside the container without any host setup —
designed for CI pipelines and reproducible cross-platform builds.

Published on GitHub Container Registry:

```
ghcr.io/sova-lang/sova:latest
ghcr.io/sova-lang/sova:v1.2.3   # specific Sova release
ghcr.io/sova-lang/sova:1.2      # major.minor floating tag
ghcr.io/sova-lang/sova:1        # major floating tag
```

Available platforms: `linux/amd64`, `linux/arm64`.

## Quick start

Compile a Sova project from your shell:

```sh
docker run --rm \
    -v "$(pwd)":/workspace \
    ghcr.io/sova-lang/sova:latest build
```

The image's working directory is `/workspace`, so a single bind mount
is enough. Outputs land in `dist/` and `.output/` on the host (since
they're inside the mount).

Other common subcommands:

```sh
# Type-check without emitting code.
docker run --rm -v "$(pwd)":/workspace ghcr.io/sova-lang/sova:latest check src/main.sova

# Run tests.
docker run --rm -v "$(pwd)":/workspace ghcr.io/sova-lang/sova:latest test

# Dev server with hot reload.
docker run --rm -p 8080:8080 -v "$(pwd)":/workspace ghcr.io/sova-lang/sova:latest dev
```

## Multi-stage app Dockerfile

The compiled Sova backend is a fully-static Go binary (CGO is off by
default), so the production image can be `FROM scratch` and weigh in
at ~10-20 MB:

```dockerfile
# syntax=docker/dockerfile:1.7

FROM ghcr.io/sova-lang/sova:v1.2.3 AS build
COPY . /workspace
RUN sova build

FROM scratch
COPY --from=build /workspace/dist/output /app
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=build /usr/share/zoneinfo /usr/share/zoneinfo
ENTRYPOINT ["/app"]
```

A few notes:

- **CA certs** are needed by anything that calls outbound HTTPS
  (`std/fetch`, OAuth, database TLS). Copy them from the build stage
  where they already exist.
- **`zoneinfo`** is needed by `std/time` when the app calls
  `time.zone("Europe/Berlin")` or similar IANA-zone lookups. Skip the
  `zoneinfo` copy if your app only uses `time.utc()` or fixed-offset
  zones.
- **Frontend assets** (the `dist/assets/*.js` esbuild output) are
  baked into the binary by the Sova compiler via `//go:embed`, so
  there's nothing else to copy.
- For a slightly safer runtime base than `scratch`, use
  `gcr.io/distroless/static-debian12` — same near-zero footprint,
  but includes a non-root user and a working `/tmp`.

### Pin the Sova version

Use a specific tag (`v1.2.3`, `1.2`, or `1`) rather than `latest` in
production. The `latest` tag follows whatever's newest and will
upgrade you across breaking changes silently — fine for trying
things out, painful in a build that has to ship reproducibly.

## GitHub Actions snippet

```yaml
name: build
on: [push]
jobs:
  build:
    runs-on: ubuntu-latest
    container:
      image: ghcr.io/sova-lang/sova:v1.2.3
    steps:
      - uses: actions/checkout@v4
      - run: sova check
      - run: sova test
      - run: sova build
      - uses: actions/upload-artifact@v4
        with:
          name: app
          path: dist/output
```

Or, if you'd rather not run inside the container:

```yaml
- name: Build Sova app
  run: |
    docker run --rm \
        -v "${{ github.workspace }}":/workspace \
        ghcr.io/sova-lang/sova:v1.2.3 build
```

## GitLab CI snippet

```yaml
build:
  image: ghcr.io/sova-lang/sova:v1.2.3
  script:
    - sova check
    - sova test
    - sova build
  artifacts:
    paths:
      - dist/output
```

## Caching Go modules

Sova's backend codegen calls `go build`, which downloads Go module
dependencies on first use. For CI runs that build the same project
repeatedly, mount a persistent Go module cache:

```sh
docker run --rm \
    -v "$(pwd)":/workspace \
    -v sova-go-cache:/go/pkg/mod \
    -v sova-build-cache:/root/.cache/go-build \
    ghcr.io/sova-lang/sova:v1.2.3 build
```

In GitHub Actions, use `actions/cache@v4` against `~/.cache/go-build`
and `~/go/pkg/mod` if you run the steps outside the container, or
mount named volumes when running inside.

## Building locally

This repo ships a `build.sh` helper for local image work:

```sh
./build.sh --load            # current-arch only, loads into local Docker
./build.sh --push            # multi-arch, push to ghcr.io/sova-lang/sova
SOVA_VERSION=v1.2.3 ./build.sh --load
IMAGE=myrepo/sova ./build.sh --push
```

By default it builds with `SOVA_VERSION=latest` and pushes to
`ghcr.io/sova-lang/sova`. The `--push` flow needs `docker login
ghcr.io` first.

The image is also buildable directly with `docker buildx`:

```sh
docker buildx build \
    --build-arg SOVA_VERSION=v1.2.3 \
    --platform linux/amd64,linux/arm64 \
    --tag ghcr.io/sova-lang/sova:v1.2.3 \
    --push .
```

## Releases

Tag this repo with the same version as the underlying Sova release
(e.g. push tag `v1.2.3` here when Sova `v1.2.3` ships). The
`publish.yml` workflow then builds multi-arch and pushes:

- `ghcr.io/sova-lang/sova:v1.2.3` (exact)
- `ghcr.io/sova-lang/sova:1.2` (minor floating)
- `ghcr.io/sova-lang/sova:1` (major floating)
- `ghcr.io/sova-lang/sova:latest`

Manual builds without a tag are possible via the workflow's
`workflow_dispatch` input.

## What's inside

| Component | Version |
| --- | --- |
| Sova compiler | per `SOVA_VERSION` build arg |
| Go toolchain | 1.25 (matches Sova's `go.mod` floor) |
| Alpine base | 3.21 |
| git, ca-certificates, tzdata | latest from Alpine |

The build-stage image weighs ~250 MB (Go toolchain dominates). The
images you produce *from* it can be as small as `FROM scratch`
allows — see the multi-stage pattern above.

## Why a Go toolchain?

`sova build` doesn't produce a binary directly. It transpiles Sova
to Go in `.sova/build/` and shells out to `go build` to produce the
final executable. That means anyone compiling a Sova project needs
Go installed too. Bundling them removes the friction — `docker run
sova:latest build` is one command instead of "install Sova, install
Go, agree on versions, then build".

The Sova compiler itself is a single static Go binary
(~57 MB), but the produced apps need the Go toolchain at build time
only — the final compiled app has no Go runtime dependency.
