# Beta testing capybara-lightpanda

<!-- version-bearing — keep in sync with lib/capybara/lightpanda/version.rb -->
`capybara-lightpanda` is `0.24.0` — public beta. Real Rails suites are how we find the edges. This guide is the shortest path from "I'm curious" to "I have data and an opinion."

## TL;DR — try it in 5 minutes

```ruby
# Gemfile (test group)
gem "capybara-lightpanda"
```

```ruby
# spec/support/capybara.rb · or test/support/capybara.rb
if ENV["BROWSER"] == "lightpanda"
  require "capybara-lightpanda"
  Capybara.javascript_driver = :lightpanda
end
```

**Rails system tests don't read `Capybara.javascript_driver`** — `ActionDispatch::SystemTestCase` (and RSpec system specs) pick their driver through `driven_by`. Gate it the same way:

```ruby
# minitest — test/application_system_test_case.rb
driven_by ENV["BROWSER"] == "lightpanda" ? :lightpanda : :selenium_chrome_headless

# RSpec — spec/support/system.rb
config.before(:each, type: :system) do
  driven_by ENV["BROWSER"] == "lightpanda" ? :lightpanda : :selenium_chrome_headless
end
```

If your test helpers call `Capybara.use_default_driver` (a common pattern in
setup/teardown blocks), gate `Capybara.default_driver` the same way too —
otherwise those blocks silently switch you back to your old driver mid-suite.

**The browser version is tied to the gem version.** Each gem release downloads the Lightpanda release it was validated against into a version-scoped file (`~/.cache/lightpanda/lightpanda-1.0.10`), never refreshes it on age, and fetches the next one when you upgrade the gem. Cache that directory in CI. To run another release, or the rolling nightly (which moves daily and isn't archived), set it yourself:

```ruby
Capybara::Lightpanda::Binary.required_version = "nightly"  # or a tag from lightpanda-io/browser/releases
```

`LIGHTPANDA_VERSION=nightly` does the same from the environment. If you hit a bug, the version is the single most useful thing to put in the report — `page.driver.browser.version` prints exactly what ran.

**Binary install is optional.** By default the gem auto-downloads the Lightpanda binary into `~/.cache/lightpanda/` on first use. If you'd rather manage it yourself (or your test setup blocks outbound HTTP via VCR/WebMock), install it ahead of time and the gem will pick it up from `PATH`:

```bash
# macOS
brew install lightpanda-io/browser/lightpanda

# Linux x86_64
curl -L -o /usr/local/bin/lightpanda \
  https://github.com/lightpanda-io/browser/releases/download/nightly/lightpanda-x86_64-linux
chmod +x /usr/local/bin/lightpanda
```

WebMock/VCR intercepts the auto-download because it runs as plain `Net::HTTP` inside the test process. If you'd rather not install a binary, either allow the download hosts (`github.com` serves the release URL; the asset redirects through the other two):

```ruby
WebMock.disable_net_connect!(
  allow_localhost: true,
  allow: ["github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"])
```

or provision the binary from an unstubbed process — in `bin/setup` and as a CI step before the tests — and the cached copy is used from then on:

```bash
bundle exec capybara-lightpanda install
```

Heads-up for VCR users: VCR's request-blocking error is a `StandardError`, so a blocked download falls back to whatever binary is already cached (with a loud warning on stderr). If you later see a "Lightpanda … is too old" error, that warning is the reason — run the provision one-liner above.

Run one suite:

```bash
BROWSER=lightpanda bundle exec rails test test/system/
# or
BROWSER=lightpanda bundle exec rspec spec/system/
```

Or let the gem run it and write the report for you:

```bash
bundle exec capybara-lightpanda report
# or name the command:
bundle exec capybara-lightpanda report -- bundle exec rspec spec/system/checkout_spec.rb
```

It sets `BROWSER=lightpanda`, runs your tests, then prints how many of the examples that opened a page passed, the failures grouped by error class, and a link to a pre-filled GitHub issue. You read the issue before you post it. The link holds the counts, the error classes and the versions; test names, paths and page content stay on your machine.

**Rollback is the env var.** Drop `BROWSER=lightpanda` and your suite returns to whatever driver you had before. `Gemfile.lock` is the only persistent change.

## Parallel test suites

Nothing to configure. The default port is `0`: the OS assigns every worker its own free ephemeral port, and the gem reads the actual address back from Lightpanda's startup output. `parallel_rspec` / `parallel_tests` work out of the box, and a Lightpanda you started manually on `9222` doesn't conflict either.

Need a fixed, known port (external tooling, firewall rules)? Pin it:

```ruby
# spec/support/capybara.rb — right after require "capybara-lightpanda"
Capybara::Lightpanda.configure do |c|
  c.port = 9222
end
```

The gem's default `:lightpanda` registration reads this configuration, so `Capybara.javascript_driver = :lightpanda` and `driven_by(:lightpanda)` both pick it up — no driver re-registration needed.

**Don't pass options through `driven_by`.** `driven_by :lightpanda, options: { port: … }` is silently ignored — Rails only forwards `options:` for its built-in drivers and drops them for everything else. Use `Capybara::Lightpanda.configure` and keep `driven_by :lightpanda` bare.

## What we expect to fail (don't file these)

These are browser-level limitations of Lightpanda itself, not bugs in the gem. Where the driver can't do something it raises `Capybara::NotSupportedByDriverError` so you can `skip` cleanly.

- **Failure screenshots** — the browser can produce a PNG with approximate layout. Rerun the example in Chromium to diagnose painting, overlap or stacking.
- **Visual regression / pixel tests** — use Chromium for pixel comparisons.
- **Scroll, pixel geometry, full `getComputedStyle`** — geometry and the cascade are partial. Release 1.0.7 resolves CSS custom properties such as `display: var(--x)`. Capybara’s `scroll_to(element)` uses native scrolling. Pixel alignment is approximate, and a click can reach a control under an overlay. Keep those assertions on Chromium.
- **Service Workers, SharedWorker** — not implemented; Web Worker support is partial ([lightpanda#2017](https://github.com/lightpanda-io/browser/issues/2017)).
- **WebAuthn / passkeys** — not implemented.
- **`drag_by`** — `drag_to` follows the pointer for libraries that aren't HTML5 (Dragula, jQuery UI, jsTree), and Lightpanda 1.0.7 honors held modifier keys during the drag. From 1.0.9, charts can capture the pointer to keep receiving events during a drag. HTML5 `Element#drop` (dropping files or data onto a dropzone) works since `0.6.0`.
- **JS dialogs fired outside Capybara's modal wrappers** — the gem pre-arms the dialog response before the triggering action, so `accept_confirm` / `dismiss_confirm` / `accept_prompt` & co. work, including the JS-side `confirm`/`prompt` return values. A dialog that opens *outside* one of those wrappers is auto-dismissed by Lightpanda.
- **UA-based bot detection in your app** — Lightpanda identifies as `Lightpanda/1.0` and refuses any user agent containing `Mozilla`, by design, so the gem can't disguise it as Chrome. App code that gates signup, listens, or tracking on a browser-looking user agent will route the driver down the bot path — alonetone's `PreventAbuse` concern was the first real sighting. Allowlist `Lightpanda` (or skip the UA check) in your app's test environment. Device detection is different: `page.driver.user_agent = "Lightpanda/1.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) Mobile"` is accepted, and the `browser` and `device_detector` gems read it as an iPhone.
- **Rich-text editing** — 1.0.7 can apply `execCommand("bold")` to an editable selection. Test the specific commands your editor uses. For a test of appending content, place the selection with the Selection API; exercise native caret keys on Chromium.
- **`<audio>` / `<video>` from a real file** — nothing is decoded or played. Only a WAV in a `data:` URL gets a media clock (`duration`, `timeupdate`, `ended`, on Lightpanda 1.0.6); any other source keeps `duration` at `NaN` and `currentTime` at `0`.

A clean way to skip those in a mixed suite:

```ruby
def skip_on_lightpanda(reason)
  skip(reason) if ENV["BROWSER"] == "lightpanda"
end

it "matches the dashboard screenshot", :visual do
  skip_on_lightpanda "lightpanda: no compositor — screenshots are stubbed"
  # ...
end
```

## What we'd love to hear

When you file feedback, three signals matter most:

1. **Auth flows** — sign-in, sign-up, password reset, 2FA, magic links. End-to-end.
2. **Turbo Stream / Turbo Frame divergences** — anything that behaves differently than on your current driver, especially around morphing (`turbo-rails` ≥ 8.0).
3. **CI memory headroom** — how much did you free up, and could you raise parallelism on the same runner?

## How to file

- **The quick way** → `bundle exec capybara-lightpanda report` (above) fills in the right form for you.
- **Something broke** → [Beta feedback issue template](https://github.com/navidemad/capybara-lightpanda/issues/new?template=beta-feedback.yml). Repro snippet + a parity check on your previous driver is the gold standard.
- **It worked** → [Beta success template](https://github.com/navidemad/capybara-lightpanda/issues/new?template=it-worked.yml). Numbers if you measured. Optional public credit.
- **Want to talk first** → [Discussions](https://github.com/navidemad/capybara-lightpanda/discussions). Drop your suite size + Rails/Turbo versions in the intake thread.
- **Bug is upstream** (CDP method missing, JS API not implemented) → [lightpanda-io/browser](https://github.com/lightpanda-io/browser/issues). Cross-link from your issue here so we can track.

## Maintainer pact

- **Triage within 48 hours** for `beta-feedback`-tagged issues.
- If a workaround exists, you'll get it the same day.
- If it's a Lightpanda-side bug, I'll file or cross-link upstream and tell you which PR / issue to watch.
- Breaking changes between `0.x` and `1.0` will land in `CHANGELOG.md` with migration notes — no silent renames.

## What's coming

The upstream gaps that still affect this gem are tracked in [`.agents/rules/lightpanda-io.md`](./.agents/rules/lightpanda-io.md), and every real-app failure CI knows about is explained in [`causes.yml`](./.github/real-apps/causes.yml). The ones you're most likely to meet:

- **[#4298](https://github.com/lightpanda-io/browser/issues/4298)** — `innerText` line breaks follow the tag, not the computed `display`, so multi-line text assertions can differ from Chrome.
- **[#4251](https://github.com/lightpanda-io/browser/issues/4251)** — Ctrl+Backspace / Ctrl+arrows don't do word-wise editing.

## What's _not_ on the roadmap

- A pixel-rendering layer. Lightpanda is headless by design.

Thanks for testing. Real numbers from real suites are what gets us to `1.0`.
