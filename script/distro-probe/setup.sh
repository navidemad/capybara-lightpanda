#!/bin/sh
set -eu

cd /tmp
cat /etc/os-release
uname -m
getconf GNU_LIBC_VERSION 2>/dev/null || ldd --version 2>&1 || true

if [ "${PROBE_BARE:-}" = 1 ]; then
  if [ "$#" -gt 0 ]; then exec "$@"; fi
  exec "$LIGHTPANDA_PATH" version
fi

# Function-local arguments keep the caller's custom command intact.
install_tools() {
  set --
  if command -v apt-get >/dev/null; then
    if ! command -v gem >/dev/null; then set -- ruby-full; fi
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends build-essential ca-certificates "$@"
  elif command -v apk >/dev/null; then
    if ! command -v gem >/dev/null; then set -- ruby ruby-dev; fi
    apk add --no-cache build-base ca-certificates "$@"
  elif command -v dnf >/dev/null; then
    if ! command -v gem >/dev/null; then set -- ruby ruby-devel rubygems; fi
    dnf install -y gcc-c++ make ca-certificates "$@"
  else
    echo "Supply an image with Ruby, RubyGems, Ruby headers, make and a C++ compiler, or use --bare." >&2
    exit 2
  fi
}
if ! command -v gem >/dev/null || ! command -v make >/dev/null || ! command -v c++ >/dev/null; then
  install_tools
fi
ruby -v
if [ -n "${PROBE_GEM_VERSION:-}" ]; then
  gem install --no-document --version "$PROBE_GEM_VERSION" capybara-lightpanda
else
  (cd /source && gem build capybara-lightpanda.gemspec --output /tmp/checkout.gem)
  gem install --no-document /tmp/checkout.gem
fi
ruby -rcapybara/lightpanda/version -e 'puts "capybara-lightpanda #{Capybara::Lightpanda::VERSION}"'
if [ "$#" -gt 0 ]; then exec "$@"; fi

if [ -n "${LIGHTPANDA_PATH:-}" ]; then
  "$LIGHTPANDA_PATH" version
else
  capybara-lightpanda install
fi
gem install --no-document puma
exec ruby /source/script/distro-probe/smoke.rb
