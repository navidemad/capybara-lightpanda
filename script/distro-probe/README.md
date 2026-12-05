# Debug Lightpanda on another Linux distribution

From the repository root, give the runner one or more Linux image references. For each image it prints the distribution, architecture and libc, builds the gem from this checkout, provisions the gem’s default browser, then visits a local Rack page and clicks a button that changes the DOM. Each image gets a fresh container. A failure leaves its diagnostic in the output, the other images still run, and the runner returns the first failing exit status.

```sh
script/distro-probe/run --platform linux/arm64 \
  ruby:4.0.10-slim-bookworm ruby:4.0.10-slim-trixie
```

With browser 1.0.7 on arm64, Bookworm reports a missing GLIBC_2.38 and Trixie passes. Bookworm on x86_64 meets that browser’s lower glibc requirement. Set the platform explicitly when comparing hosts. Pin images by digest when an investigation needs the exact same root filesystem.

The host needs Bash and a running local container engine. Docker is the default. Pass `--runtime podman` or `--runtime container` for Podman or Apple’s container CLI. Foreign architectures require emulation support from the engine.

## Change one variable

```sh
# Reproduce a report against a published gem and a specific upstream release.
script/distro-probe/run --gem-version 0.23.0 --browser-version 1.0.7 ruby:4.0.10-slim-trixie

# Exercise an upstream PR build through the actual driver.
script/distro-probe/run --binary ./zig-out/bin/lightpanda ruby:4.0.10-slim-trixie

# Isolate the executable and dynamic loader, even in images without Ruby.
script/distro-probe/run --bare --binary ./zig-out/bin/lightpanda debian:bookworm-slim alpine:3.23
```

Supply a Linux executable built for the target architecture. The normal smoke test uses that file as `browser_path`. In bare mode the runner executes its `version` command directly. Both modes show the failing subprocess output.

## Investigate a different failure

Pass a command after `--` to replace the smoke test. It starts in `/tmp` after gem installation. Add `--bare` to run it before any packages are installed. Use `-- sh` for an interactive shell with a terminal attached.

```sh
script/distro-probe/run --workspace ./fixtures ruby:4.0.10-slim-trixie -- ruby /workspace/repro.rb
script/distro-probe/run --bare ubuntu:24.04 fedora:latest -- sh -c 'uname -m; getconf GNU_LIBC_VERSION'
```

The checkout is mounted read-only at `/source`. An optional fixture or app directory is mounted read-only at `/workspace`. For a Rails reproduction, copy the app into `/tmp` inside the container before installing its bundle or creating a test database. Set up any application-specific packages or services there. See the [real-app harness](../real-app/README.md) for reproducing the repository’s CI targets.

For the gem smoke test, a Ruby image with a compatible Ruby version is the shortest path. Slim images can install compilers through apt, apk or dnf. Plain distribution images use their packaged Ruby when available, which must meet the chosen gem’s minimum version. Other images can supply Ruby, its development headers, RubyGems, Make and a C++ compiler. Package setup needs network access and a user permitted to install packages. The container is removed at exit. To keep evidence, capture the runner’s output on the host.

```bash
set -o pipefail
script/distro-probe/run ruby:4.0.10-slim-trixie 2>&1 | tee distro-probe.log
```
