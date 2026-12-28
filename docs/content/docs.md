---
title: "Documentation"
description: "Install, configure, and run capybara-lightpanda — the Capybara driver for the Lightpanda headless browser."
---

## Quick start { #install }

### Requirements

| | |
|---|---|
| **Ruby** | ≥ 3.3 — CI covers 3.3 and 4.0 |
| **Capybara** | ≥ 3.0, < 5 |
| **Platforms** | Linux `x86_64` · Linux `aarch64` · macOS Apple Silicon · macOS Intel |
| **Windows** | WSL2 only — Lightpanda publishes no native Windows build |

Anything else raises `UnsupportedPlatformError` at boot, naming the platform it
detected, rather than failing somewhere deep in your suite. On Linux, check the [glibc requirement](#linux-runtime).

### 1. Add the gem

```ruby
# Gemfile
group :test do
  gem "capybara-lightpanda"
end
```

```bash
bundle install
```

### 2. Register the driver

```ruby
# spec/support/capybara.rb (or test/support/capybara.rb)
require "capybara-lightpanda"

Capybara::Lightpanda.configure do |config|
  config.host = "127.0.0.1"
  config.timeout = 15
end

Capybara.default_driver = :lightpanda
Capybara.javascript_driver = :lightpanda
```

Rails system tests don't read `Capybara.javascript_driver` — use `driven_by :lightpanda`.

That's it. There is **no separate browser install step**: on first use the gem
provisions the Lightpanda binary itself — downloaded into `~/.cache/lightpanda/`
(`$XDG_CACHE_HOME/lightpanda/` when set) — then boots `lightpanda serve` on an
ephemeral port and connects over CDP.

Here is how browser provisioning works:

- The download is the Lightpanda release this gem version was validated
  against, kept in a version-scoped file and never refreshed on age. Upgrading
  the gem fetches the next one. [Choose another version](#pinning) if you need to.
- A `lightpanda` already on your `PATH` — Homebrew's, or one you dropped in
  `/usr/local/bin` — is preferred over downloading while that file is missing
  and you haven't chosen a release yourself. It's a deliberate fallback (it
  keeps VCR/WebMock suites from firing surprise HTTP at github.com), not a
  lookup order to lean on: a cached copy wins over `PATH`, and an explicit
  release skips `PATH` entirely. Set `browser_path` to the binary you want
  used unconditionally.
- The download happens inside your test process. If the suite stubs HTTP
  (VCR/WebMock), fetch the binary first, from `bin/setup` and from a CI step:
  `bundle exec capybara-lightpanda install`.

### Linux browser requirements { #linux-runtime }

The official Lightpanda 1.0.11 binary needs glibc 2.38 on arm64 or 2.35 on x86_64.
Debian 12 (Bookworm) ships 2.36, so its x86_64 image meets the requirement.
For arm64, run the browser on Debian 13 (Trixie) or Ubuntu 24.04.
Check the browser host with `uname -m` and `getconf GNU_LIBC_VERSION`.

If the Rails image must stay on Bookworm arm64, run the browser in a compatible
container and configure the driver with `ws_url`. The browser must be able to
reach the Capybara test server. See the [external browser setup](#external-browser)
and [upstream’s architecture requirements](https://github.com/lightpanda-io/browser/pull/4333).

## Configuration { #configuration }

```ruby
Capybara::Lightpanda.configure do |config|
  config.host = "127.0.0.1"   # Lightpanda bind host
  config.port = 0             # CDP port; 0 = OS-assigned ephemeral (pin e.g. 9222 for external tooling)
  config.timeout = 15         # navigation/command timeout (seconds)
  config.process_timeout = 10 # browser startup timeout
  config.browser_path = nil   # path to your own lightpanda binary; nil = the gem manages one
end
```

| Option | Default | Notes |
|---|---|---|
| `host` | `"127.0.0.1"` | Bind address for the CDP server |
| `port` | `0` | `0` = OS-assigned ephemeral port per worker — parallel suites work with zero config. Pin a fixed port for external tooling |
| `timeout` | `15` | Per-CDP-command timeout, also covers navigation polling |
| `process_timeout` | `10` | Wait this long for `lightpanda serve` to start before failing |
| `handshake_timeout` | `5` | Budget for the WebSocket TCP + Upgrade handshake alone. Separate from `timeout` because a handshake either lands in a few hundred ms or never |
| `browser_path` | `nil` | Path to a binary **you** manage — used unconditionally. When `nil` the gem downloads its own copy under `~/.cache/lightpanda/`, falling back to a `lightpanda` on `PATH` while that cache is cold (see [quick start](#install)) |
| `window_size` | `[1920, 1080]` | Drives `window.innerWidth`/`innerHeight` and what `@media` / `matchMedia` evaluate against. Layout is approximate (see [limitations](#limits)). The default mirrors Lightpanda's native viewport, so leaving it alone changes nothing |
| `ws_url` | `nil` | Connect to a Lightpanda you started yourself rather than spawning one — see [external browser](#external-browser). `host`, `port` and `browser_path` are unused when it is set |
| `timezone` | `nil` (host zone) | IANA zone the browser reports through `Date` and `Intl`, e.g. `"America/New_York"`. Set as `TZ` on the browser process only, so your test process and app keep their own zone. Per process, not per test, and unused with `ws_url` — see [limitations](#limits) |
| `init_scripts` | `[]` | JavaScript run in every page and iframe before the page's own scripts: file paths or `{ source: "..." }`, e.g. a fixed clock or a disabled analytics client. Files are read when the driver starts. Cuprite's older `extensions:` is accepted too and runs first. `driver.browser.add_init_script(script)` adds one for the next pages, `reset_session!` included. The blank page a session starts on doesn't run them, as in Chrome |
| `save_path` | `Capybara.save_path` | Where downloaded files land. Downloads stay off when both are `nil` |
| `load_images` | `false` | Fetch images when running a local browser. Image requests then appear in network traffic and count toward network idle. |
| `logger` | `nil` | An IO (or `Capybara::Lightpanda::Logger`) that receives raw CDP traffic. `LIGHTPANDA_DEBUG=1` wires `$stdout` |
| `raise_on_unhandled_modal` | `false` | A JS dialog that opens with no `accept_*`/`dismiss_*` wrapper in flight is resolved by Lightpanda's default (confirm → cancel, prompt → `null`, alert → dismissed), so a runaway `confirm` cancels the action and the spec still passes. `false` prints a warning naming the dialog text; `true` raises `Capybara::Lightpanda::UnhandledModalError` from the click or `visit` that opened it |
| `headless` | `true` | Accepted so option sets written for other drivers keep working, and inert — headless is the only mode Lightpanda has |

### Choosing the browser version { #pinning }

Each version of the gem downloads one Lightpanda release: the one it was
validated against (1.0.11 for this version). It lands in its own
version-scoped file (`~/.cache/lightpanda/lightpanda-1.0.11`) and is never
refreshed on age, so the browser changes only when you upgrade the gem. Cache
that directory in CI and the browser is as reproducible as your `Gemfile.lock`.

To run something else, name it:

```ruby
# spec/support/capybara.rb · or test/support/capybara.rb
Capybara::Lightpanda::Binary.configure do |binary|
  binary.required_version = "1.0.8"     # a tag from lightpanda-io/browser/releases
  # binary.required_version = "nightly" # the rolling nightly, refreshed every 24 hours
end
```

`LIGHTPANDA_VERSION` sets the same thing from the environment, for a CI job
that tries the nightly without touching the code; `required_version` wins when
both are set. The nightly moves under a suite that didn't change a line, and
nightly builds are not archived, so keep it for exploring upstream fixes rather
than for the signal you merge on.

Provision ahead of the suite with the bundled command. It needs no Rails
environment and loads nothing that stubs HTTP:

```bash
bundle exec capybara-lightpanda install            # the version in effect
bundle exec capybara-lightpanda install nightly    # or a release tag
bundle exec capybara-lightpanda install -r ./test/support/capybara.rb  # honor your Binary.configure block
bundle exec capybara-lightpanda install --force    # re-download over a cached file
```

The same command can run your system tests on Lightpanda and sum up the
result, with a link to a pre-filled issue you can send us. The link holds the
counts, the error classes and the versions; test names, paths and page content
stay on your machine:

```bash
bundle exec capybara-lightpanda report                                # bin/rails test:system, or rspec spec/system
bundle exec capybara-lightpanda report -- bin/rails test test/system  # or your own command
```

A nightly can be made reproducible too: download one once, keep
it as a build artifact or bake it into your CI image, and point `browser_path`
at it. The gem never downloads when that is set, so the
browser changes only when you replace the artifact.

The driver enforces the floor on both channels and refuses to start below it —
nightly build ≥ 13033, or release ≥ 1.0.8. The error names the version it found
and how to move off it. The check runs on every path into the driver, including
a browser you started yourself ([external browser](#external-browser)).

Two supporting knobs:

| Knob | Use |
|---|---|
| `browser_path` (driver option) | You manage the binary yourself — a Docker layer, a vendored artifact. The gem never downloads |
| `LIGHTPANDA_CACHE_TIME=0` (env) | Nightly only: treat whatever is already cached as fresh forever. Pair with a pre-provisioning step when the suite blocks outbound HTTP (VCR/WebMock) |

> Suites that stub HTTP need the binary fetched **before** the stubs load, from a
> process with no WebMock/VCR in it: `bundle exec capybara-lightpanda install`

### Dynamic port for parallel tests

Leave `port` at its default of `0`. Each browser binds its own available port, including when several workers start together.

## Setup recipes { #setup }

### Register the driver

```ruby
require "capybara-lightpanda"

Capybara.default_driver = :lightpanda
Capybara.javascript_driver = :lightpanda
```

### Behind an env var

To try the driver without touching a single spec, gate it on an env var so your
existing driver stays the default:

```ruby
if ENV["BROWSER"] == "lightpanda"
  require "capybara-lightpanda"

  Capybara::Lightpanda.configure do |config|
    config.timeout = 15
  end

  Capybara.javascript_driver = :lightpanda
end
```

For Rails system tests, apply the same condition where the suite calls `driven_by` and select `:lightpanda` there.

In plain Capybara, only `javascript_driver` moves, so tests that run on `rack_test` stay where they
are. If your suite sets `Capybara.default_driver` itself, or calls `Capybara.use_default_driver` in setup or teardown blocks, gate `Capybara.default_driver` the same way. Otherwise those tests keep running on your old driver.

```bash
BROWSER=lightpanda bundle exec rspec spec/system/
```

For screenshot comparisons, pixel geometry, additional windows and CSS `:hover`, see [known limitations](#limits).

### Login helper via cookies

Set a session cookie before navigating, so you don't have to drive the login form on every spec:

```ruby
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  def login_as(user)
    session = user.sessions.first_or_create!
    cookie_jar = ActionDispatch::TestRequest
      .create({ "REQUEST_METHOD" => "GET" })
      .cookie_jar
    cookie_jar.signed[:session_id] = { value: session.id }

    page.driver.set_cookie(
      "session_id",
      cookie_jar[:session_id],
      domain: "127.0.0.1",
      httpOnly: true,
      secure: false,
    )
  end
end
```

A helper written for Selenium keeps working unchanged:
`page.driver.browser.manage.add_cookie(name: "session_id", value: ..., http_only: true)`
sets a host-only cookie for the page you are on, so visit a page of the app first.

### Experimental browser features

Gem-managed browsers enable CSS animation events, the Service Worker API,
the WebGL stub and expanded stylesheet reads through `getComputedStyle`.
The WebGL stub exposes a context for apps that require one and draws nothing.
You can pass additional flags through `LIGHTPANDA_EXTRA_ARGS`.

### External or shared browser { #external-browser }

By default the driver spawns a Lightpanda per Capybara session and shuts it down
at exit. `ws_url:` points it at one you manage instead — a sidecar container, a
`docker-compose` service, or a single browser kept warm across runs:

```ruby
Capybara.register_driver :lightpanda do |app|
  Capybara::Lightpanda::Driver.new(app, ws_url: ENV.fetch("LIGHTPANDA_WS_URL"))
end
```

```bash
lightpanda serve --host 127.0.0.1 --port 9222 \
  --load-resources stylesheet --cdp-max-message-size 104857600 --cdp-allow-timezone-override \
  --experimental-features animation --experimental-features serviceworker \
  --experimental-features webgl --experimental-features computedstyle &
LIGHTPANDA_WS_URL=ws://127.0.0.1:9222/ bundle exec rspec
```

Three things change once the browser is yours:

- **The flags are yours too.** Match what the spawn path passes, or the browser
  behaves differently for reasons nothing reports.
  `--load-resources stylesheet` fetches `<link rel="stylesheet">` so linked CSS
  counts toward visibility; without it `visible?` quietly starts answering
  something else. `--cdp-max-message-size` lifts the 1 MiB default that a large
  `execute_script` payload — jQuery plus plugins, instrumentation bundles —
  exceeds, and an oversized message kills the whole CDP connection with no
  protocol error to read. Keep it at 100 MiB: the driver accepts results up to
  the same size, and a message over either limit raises `DeadBrowserError`
  naming that limit. For image fetches, use one flag, `--load-resources stylesheet,image`.
  The example enables runtime time zone changes. Use a dedicated process for
  tests that change the zone, since the setting affects the whole browser.
- **So is shutdown.** The driver closes its CDP connection at exit but never
  signals a process it did not start.
- **The version floor still applies.** The driver asks the endpoint for its
  version over CDP and refuses one below the floor, exactly as it refuses an old
  binary it spawned — so a stale sidecar image fails at connect, naming the
  version, instead of halfway through the suite as a missing-feature error.

`host` and `port` are ignored when `ws_url` is set; the URL carries both. The
browser accepts `127.0.0.1` and the exact lowercase form `localhost:<port>` in
the WebSocket handshake, and rejects other hostnames.

One browser per parallel worker stays the arrangement the suite tests. Sharing a
single server across workers should hold — every session gets its own
`BrowserContext`, which is the boundary cookies, storage and targets live in —
but nothing here covers it, so prove it on your own workload before relying on
it.

### GitHub Actions

Fetch the browser in its own step, so HTTP stubs such as WebMock or VCR never
see the download, and cache it between runs:

```yaml
# .github/workflows/system_tests.yml
jobs:
  headless:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: ruby/setup-ruby@v1
        with: { ruby-version: "3.3", bundler-cache: true }
      - uses: actions/cache@v6
        with:
          path: ~/.cache/lightpanda
          key: lightpanda-${{ hashFiles('Gemfile.lock') }}
      - run: bundle exec capybara-lightpanda install
      - run: bundle exec rails test test/system/
        env: { BROWSER: lightpanda }
```

## What works { #what-works }

| Capybara surface | Status |
|---|---|
| Navigation — `visit`, `click_link`, `go_back`, `go_forward`, `refresh` | ✓ |
| JavaScript — `evaluate_script`, `execute_script`, `evaluate_async_script` | ✓ (V8) |
| Forms — `fill_in`, `click_button`, `select`, `choose`, `check`, `uncheck` | ✓ |
| File uploads — `attach_file` | ✓ — `DOM.setFileInputFiles` + multipart submit (build ≥6672) |
| Finders — `find`, `all`, `within`, CSS + XPath | ✓ — visible-element queries exclude fully transparent controls |
| Matchers — `assert_selector`, `assert_text`, `has_field?`, `has_select?` | ✓ |
| Cookies — `set_cookie`, `clear_cookies`, `remove_cookie` | ✓ |
| HTTP response — `status_code`, `response_headers` | ✓ — from `Network.responseReceived` |
| Cross-origin `fetch`/XHR — CORS | ✓ **enforced, like Chrome.** A request the server doesn't allow fails in the page (`TypeError`) and shows in `network.traffic` with `error: "CorsBlocked"`. Watch for `localhost` vs `127.0.0.1` or a second port — both are different origins |
| Frames — `within_frame`, scoped finding | ✓ **including iframes from another origin** (payment fields, video embeds, `localhost` inside a `127.0.0.1` page): `find`, `fill_in`, `click`, `send_keys` and scripts run in the frame's own document. A script inside a cross-origin frame takes as arguments only nodes found in that frame, as in Chrome |
| Keyboard — `send_keys` with modifiers | ✓ |
| Downloads — `Content-Disposition: attachment` responses | ✓ — streamed to `save_path` (build ≥7545) |
| Drag-and-drop — `Element#drop` (files or typed data onto a dropzone) | ✓ — geometry-free `DataTransfer` + `DragEvent` (build ≥6699). Files are handed to the browser through `DOM.setFileInputFiles` (read off disk on the Lightpanda host, like `attach_file`), so there is no payload-size ceiling in the driver |
| Drag-and-drop — `Element#drag_to` (HTML5) | ✓ — the same DragEvent simulation Capybara's Selenium driver uses (`dragstart` → `dragenter` → `dragover` → `drop`/`dragend`, one shared `DataTransfer`, `drop_modifiers` supported). A source that isn't HTML5-draggable (Dragula, jQuery UI, jsTree) is dragged with trusted mouse input from its center to the target's; Lightpanda honors `drop_modifiers` on this path (pass `html5: true` to force the simulation). Coordinate `drag_by` is not supported |
| Hover — `hover` | ~ — fires `mouseover` + `mouseenter`, so JS-driven menus open. CSS `:hover` reveals depend on browser support (see [limitations](#limits)) |
| Windows — `current_window`, `resize_to`, `maximize` | ✓ **one window only.** `open_new_window` / `close_window` / a second tab raise `NotSupportedByDriverError` (see [limitations](#limits)) |

## Beyond the Capybara DSL { #driver-api }

Everything below hangs off `page.driver` and keeps the method names CDP-based
Capybara drivers already use where one exists.

### Downloads

Capture is on automatically whenever a destination exists — the `save_path`
driver option, else `Capybara.save_path`. The trigger is the
`Content-Disposition: attachment` header, **not** the MIME type, so a
`send_file` / `send_data` action downloads while a bare `text/csv` response
renders as an ordinary (empty) navigation.

```ruby
click_link "Export CSV"
page.driver.wait_for_download(timeout: 10)   # blocks, returns the file list
page.driver.downloads                        # => ["/…/tmp/downloads/export.csv"]
```

Each entry is a `Capybara::Lightpanda::Download`, as Ferrum 0.22 returns them:
`download.path`, `suggested_filename`, `url`, `state` (`:completed`),
`total_bytes` and `to_h`. It is also the file's absolute path as a String, so
`File.read(download)` and comparisons with a path still work.
`page.driver.browser.downloads.await_download { click_link "Export CSV" }`
returns the one download the block started.

Coming from Cuprite (0.20.0 or newer), `page.driver.browser.downloads.set_behavior(save_path: dir)`
works as it does there: it sends later downloads to `dir` until the next
`reset!`. `behavior: :allow_and_name` names each file by its download id, so two
files with the same name don't overwrite each other. `behavior: :deny` turns
downloads off and, as in Ferrum 0.22, needs no `save_path`. `page.driver.resize(width, height)`
is accepted too, and is the same call as `current_window.resize_to`.

### Network inspection

```ruby
page.driver.wait_for_network_idle(timeout: 5)  # true, or false on timeout
page.driver.network.traffic                    # [{request_id:, url:, method:, response: …, error: …}, …]
page.driver.network.pending_connections        # in-flight count
page.driver.network.clear_traffic              # forget traffic and the last navigation response
page.driver.network.clear_cache                # clear the browser cache

# 0.20.0+: a request is in flight until its body arrives, so a page holding
# an EventSource open never goes idle. Allow for the stream:
page.driver.wait_for_network_idle(timeout: 5, connections: 1)

page.driver.headers = { "X-Tenant" => "acme" } # cleared by reset! — set per session
page.driver.add_headers("Accept-Language" => "fr")
```

Header overrides ride `Network.setExtraHTTPHeaders`. A `User-Agent` set this way
changes the request header only. To change `navigator.userAgent` as well, use
`user_agent=` (0.20.0 or newer):

```ruby
page.driver.user_agent = "Lightpanda/1.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) Mobile"
```

Lightpanda refuses any user agent containing `Mozilla`, by design, and does so
without an error: `user_agent=` raises on such a value and `headers=` warns.
Keep the device tokens and drop the `Mozilla/5.0` prefix. Server-side detection
(the `browser` and `device_detector` gems) reads the string above as an iPhone,
and `Lightpanda/1.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/135.0.0.0 Safari/537.36`
as desktop Chrome on macOS.

`reset!` disposes the whole `BrowserContext`, which takes the header overrides
with it — the fresh context never received them, so the driver drops its copy
rather than report headers the browser stopped sending. Set them in a `before`
hook, not once for the suite.

### Console logs

No custom logger class needed. Messages are ring-buffered (cap 1,000, cleared on
reset, driver-internal Turbo sentinels excluded):

```ruby
errors = page.driver.browser.console_logs.select { |m| m[:type] == "error" }
assert_empty errors
```

`:type` is the CDP wire name of the console method — `"log"`, `"info"`,
`"warning"` (not `"warn"`), `"error"`, `"debug"` — so filtering by severity works
directly on every build this gem supports.

The buffer holds explicit `console.*` calls only. An **uncaught** exception is a
different thing and lands in its own buffer.

### Page errors

An exception that escapes page JS never reaches `console_logs`, and on most CDP
stacks it wouldn't: Chrome reports it as `Runtime.exceptionThrown`, and
Playwright and Puppeteer surface it as `pageerror`, separate from `console`. So
the driver keeps them apart too:

```ruby
page.driver.browser.page_errors
# => [{kind: "error", message: "TypeError: Cannot read properties of undefined (reading 'id')",
#      url: "http://app.test/assets/taxonomy.js", line: 94, column: 22,
#      stack: "TypeError: …", timestamp: 474249, received_at: 1795038075680}]
```

`timestamp` is the browser's own clock, which on Lightpanda counts seconds since
the host booted. `received_at` is the wall-clock time the driver took the event,
in epoch milliseconds; `console_logs` entries carry both too.

`kind` is `"error"` or `"unhandledrejection"`; a rejection's `message` is the
reason's message and it carries no `line`/`column`. Same lifecycle as
`console_logs`: capped at 1,000, cleared on reset, and `clear_page_errors`
empties it mid-test. Exceptions from iframes land here too.

Check it when a step fails for no visible reason. A handler dying on a
`TypeError` leaves `console_logs` empty while the page quietly stops doing what
it was going to do, and the failure surfaces somewhere else entirely as
`ElementNotFound` on whatever the handler was supposed to produce.

The buffer is fed by `Runtime.exceptionThrown`, as on Chrome, so know what it
can't see: an exception a framework catches itself (Stimulus routes action
errors through its own `handleError`) or a page `error` listener cancels with
`preventDefault()` never arrives. Your own `execute_script` and
`evaluate_script` failures raise `JavaScriptError` instead of landing here.

Selenium-shaped helpers that
shared Rails suites copy around work too: `browser.logs.get(:browser)` returns
`LogEntry` structs with Selenium severity strings,
`browser.execute_async_script` is accepted, and `browser.manage` reads and
writes the current document's cookies with `all_cookies`, `cookie_named`,
`add_cookie`, `delete_cookie` and `delete_all_cookies`.

### Accessibility checks with axe-core-capybara

Add `axe-core-capybara` to your test bundle. In the test setup for Lightpanda,
load the integration before running your usual axe matchers:

```ruby
require "capybara/lightpanda/axe"
require "axe/dsl"
```

By default, axe-core-capybara 4.14 uses WebDriver timeouts and a second
window to combine frame results. Lightpanda supports one window. The
integration sets `Axe::Configuration.instance.legacy_mode = true` so axe
runs in the current document instead. Same-origin iframes are still
checked; cross-origin iframes are skipped without a warning. This setting
applies to the whole Ruby process. Run other drivers in a separate process
if they need the default behavior, particularly for cross-origin frames.

### Raw CDP escape hatch

For Lightpanda's `LP.*` extensions and anything else not worth a DSL method:

```ruby
markdown = page.driver.with_lightpanda_browser do |browser|
  browser.page_command("LP.getMarkdown")
end

# Same idea one level down, on an element:
id = find("#widget").with_lightpanda_node { |node| node.remote_object_id }
```

## Turbo Rails { #turbo }

The driver handles Turbo-enabled Rails apps transparently.

| Feature | Status | Mechanism |
|---|---|---|
| **Turbo Frames** | Native | Lazy-load (`src=`) and scoped link navigation use Turbo's existing `fetch` + `innerHTML` swap |
| **Turbo Drive** | Native | Lightpanda's `body.replaceWith` works since v0.2.9; `#id` lookups survive the snapshot+swap pattern natively |
| **Form submission** | Native | Clicks dispatch a real `MouseEvent` (Turbo's interceptors guard on `instanceof MouseEvent`), and Lightpanda runs the submission default action itself. The `fetch()` + `document.write()` swap the driver used to need was retired once upstream landed native form submission |
| **Turbo Streams** | Works | Page-initiated WebSockets send `Origin`, so ActionCable's forgery check passes and `turbo-cable-stream-source` reaches `[connected]`; `<template>` + `DOMParser` + `importNode` back the stream-application path. Exercised by the Campfire system suite in [real-app CI](#validation) |

## Known limitations { #limits }

Use this table to choose which tests to run in Lightpanda and which need Chromium.

| Surface | Status |
|---|---|
| Screenshots | `save_screenshot` (also `render`) can capture a PNG with approximate layout for failure diagnostics. Use Chromium for pixel comparisons |
| `scroll_to` | Passing an element calls its native `scrollIntoView`. Alignment depends on the browser version and its approximate layout. Coordinate and named-position scrolling and offsets are unsupported |
| `resize` | `page.current_window.resize_to(w, h)` updates `matchMedia` immediately. **Resize before visiting** for consistent CSS across versions. Lightpanda builds from 13283 also apply changed `@media` rules to the current page. |
| CSS `:hover` | `hover` moves the native CDP mouse. JavaScript listeners receive trusted hover events. CSS `:hover` matches the hovered element and its ancestors, so stylesheet-only hover menus open. |
| Tabs and windows | One window per session. `open_new_window` / `close_window` raise `NotSupportedByDriverError` and `switch_to_window` raises `NoSuchPageError` — upstream serves a single target per CDP connection ([browser#1962](https://github.com/lightpanda-io/browser/issues/1962)). Drive a second page in its own Capybara session |
| Shadow DOM | `shadow_root` and `tag_name` on a root work, and finding inside an open shadow root works. `Node#path` doesn't cross shadow boundaries, so Capybara's `:shadow_dom` shared specs stay opted out — treat shadow DOM as usable but not certified |
| Element geometry | `getBoundingClientRect` is synthesized, not measured — zero for non-rendered elements. So spatial finders (`near:`, `above:`) and pixel assertions can't work. `obscured?` works outside the viewport from Lightpanda 1.0.11 |
| `window.getComputedStyle()` | Partial — CSSOM-backed values resolve (inline styles, `<style>` + external stylesheet rules, `checkVisibility`); full cascade-resolved lookups don't |
| Text casing and whitespace | `text` applies `text-transform: uppercase` / `lowercase`, as Chrome does. Lightpanda 1.0.7 also applies `capitalize` and resolves custom properties for supported CSS properties. Rules inside `@supports` apply from 1.0.6. For `::first-letter`, match the underlying text with a case-insensitive regexp (`text: /total due/i`). Table cells are joined by a space, as on Selenium; Cuprite returns a tab there, so compare with `normalize_ws: true` when a suite must pass on both |
| CSS: external `<link>`, `@media`, `matchMedia` | Fetched, parsed, and evaluated against the configured `window_size` — responsive variants resolve at the width you set. Use Chromium for pixel-accurate layout |
| User agent | `Lightpanda/1.0` by default. `page.driver.user_agent=` overrides it until `reset!`, but a value containing `Mozilla` is refused by design — keep the device tokens, drop the prefix (see [driver API](#driver-api)). App-side bot detection that wants a `Mozilla` prefix still flags the driver; allowlist `Lightpanda` in your test environment |
| Time zone | With `--cdp-allow-timezone-override` (enabled on gem-managed browsers), the Cuprite-compatible `page.command("Emulation.setTimezoneOverride", timezoneId: zone)` switches it, and `reset!` restores the process zone. Use the `timezone` driver option to set one zone per browser process. |
| `document.execCommand` | Text commands work (`insertText`, `delete`, `forwardDelete`, `selectAll`, `insertLineBreak`, `insertParagraph`). On 1.0.7, `bold`, `italic`, `underline` and `strikeThrough` format an editable selection. Commands such as `formatBlock` and `insertHTML` still return `false` |
| `<audio>` / `<video>` playback | No audio or video is decoded or played. From Lightpanda 1.0.6, a media element whose source is a **WAV in a `data:` URL** gets a media clock: `loadedmetadata` with its real `duration`, then, once playing, `currentTime` advancing with `timeupdate` every 250 ms, seeking through `currentTime`, and `ended` (or a wrap with `loop`), enough to test a custom player's progress bar, seek and pause. Any other source, including a file served over HTTP (mp3, mp4, a WAV asset) or a WAV with no samples, has no metadata: `play()` resolves and fires `play`/`playing`, but `duration` stays `NaN`, `currentTime` stays `0`, and `loadedmetadata`/`timeupdate`/`ended` never fire. In a test, point the player at a short silent WAV as a `data:` URL |
| Complex Stimulus controllers | Some may not execute fully |

External `<link rel="stylesheet">` files are fetched and parsed by default — the driver always passes `--load-resources stylesheet` — so linked CSS contributes to the cascade and `checkVisibility` / `getComputedStyle` reflect it. `@media`-gated duplicates (mobile/desktop CTA variants) now collapse to a single visible variant instead of raising `Capybara::Ambiguous`. Breakpoints resolve at whatever `window_size` you configure, so a suite that runs mobile-width specs can register a second driver at `[375, 812]`. Current releases also use the viewport to size layout boxes. Use Chromium when the assertion requires pixel accuracy.

## Validated against real apps { #validation }

Capability tables are self-reported, so here is the other kind of evidence: CI
patches eleven open-source Ruby codebases to run *their own* specs on this driver,
against a pinned upstream SHA, weekly and on demand.
[The patches](https://github.com/navidemad/capybara-lightpanda/tree/main/.github/real-apps/patches)
double as worked migration examples, Gemfile and driver-registration diff
included.

| App | Was on | Specs exercised | Examples | Baseline failures |
|---|---|---|---|---|
| [forem](https://github.com/forem/forem) | Chrome (CDP) | `homepage`, `comments`, `articles`, `authentication` system specs | 228 | **0** |
| [solidus](https://github.com/solidusio/solidus) | Selenium | all of `spec/features/admin` | 338 | **0** |
| [spree](https://github.com/spree/spree) | Selenium | admin: getting-started, settings, API keys, option types, customers | 40 | **0** |
| [decidim](https://github.com/decidim/decidim) | Selenium | `accesslist`, `account` system specs | 32 | **0** |
| [campfire](https://github.com/basecamp/once-campfire) | Selenium | the whole system suite (Minitest, ActionCable + Turbo Streams) | 27 | 1 |
| [mastodon](https://github.com/mastodon/mastodon) | Playwright | `home`, `log_in`, `log_out` system specs | 11 | **0** |
| [alonetone](https://github.com/sudara/alonetone) | Playwright | `pages`, `account_requests`, `users` features | 5 | **0** |
| [good_job](https://github.com/bensheldon/good_job) | Cuprite | `performance`, `cleaner`, `theme` system specs | 25 | 4 |
| [TryRuby](https://github.com/ruby/TryRuby) | Cuprite | the URL-hash playground examples (Middleman, not Rails) | 4 | **0** |
| [alchemy_cms](https://github.com/AlchemyCMS/alchemy_cms) | Selenium (Firefox) | picture-library keyboard navigation | 2 | **0** |
| [Advent](https://github.com/evilmartians/redprints-advent) | Cuprite | tagged system specs, including theme persistence | 14 | **0** |

[Advent’s December 5 run passed all 14](https://github.com/navidemad/capybara-lightpanda/actions/runs/47463298367).

The baseline column counts entries in the [checked-in baselines](https://github.com/navidemad/capybara-lightpanda/tree/main/.github/real-apps/baselines).
For measured results, open the aggregate job in a [real-apps run](https://github.com/navidemad/capybara-lightpanda/actions/workflows/real-apps.yml) and check which targets ran.
A new failing example fails its job. [The cause catalog](https://github.com/navidemad/capybara-lightpanda/blob/main/.github/real-apps/causes.yml) explains known failures, including layout and pointer capture in good_job.

## Troubleshooting { #troubleshooting }

| Symptom | What it means |
|---|---|
| `UnsupportedPlatformError: Unsupported platform: …` | No upstream binary for that arch/OS pair — see [requirements](#install). Windows needs WSL2 |
| `BinaryError: Lightpanda <version> is too old` | The cached or pinned binary is under the gem's floor. The message names the version it found and the exact command to move off it |
| `PortInUseError: … port N is already in use` | An earlier Lightpanda still holds the port. The driver reclaims it via `lsof` when available; leaving `port = 0` (the default) sidesteps this entirely, including under parallel workers |
| Binary download fails, or a `WebMock`/`VCR` error during it | The first-run download is being caught by your HTTP stubs. Pre-provision from an unstubbed process, in `bin/setup` and before the tests in CI: `bundle exec capybara-lightpanda install`. On the nightly, also set `LIGHTPANDA_CACHE_TIME=0` so the warm copy is never refreshed mid-suite |
| `DeadBrowserError` | The browser process died mid-command, usually an upstream crash on the page under test. The driver respawns and retries once; a reproducible one is worth an issue with the URL |
| `NoExecutionContextError` | The JS context was swapped mid-command — a child iframe navigating invalidates the main frame's context upstream. The driver retries on context re-creation and Capybara reloads the element, so persistent cases mean the page churns iframes faster than the retry window |
| `ElementNotFound` on a menu item after `hover` | CSS `:hover` reveals nothing here. JS-driven menus do open (`mouseover` + `mouseenter` are dispatched); a `:hover`-only menu can't open. See [limitations](#limits) |
| `ElementNotFound` on a menu item after `click` | Often the menu closed itself: a `click@window->close` listener registered up front sees the opening click bubble and closes in the same dispatch. The [dropdown example](#examples) reproduces this and the variant that works |
| Something is slow, or hangs on one page | `LIGHTPANDA_DEBUG=1` streams raw CDP traffic to `$stdout`, and `page.driver.browser.console_logs` shows console messages. `page.driver.browser.page_errors` shows uncaught JS errors. `page.driver.network.traffic` shows what never came back |

Not listed here? [Open an issue](https://github.com/navidemad/capybara-lightpanda/issues)
with the URL or a minimal spec — beta-tagged issues are triaged within 48 h, and
[BETA_TESTING.md](https://github.com/navidemad/capybara-lightpanda/blob/main/BETA_TESTING.md)
covers what to include.

## How it works { #internals }

| Component | Responsibility |
|---|---|
| `Capybara::Lightpanda::Browser` | High-level page API; falls back to `document.readyState` polling when `Page.loadEventFired` is unreliable |
| `Capybara::Lightpanda::Client` | CDP command dispatch over WebSocket with timeouts and event subscription |
| `Capybara::Lightpanda::Driver` | The Capybara driver — registers as `:lightpanda`, exposes `set_cookie` / `clear_cookies` / `remove_cookie` |
| `Capybara::Lightpanda::Node` | DOM operations via `Runtime.callFunctionOn` with object-id binding |
| `Capybara::Lightpanda::Cookies` | `Enumerable` over `Network.getAllCookies` (every origin in the context), plus `setCookie` / `deleteCookies` / bulk `clearBrowserCookies`, and a YAML `store` / `load` round-trip |
| `Capybara::Lightpanda::Network` | Counts in-flight requests from `Network.requestWillBeSent` until `loadingFinished` or `loadingFailed` — backs `status_code`, `response_headers`, `wait_for_network_idle`, and the header overrides |
| `lib/capybara/lightpanda/javascripts/*.js` | The injected `_lightpanda` bundle, split by concern — `turbo.js` (Turbo activity tracking), `navigation.js` (main-frame navigation requests) and `predicates.js` (`isVisible`, `isObscured`, `isDisabled`, `isContentEditable`, `visibleText`), wired by `attach.js` and assembled into one IIFE by `AutoScripts`, then registered once per session via `Page.addScriptToEvaluateOnNewDocument` |

The driver speaks standard CDP and its client follows [Ferrum](https://github.com/rubycdp/ferrum)'s design, so most patterns from that project translate directly. Where Lightpanda diverges from Chromium, the driver papers over it.

## Examples { #examples }

Runnable Rails demos in the repo, covering both **RSpec** and **Minitest**, with and without **Turbo**:

- [`rails_minitest_example.rb`](https://github.com/navidemad/capybara-lightpanda/blob/main/examples/rails_minitest_example.rb) — system test with Minitest
- [`rails_rspec_example.rb`](https://github.com/navidemad/capybara-lightpanda/blob/main/examples/rails_rspec_example.rb) — system spec with RSpec
- [`rails_turbo_minitest_example.rb`](https://github.com/navidemad/capybara-lightpanda/blob/main/examples/rails_turbo_minitest_example.rb) — Turbo Drive + Frames with Minitest
- [`rails_turbo_rspec_example.rb`](https://github.com/navidemad/capybara-lightpanda/blob/main/examples/rails_turbo_rspec_example.rb) — Turbo Drive + Frames with RSpec
- [`rails_dropdown_minitest_example.rb`](https://github.com/navidemad/capybara-lightpanda/blob/main/examples/rails_dropdown_minitest_example.rb) — a click-to-open dropdown, in the variant that works and the variant that closes itself on the opening click. Run it when a menu item comes back `ElementNotFound`

## Reference { #reference }

- [README on GitHub](https://github.com/navidemad/capybara-lightpanda/blob/main/README.md)
- [CHANGELOG](https://github.com/navidemad/capybara-lightpanda/blob/main/CHANGELOG.md)
- [Issues](https://github.com/navidemad/capybara-lightpanda/issues)
- [Lightpanda upstream](https://github.com/lightpanda-io/browser) — the browser that powers this driver
