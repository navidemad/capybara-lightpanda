# Changelog

## [Unreleased]

### Changed

- The default download is now Lightpanda 1.0.12. Clicking a button with `commandfor` opens its dialog or popover, which did nothing before.
- `accessible_name` leaves out label text hidden with `aria-hidden` or CSS: a field labelled “*Name” with a hidden asterisk is now “Name”.
- Sizes and positions read from the page change: borders count, form controls have Chrome’s default borders, and a modal dialog is centered in the viewport.
- `visit` stays on the current page when the server answers 204 No Content or 205 Reset Content, as Chrome does.

## [0.25.2] - 2026-12-28

### Changed

- Large results come back faster from `evaluate_script`: about 30% less time for 5 MB in a local benchmark.

### Fixed

- On recent Lightpanda nightlies, `visit` returns at once when the server answers 204 No Content or 205 Reset Content. It used to wait for the whole timeout, 15 seconds by default. The browser stays on the current page, as Chrome does. Lightpanda 1.0.11, the default download, is not affected.

## [0.25.1] - 2026-12-26

> **The gem now downloads Lightpanda 1.0.11** (was 1.0.10). The next run after `bundle update` fetches it. To stay on 1.0.10, set `LIGHTPANDA_VERSION=1.0.10`.

### Changed

- With Lightpanda 1.0.11, WebSocket connections such as Action Cable’s stay open past 15 seconds, and a page can open more than six to the same host.
- Going back after an iframe has navigated returns to the previous page. It used to load the iframe’s URL in place of the page.
- `send_keys(:escape)` closes an open popover, and `accessible_name` leaves out content hidden with `aria-hidden`.

### Fixed

- Clicking a link that opens in a named iframe loads the iframe and keeps the page. The page used to be replaced by the link’s destination. Links on a page with `<base target>` also open where it says, on Lightpanda 1.0.11 and later.
- Text no longer ends up split between two fields when a Turbo Stream renders while you type. This affected `send_keys`, and `fill_in` on fields with `minlength` or `maxlength`.
- `wait_for_stop_moving` and `moving?` no longer report an element at rest in the middle of an animation.

## [0.25.0] - 2026-12-21

### Added

- Check a link or button’s computed accessible name with `element.native.accessible_name`. Each call reflects the current page.
- Test keyboard navigation with `browser.action.send_keys(:tab).perform` and `browser.switch_to.active_element`.
- Click at an offset from an element’s center with `browser.action.move_to(element.native, -60, 10).click.perform`. The click lands on the element at that point.

### Fixed

- Selecting or unselecting an option focuses the select before `input` and `change` handlers run. If the selection stays the same, focus stays put and neither event fires.

## [0.24.1] - 2026-12-18

### Added

- **Accessibility checks with axe-core-capybara.** Add `axe-core-capybara` to your test bundle, then `require "capybara/lightpanda/axe"` before `require "axe/dsl"` in your Lightpanda test setup. The `be_axe_clean` matchers then scan the page in the current window. Same-origin iframes are checked; cross-origin iframes are skipped. Your bundle doesn't need `selenium-webdriver`.
- **Selenium cookie helpers keep working.** `page.driver.browser.manage.add_cookie` and `delete_cookie` behave as in Selenium, so a sign-in helper written for Selenium runs unchanged. Without `domain:`, the cookie is set for the host of the page you are on, so visit a page of your app first.

## [0.24.0] - 2026-12-18

### Changed

- If you manage Lightpanda yourself, upgrade to 1.0.8 or nightly build 13033 or later. All supported versions now open CSS hover menus and respect click offsets.
- The default download is Lightpanda 1.0.10. Light-mode stylesheets apply, resizing updates media queries without a reload, and opening a dialog moves focus inside it.

## [0.23.2] - 2026-12-15

### Changed

- The driver now downloads Lightpanda 1.0.9 by default. CSS-only hover menus open on hover, and charts that capture the pointer can track drags outside their bounds.

### Fixed

- Visiting another anchor on the same page no longer waits for a full page load on Lightpanda 1.0.8 and later.

## [0.23.1] - 2026-12-07

### Added

- `scroll_to(element)` scrolls the target into view. Exact alignment depends on the installed Lightpanda version.

### Changed

- `hover` moves the browser pointer and waits for temporarily hidden targets within Capybara’s wait window. CSS-only hover menus work on Lightpanda nightly builds from 12925.
- Gem-managed browsers enable experimental CSS animation events and the Service Worker API by default. Lightpanda 1.0.7 adds a WebGL stub, and nightly builds from 12854 expose more stylesheet values through `getComputedStyle`.

### Fixed

- When Lightpanda requires a newer glibc on Linux, the startup error explains how to use a compatible host or connect to a remote browser.

## [0.23.0] - 2026-12-05

### Added

- Register startup scripts with `init_scripts` or `add_init_script` to run them before application JavaScript on each new document.
- Drive coordinate-based mouse drags and clear the browser cache or recorded network traffic through the browser API.

### Changed

- The default browser download is Lightpanda 1.0.7. The gem now requires websocket-driver 0.9.1 or later and concurrent-ruby 1.3.7 or later.
- Download objects can be used as file paths, and download settings accept Ferrum’s options.

### Fixed

- Visible-element queries exclude fully transparent controls.
- When the browser executable cannot start, the error includes the loader diagnostic so you can identify missing system libraries.
- Recorded plain alerts can be acknowledged after JavaScript resumes, including through `dismiss_modal`.

## [0.22.1] - 2026-11-29

### Fixed

- **`bundle exec capybara-lightpanda report` downloads the browser before your tests start.** A suite that blocks HTTP with WebMock or VCR can now run it the first time. Before, the download happened inside the test process and was blocked.

## [0.22.0] - 2026-11-29

### Added

- **`bundle exec capybara-lightpanda report` runs your system tests on Lightpanda and writes the beta report.** It prints how many of the examples that opened a page passed, the failures grouped by error class, and a link to a GitHub issue that is already filled in. Nothing is sent for you, and the link has no test names, paths or page content. Pass your own command after `--`.
- **`drag_to` works with drag libraries that aren't HTML5**, such as Dragula, jQuery UI, jsTree and SortableJS's fallback. Before, it raised `NotImplementedError`. `drag_by` and modifier keys on these drags are still unsupported.
- **`click(x:, y:)` offsets are honored**, and click events now report the pointer position, so handlers that read `clientX` / `clientY` see real values.
- **`click(delay:)` holds the button down** for that long, so long-press handlers run.

### Changed

- **The first action after a page loads waits for the page to finish starting up**, up to 250 ms. A click or `fill_in` sent right after `visit` no longer races scripts that the page queues on load.
- **`text` on a `<textarea>`, or an element that contains one, matches Selenium**: it includes the text the page was rendered with, while `value` still returns what was typed. The Cuprite-compatible driver is unchanged.

### Fixed

- **A click that starts a navigation late no longer returns too early.** The next step could run against the old page about one click in three under load.
- **`fill_in` on a field with `minlength` or `maxlength`** types the last character, so the browser validates the length as it does for a user, and keeps the text and key events it sends.
- **`click(delay:)` keeps its target and still follows a link.**
- **A pointer drag presses the mouse once**, not twice.

## [0.21.0] - 2026-11-28

> **The gem now downloads Lightpanda 1.0.6** (was 1.0.5). It lands in a new file in `~/.cache/lightpanda/`, so the next run after `bundle update` fetches it. To stay on 1.0.5, set `LIGHTPANDA_VERSION=1.0.5`.

### Added

- **`within_frame` works on iframes from another site**, such as a payment form (Stripe Elements), a video embed, or a `localhost` frame inside a `127.0.0.1` page. Inside the frame, `find`, `fill_in`, `click`, `send_keys`, `evaluate_script` / `execute_script` / `evaluate_async_script` and `frame_url` / `frame_title` act on the frame's own page. Before, `find` found nothing there and scripts raised `TypeError`, so these specs had to stay on Chrome.
- **A time zone per test.** On Lightpanda 1.0.6 (the new default), `page.driver.browser.page.command("Emulation.setTimezoneOverride", timezoneId: zone)` switches the zone `Date` and `Intl` report, and `reset!` restores it. On 1.0.5 and older it still raises `Capybara::NotSupportedByDriverError`; use the `timezone:` driver option there.
- **Ferrum 0.21's browser API on the Cuprite-compatible driver.** A suite written for Cuprite 0.21 can call `go_to(url, referrer:)`, `network.emulate`, `network.wait_idle`, `await_navigation` and `await_download`. The 0.20 names keep working.
- **`fill_in ..., fill_options: { clear: ... }` follows Selenium.** `clear: :none` appends to the field instead of replacing it. An Array of keys is pressed before the value is typed. Other options print a warning instead of being silently ignored.

### Changed

- **A `"\n"` in `send_keys` is the Enter key**, as with chromedriver: `send_keys("query\n")` runs Enter handlers and submits the form. Before, the newline vanished in an `<input>`.
- **`set` with an Array on a field without `multiple` raises `ArgumentError`**, as Selenium and Cuprite do, instead of typing `'["x", "y"]'` into it.
- **`accept_*` / `dismiss_*` return as soon as the dialog opens**, up to 50 ms sooner per call.

### Fixed

- **A large result no longer kills the session.** An `evaluate_script` result between 64 and 100 MiB now arrives. A message over 100 MiB, in either direction, raises `DeadBrowserError` naming the size limit, instead of an error that read like a browser crash.
- **An interrupted `quit` still stops the browser.** If `quit` is cut short by `Timeout.timeout`, Ctrl-C or `Thread#raise` while the browser hangs, Lightpanda is still stopped and the driver can start again. Before, the browser kept running until your test process exited.
- **A `ws_url` on an unreachable host fails within `handshake_timeout`**, with an error naming the host, instead of hanging for the OS connect timeout (about 75 s on macOS).
- **Selenium-style `driver.action(async: true)` no longer raises `ArgumentError`**: Selenium's `async:`, `devices:` and `duration:` keywords are accepted and ignored.

## [0.20.1] - 2026-11-20

> **The gem now downloads Lightpanda 1.0.5** (was 1.0.4). It lands in a new file in `~/.cache/lightpanda/`, so the next run after `bundle update` fetches it. To stay on 1.0.4, set `LIGHTPANDA_VERSION=1.0.4`.

### Changed

- **Element positions follow the page's layout more closely.** Lightpanda 1.0.5 places boxes by block flow, `position: absolute/relative` and grid instead of stacking them at fixed offsets, so `obscured?`, `wait_for_stop_moving` and HTML5 `drag_to` see different rectangles than on 1.0.4. The gem's own suites and Capybara's shared specs pass unchanged.

### Fixed

- **`obscured?` no longer reports an element as covered by an empty block or an `inert` overlay** that follows it in the page.
- **Pages that wait on upload progress now finish:** `xhr.upload` fires its `loadstart`/`progress`/`load`/`loadend` events.

## [0.20.0] - 2026-11-19

> **Migrating from Cuprite or Selenium?** Keep your driver name with `Capybara::Lightpanda.register_cuprite_driver`, and your Selenium helpers (`manage.cookie_named`, `logs.get(:browser)`, `action.send_keys`, `download_path=`) now work as they are. **Already on `:lightpanda`?** Four defaults changed, listed under Changed: `evaluate_async_script` now times out at Capybara's wait, `wait_for_network_idle` waits for response bodies, `right_click` / `double_click` press the target first, and `logs.get(:browser)` includes uncaught errors.

### Added

- **`timezone` driver option.** `timezone: "America/New_York"` makes `Date` and `Intl` in the page report that zone, whatever the host or CI runner is set to. Lightpanda accepts `Emulation.setTimezoneOverride` but ignores it, so the zone is given to the browser process alone: your test process and your app keep theirs. It is one zone per browser process, not per test, and has no effect with `ws_url`.
- **`page.driver.resize(width, height)` and `page.driver.browser.downloads.set_behavior(save_path:, behavior:)`**, the Cuprite and Ferrum spellings, so a suite ported from Cuprite no longer stops on `NoMethodError` in its setup. `resize` drives the same viewport as `current_window.resize_to`; `set_behavior` points downloads at another directory (`:allow`) or turns them off (`:deny`) until the next `reset!`.
- **`page.driver.user_agent=`** sets the `User-Agent` request header and `navigator.userAgent` together, until the next `reset!`. A `User-Agent` passed to `headers=` only changes the request header.
- **A Cuprite suite can keep its driver name.** `Capybara::Lightpanda.register_cuprite_driver(:better_cuprite, window_size: [1200, 800])` registers a Lightpanda driver under the name your `driven_by` already uses, so specs and shared hooks stay as they are. Options the browser can't honor (a Chrome HTTP `url:`, a `wss://` endpoint, Chrome flags, headed mode, `inspector: true`, unknown keys) raise before a browser starts; an empty `browser_options: {}`, `pending_connection_errors: false`, `slowmo: 0`/`nil` and `inspector: nil`/`false` are accepted. On this driver a `visit` the browser can't complete (refused connection, DNS failure) raises `Ferrum::StatusError` when Ferrum is loaded and `Capybara::Lightpanda::StatusError` otherwise. The driver also answers `wait_for_reload`, `network_traffic`, `clear_network_traffic`, `clear_memory_cache`, `cookies` and `set_cookie`. Both `:cuprite` and `:lightpanda` stay registered whichever gem loads first.
- **Cuprite and Ferrum helpers on `page.driver.browser`.** `headers.get/set/add/clear` (with Ferrum's navigation-only Referer for `add(..., permanent: false)`); `cookies.set(url:)` and `cookies.remove(url:)`; `network.traffic` entries answer `request.url`, `response.status` and `finished?` while keeping their hash keys; `network.status`, `network.response`, `network.clear(:traffic)` / `clear(:cache)` and `wait_for_idle(duration:)`; `downloads.wait { click_link "Report" }`, which runs the block and waits for the download it starts; `wait_for_reload(seconds)`; and `page.command(...)` for raw CDP on the page. Under the opt-in registration, cookies follow Cuprite: `cookies.set` without a domain uses the current host, `cookies.remove(name:)` removes the name at every path, and `cookies.all` is a hash keyed by name.
- **Runtime timezone switching where the browser supports it.** `page.driver.browser.page.command("Emulation.setTimezoneOverride", timezoneId: zone)` checks that the page really reports the zone. Lightpanda 1.0.4 and current nightlies ignore the command, so it raises `Capybara::NotSupportedByDriverError` there instead of letting a spec run in the wrong zone; use the `timezone:` option for a fixed zone.
- **Click modifiers reach the page.** `click(:shift)`, `click(:control, :alt)`, `click(:meta)` set `shiftKey`/`ctrlKey`/`altKey`/`metaKey` on the mouse events, for `click`, `right_click` and `double_click`.
- **Selenium helpers shared by Rails suites.** `page.driver.browser.manage.all_cookies`, `cookie_named(name)` and `delete_all_cookies` (scoped to the current document, as WebDriver is); `manage.window.resize_to(w, h)`; `browser.download_path = dir`; `browser.action.send_keys(:arrow_right).perform` for the arrow keys and Enter, sent to the focused element; and `element.native.attribute("validationMessage")`, which reads live properties as strings. `logs.get(:browser)` entries gain `time` and `as_json`.
- **Coordinate mouse calls say what to do.** `page.driver.browser.mouse` and a non-HTML5 `drag_to` raise with a message pointing the example to Cuprite (Chrome), since Lightpanda has no rendered layout. `respond_to?(:mouse)` stays false, so suites that already check for it keep falling back.
- **`Capybara::Lightpanda::ScriptTimeoutError`** and **`NoSuchCookieError`** error classes.

### Changed

- **`evaluate_async_script` waits as long as Capybara does.** The callback now has `Capybara.default_max_wait_time` (2 seconds unless you changed it), as on Selenium and Cuprite, and a late callback raises `Capybara::Lightpanda::ScriptTimeoutError`. It used to have the driver's 15-second `timeout` and returned the late value. Wrap a slow script in `using_wait_time(15) { ... }` to keep the old budget.
- **`wait_for_network_idle` waits for response bodies.** A request now counts as in flight until its body has arrived, not just its headers, as in Chrome and Cuprite. A page holding a stream open (`EventSource`, a long download) therefore never goes idle: `wait_for_network_idle` returns `false` after its timeout where it used to return `true`. Pass `connections: 1` (or the number of streams) on such pages. Redirect hops and failed requests still close at once.
- **`right_click` and `double_click` send the whole press.** They now dispatch `mousedown` and `mouseup` around the `contextmenu` or `click`, and move focus, as a pointer does. `double_click` also activates its target once before `dblclick`, as Chrome and Cuprite do: a double-clicked link is followed and a double-clicked checkbox is toggled. They used to dispatch `contextmenu` or `dblclick` alone.
- **`logs.get(:browser)` reports uncaught errors.** Uncaught exceptions and unhandled promise rejections now appear as `SEVERE` entries next to console messages, as in Chrome's browser log, so a teardown that fails on `SEVERE` entries catches them. Entry timestamps are wall-clock milliseconds (Lightpanda's own event clock counts seconds since the host booted) and `to_s` reads `"<time> <LEVEL>: <message>"`. `console_logs` and `page_errors` entries gain `received_at` (epoch milliseconds).
- **Typing sends key events.** `send_keys("NT")` now fires `keydown`, `keypress` and `keyup` for each character a US keyboard types, as a user's typing does; it used to fire `input` alone. `fill_in` still writes the value in one step, and now fires one `keydown` and one `keyup` around it. A table filter, autocomplete or counter bound to `keyup` or `keydown` runs as it does on Selenium and Cuprite. A page that cancels `keydown` to refuse a character now refuses it under `send_keys` too.
- **A user agent the browser refuses is no longer silent.** Lightpanda ignores any user agent containing `Mozilla` and answers as if it had applied it, so the suite ran on `Lightpanda/1.0` with no signal. `user_agent=` raises on such a value and `headers=` / `add_headers` print a warning. Drop the `Mozilla/5.0` prefix and keep the device tokens: the `browser` and `device_detector` gems read `Lightpanda/1.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) Mobile` as an iPhone.

### Fixed

- **Clicking a select2 that can be cleared no longer clears it.** With `allowClear` and a value, select2 4 puts its "×" just before the selected text. The click landed on the "×", so the value was emptied and `change` fired before the list opened; a page that reloads on change then lost the list, and the option was never found. The click now lands on the text, as a pointer in the middle of the field does.
- **Table rows read like your previous driver's.** The two Chrome drivers disagree on the text of a table row: Cuprite separates cells with a tab (`"Total due\t$0.00"`), Selenium with a space (`"Total due $0.00"`). The `register_cuprite_driver` registration now keeps the tab, as Cuprite does; the stock `:lightpanda` driver keeps the space, as Selenium and every earlier release do.
- **`send_keys` reaches a rich-text editor in an iframe.** When the iframe's `<body>` is the editable area (TinyMCE, CKEditor 4), the keys were dropped, or typed into whatever field the top page had focused. They now go to the editor, after its existing text. `send_keys` on a paragraph inside an editor types into that editor.

## [0.19.1] - 2026-11-18

### Fixed

- **Clicking a multi-select select2 field that already holds a choice opens its dropdown.** The click landed on the selected choice, which select2 ignores, so the dropdown never opened and the next `find` of an option failed. The click now stops on the field itself. Single-select select2 and other clicks behave as before.

## [0.19.0] - 2026-11-17

> **The default browser is now a release, not the nightly.** If you relied on the rolling nightly, set `Capybara::Lightpanda::Binary.required_version = "nightly"` or `LIGHTPANDA_VERSION=nightly`. `required_version = nil` now means "the gem's default release".

### Changed

- **Each gem version downloads the Lightpanda release it was validated against** (1.0.4 for now) instead of that day's nightly. The browser changes when you upgrade the gem and not otherwise, and CI no longer breaks because of a nightly published that morning.
- **Upgrading the gem no longer leaves a too-old browser in the cache.** The binary is cached per version, so the new gem fetches its own release instead of failing at driver start with "Lightpanda … is too old". On the nightly, a cached build below the required version is now re-downloaded at once instead of being kept for up to 24 hours.

### Added

- **`bundle exec capybara-lightpanda install`** downloads the browser ahead of the test run. Call it from `bin/setup` and from a CI step when your suite stubs HTTP (VCR/WebMock), which blocks the download the driver would otherwise do on first use. It takes a version (`install nightly`, `install 1.0.4`), `--force` to re-download, and `-r FILE` to load your `Binary.configure` block. `version`, `path` and `remove` are there too.
- **`LIGHTPANDA_VERSION`** picks the browser version from the environment.
- When a download is blocked and nothing is cached, the driver now prints the command to run, next to the HTTP stub's own error.

## [0.18.0] - 2026-11-16

> **Update Lightpanda before upgrading.** This release requires Lightpanda **1.0.4** or a nightly build ≥ 12015. The driver refuses anything older and names the version it found. Pin `1.0.4` for a reproducible browser. On Intel Macs, Lightpanda 1.0.3 crashes on the first HTTPS request; 1.0.4 fixes that.

### Fixed

- **`visit` waits for the page's JavaScript.** With a recent Lightpanda, `visit` could return before deferred and module scripts (Stimulus controllers, Turbo) had run, when the page took more than 2 seconds to load. The next `click` or `fill_in` then hit a page whose handlers weren't attached yet and was silently lost. `visit` now waits until those scripts have run.
- **`send_keys` on a rich-text editor types after the existing text.** On a `contenteditable` element that already held text, `send_keys` used to type in front of it ("xEdit me" instead of "Edit mex"). It now appends, as Chrome and WebDriver do.
- **A page with an iframe no longer lets `visit` or `click` move on too early.** When an iframe (an embedded widget, a video, a tweet) finished loading before the page itself, `visit` and a `click` that navigated returned while the page's own scripts were still pending, so the next click could do nothing. Seen on Forem: the comment menu never opened. They now wait for the page itself.
- **Text failure messages say what was searched for.** When no element held the text, `find("li", text: "…")` failed with just `Unable to find css "li"`. It now reads `Unable to find visible css "li" with text "…"`, and `assert_selector` lists the elements it rejected ("Also found …").

## [0.17.1] - 2026-11-08

### Fixed

- **Clicks no longer stall after Turbo cancels a request.** When Turbo aborted a fetch (a newer click or visit replacing it), or a Turbo Stream render was cancelled or raised, the driver kept thinking the page was busy. Every later `click`, `send_keys` or `go_back` then waited the full driver timeout. Each request and each stream render is now counted out exactly once, whatever way it ends.
- **A crashed browser is restarted instead of failing the next test.** If Lightpanda died during a navigation, the driver didn't notice, and the next `visit` raised `DeadBrowserError`. It now detects the crash and starts a fresh browser. Each restart also used to leave the dead browser's process tracked and running; it is now cleaned up, and a browser that fails partway through startup no longer leaves a process behind.
- **`accept_alert` / `accept_confirm` only match a dialog opened inside their block.** An earlier, unhandled alert could satisfy a later `accept_alert` whose block opened nothing, so the test passed when it should have failed. And after an `accept_confirm` that timed out, the next unwrapped `confirm` was silently accepted; it is now dismissed and reported like any unexpected dialog.
- **`status_code` and `response_headers` describe the page, not an iframe.** A page that embedded an iframe returning 404 reported `status_code == 404`, along with the iframe's headers. They now always come from the top-level page.
- **A failing key in `send_keys` no longer leaves modifiers held down.** If a key in a chord like `[:shift, "a"]` raised, Shift stayed pressed for the rest of the test.
- **Commands cut off by a dying browser raise `DeadBrowserError`, not `TimeoutError`.** And shutting down a browser that has stopped responding now always finishes, instead of raising partway through.
- **Lightpanda release candidates are accepted.** An RC build (for example `1.0.4-rc1`) was rejected as "too old" even when it was newer than the required version.

## [0.17.0] - 2026-11-05

> **Update Lightpanda before upgrading.** This release requires Lightpanda **1.0.3** or a nightly build ≥ 11647. The driver refuses anything older and names the version it found. Pin `1.0.3` for a reproducible browser.

### Changed

- **`<a download>` links download natively on Lightpanda 1.0.3.** The driver used to wait for a 1.1 release before letting the browser handle a link's `download` attribute itself, so on 1.0.3 it also went to the link's URL. Every supported browser now handles it natively, and the driver leaves the download to it.

### Fixed

- **`reset_session!` no longer starts a browser just to reset it.** Resetting a session that never opened a page used to launch Lightpanda first. When that launch failed, the reset waited for the full process timeout a second time.
- **Contenteditable elements are detected as browsers detect them.** `contenteditable="plaintext-only"` now counts as editable. An unrecognised value such as `contenteditable="bogus"` now inherits from its parent instead of making the element editable. A page with `document.designMode = "on"` is editable throughout. SVG elements are ignored. This affects which element a click focuses and where `send_keys` types.
- **A stalled browser can no longer hang a command past its timeout.** The timeout used to cover only the wait for the reply, so a browser that had stopped reading could hold the call much longer while it was still being sent. Sending and waiting now share one deadline.

## [0.16.0] - 2026-10-26

### Fixed

- **`trigger(:click)` waits for the page it loads.** Calling `element.trigger(:click)` on a link or submit button returned before the new page arrived, so the next step ran against the old page. It now waits the way `click` does.
- **Clicking a `<a download>` link no longer cancels the download on recent nightlies.** From nightly 11097 (and the upcoming 1.1 release line), Lightpanda starts the download itself when a link has a `download` attribute. The driver then also went to the same URL, which cancelled the download and replaced the page. The driver now leaves the download to the browser. Older browsers behave as before.
- **`obscured?` sees overlays inside a shadow root.** On browsers that can hit-test inside shadow trees (recent nightlies), an element covered by another element in the same shadow root now counts as obscured; before, it was always reported as not obscured. Older browsers give the same answer as before.

## [0.15.0] - 2026-10-23

> **Update Lightpanda before upgrading.** This release requires Lightpanda **1.0.2** or a nightly build ≥ 10965. The driver refuses anything older and names the version it found. Pin `1.0.2` for a reproducible browser.

### Added

- **The driver keeps Lightpanda's recent output.** `browser.process.output` returns the browser's last 100 lines of output. When the browser crashes during a navigation, the `DeadBrowserError` message quotes the last 20 of those lines, so the crash is no longer silent.

### Changed

- **`page_errors` now reads the browser's own exception reports.** It used to rely on a script the driver injected into every page to listen for errors. It now reads `Runtime.exceptionThrown`, the event Chrome clients use, which Lightpanda emits from 1.0.2. The entries look the same as before. Two differences: an error that the page cancels itself (an `error` listener calling `preventDefault()`) is no longer listed, as in Chrome; and the driver no longer adds a listener script to your pages.
- **Finding elements by text is much faster.** `find("li", text: "…")` used to ask the browser about every candidate one by one. Visibility and text are now checked inside the find itself: on a list of 300 items, that's 4 round-trips instead of about 500.

### Fixed

- **`page_errors` no longer lists rejections the page handled.** On Lightpanda 1.0.1, a promise rejected and caught in the same tick (`asyncFn().catch(handler)`, `Promise.reject(e).catch(handler)`) still showed up in `page_errors` as an unhandled rejection. The new browser floor fixes this.
- **`find` and `click` work before the first `visit`.** On a fresh session, or right after `reset_session!`, finding an element built with `execute_script` raised `ReferenceError: _lightpanda is not defined`.
- **Delegated `change` and `submit` handlers fire again under jQuery 1.x.** jQuery 1.x checks at load time whether the browser supports these events on `window`. Lightpanda used to fail that check, so jQuery switched to its old Internet Explorer workaround and no delegated `change` or `submit` handler ever ran (Solidus admin, Backbone-era apps). The new browser floor fixes this; no code change required on your end.
- **`send_keys` types numbers, as Selenium does.** `send_keys [1, :tab]` used to drop the `1` silently and send only the Tab.
- **An HTML5 drag ends with `drop` or `dragleave`, never both.** `drag_to` fired `dragleave` and then `drop` on a target that accepted the drag. Libraries such as Pragmatic drag and drop read that `dragleave` as the drag leaving the window and dropped onto nothing.
- **`drag_to` keeps every `dragover` inside the viewport on recent nightlies.** From nightly 10661, the target could end up above the window, so the first `dragover` reported a negative `clientY`, which sortable lists and dropzones that hit-test on coordinates misread. The driver now centers the target itself, as Chrome does.
- **Elements inside a shadow root are no longer reported as obscured.** `obscured?` reported every shadow DOM element as covered by its own host.
- **`trigger(:input)` sends a real `InputEvent`.** Listeners that read `event.inputType` got `undefined`; they now get `"insertText"`, as when typing.
- **`evaluate_script` no longer times out on a string that ends in half an emoji.** The result was dropped and the call waited for the full timeout. The broken character now comes back as `�`.
- **Passing an element from a previous page to `execute_script` lets Capybara find it again.** It used to raise a plain `BrowserError`; Capybara now treats the element as obsolete and finds it again in the new page.

## [0.14.2] - 2026-10-14

### Fixed

- **A browser that stops reading no longer hangs the test process.** If Lightpanda got stuck (a page in an endless synchronous loop, a stopped process) while a large command was being sent, about 1 MB and up (a big `execute_script` bundle, for example), the send blocked forever: the command's timeout never started, every other command waited behind it, and so did quitting the browser, at exit included. Sending now gives up after the command's timeout and raises `DeadBrowserError`.
- **Clicking a `mailto:` or `tel:` link keeps the page, as in Chrome.** On Lightpanda 1.0.0, clicking `<a href="mailto:someone@example.com">` left the page and loaded `example.com`, the host in the address. On nightlies 10261 to 10535, clicking a `tel:` link left the page unusable: every later call raised `NoExecutionContextError`. The page now stays and your own click handlers still run. The same applies to any link whose scheme the browser can't load (`sms:`, `ftp:`…).

## [0.14.1] - 2026-10-12

### Fixed

- **A click that loads a new page waits for that page's scripts.** `click` used to return as soon as the new document existed, before its deferred and module scripts had run. Apps load Stimulus, Turbo and Bootstrap that way, so the next action could land on a page whose handlers were not wired yet: a Bootstrap collapse that did not open, a `confirm()` that never showed (`accept_confirm` raised `ModalNotFound`) while the form was submitted anyway, a form posted before its JavaScript was ready. The click now also waits for `DOMContentLoaded`, as Cuprite waits for the load event. `send_keys`, `go_back` and `go_forward` wait the same way when they load a new page. Clicks that don't navigate are as fast as before.
- **A click on a link that Turbo hands back to the browser waits for the new page.** With Turbo on the page, such a click returned immediately on the page being left, because Turbo reported activity and went idle again before the navigation started.

## [0.14.0] - 2026-10-11

### Fixed

- **`evaluate_script` returns `Capybara::Lightpanda::CyclicObject` for a result that references itself, as Cuprite returns `Ferrum::CyclicObject`.** A self-referencing object used to raise `BrowserError: Object reference chain is too long`. So did `evaluate_script("window")` on recent Lightpanda nightlies, and on older builds it came back as a broken element.
- **`Cookies#load` keeps restoring a file when one cookie is malformed.** Recent Lightpanda nightlies reject a cookie with a `;` or control character in its name or value, as Chrome does, where older builds stored it. A file saved from an older build could hold such a cookie, and `load` stopped at it with a `BrowserError`. It now skips that cookie and names it in its warning, like any other cookie the browser refuses. `Cookies#set` still raises for it.
- **Clicking a `javascript:` link no longer breaks the page on recent Lightpanda nightlies.** On nightly 10261 and later, clicking `<a href="javascript:void(0)">` (select2, Bootstrap toggles, older jQuery code) left the page unusable: every later `find` or `evaluate_script` raised `NoExecutionContextError` until the next `visit`. The link's code still runs, once, and the page stays.
- **A click waits for the page it navigates to, even when the server is slow.** `click` used to return after about 50 ms, before a link, `window.location` assignment or form submission had loaded the next page whenever the server took longer than that (a slow action, a redirect). The very next `current_url` or `assert_current_path(..., wait: 0)` then read the page being left. The click now waits for the new page, as in Cuprite. Clicks that don't navigate are as fast as before, and so are `pushState` and anchor clicks. A navigation that fails, such as a refused connection, doesn't make the click wait for the timeout. `send_keys` waits the same way when Enter submits a form.
- **`go_back` and `go_forward` keep the page when the history entry comes from `pushState`.** They used to reload the document from the server, so the page's JavaScript state was lost and no `popstate` event fired: a "browser back button" test on a step-by-step page could not pass. They now behave like the browser's buttons: the page stays, `popstate` fires and `current_url` is up to date when the call returns. Going back or forward to another page still loads it, and the call waits for it. Lightpanda limit: on Lightpanda 1.0.0 this only applies when the two entries differ by their `#fragment`. When `pushState` changed the path (Turbo Drive, client-side routers), 1.0.0 still reloads the page ([lightpanda-io/browser#3726](https://github.com/lightpanda-io/browser/issues/3726)); nightly builds from 10239 keep it.
- **Clicking a link inside an iframe navigates the iframe, not the whole page.** Inside `within_frame`, `click_link` used to replace the whole page with the link's target, and a `#fragment` link in a frame did the same. Links with `target="_top"` or `target="_parent"` still leave the frame, as in Chrome.
- **Scripts run inside the frame within `within_frame`.** `execute_script`, `evaluate_script` and `evaluate_async_script` used to run against the page around the frame, so `document` and `window` were the top page's. They now see the frame's document, as in Chrome.
- **An element found in an iframe goes stale when that iframe navigates.** It used to keep answering from the old document: empty text, not visible, clicks that did nothing. Capybara never found it again. It is now treated as obsolete, as in Chrome, and Capybara's automatic reload finds the element in the new page.
- **`select` works in a form that has a field named `disabled`.** On recent Lightpanda nightlies, an `<input name="disabled">` made every option in its form read as disabled, so `select` silently did nothing.

## [0.13.0] - 2026-10-03

> **Update Lightpanda before upgrading.** This release requires Lightpanda **1.0.0** or a nightly build ≥ 9994. The driver refuses anything older and names the version it found. Tagged releases work again: pin `1.0.0` for a reproducible browser.

### Changed

- **Cross-origin requests follow CORS, as in Chrome.** Lightpanda 1.0.0 enforces CORS by default, and the driver doesn't turn it off, so a `fetch` or XHR your app sends from `127.0.0.1` to `localhost` (or to another port) is blocked there just as Chrome would block it. Suites already green on Cuprite or Selenium are unaffected. A blocked request is listed in `network.traffic` with an `:error` and no response, and it no longer stalls `wait_for_network_idle` (see Fixed).
- **`Cookies#set` returns whether the browser accepted the cookie.** Lightpanda now refuses `SameSite=None` without `Secure`. `set` returns `false` in that case instead of dropping the cookie silently. `Cookies#load` repairs cookie files saved by older versions, which marked every cookie `SameSite=None`, and warns about any cookie it still can't restore.

### Fixed

- **Clicking a field focuses it again.** On current Lightpanda builds, `click` followed by `send_keys` sent the keys to the page body instead of the clicked field. Clicking a field, a label or a contenteditable region now focuses it, and clicking empty space blurs the focused element, as in Chrome. Capybara's `active_element` specs now pass.
- **`send_keys` appends to a field's existing value.** On a field that was pre-filled and not yet focused, `send_keys("x")` produced `"xfoo"` instead of `"foox"`. Typing now starts at the end of the value, as in chromedriver. If you need to type at a specific position, focus the field and place the caret yourself first.
- **Backspace, Delete, Tab, Escape and the arrow keys reach the page.** Previously only keys that type a character were delivered, so these keys did nothing. They now edit fields, move the caret and extend the selection with Shift. A `beforeinput` handler can cancel an edit, which input-mask libraries rely on.
- **Ctrl/Cmd shortcuts no longer type a character.** `send_keys([:ctrl, "a"])` used to insert a stray `a`. Your shortcut handlers still receive the key.
- **`select` never picks a disabled option, and picks the right one when values repeat.** When several options shared the same value, the first one was always selected.
- **Failed requests no longer stall `wait_for_network_idle`.** A request that failed without a response (blocked by CORS, refused connection) stayed pending until the timeout expired.
- **`console_logs` shows objects.** `console.log({a: 1})`, arrays and DOM elements used to appear as empty text. They now appear as a short description.
- **A browser crash no longer takes your test process down with it.** If the connection died unexpectedly, the error could be raised somewhere unrelated in your test, or abort a server before its cleanup ran. Commands now fail cleanly with `DeadBrowserError`, waiting commands are released immediately, and each crashed browser releases its connection instead of keeping it open until garbage collection.
- **`matchMedia` listeners fire when you resize the window.** `resize_window_to` now runs the JavaScript breakpoint handlers. Stylesheet `@media` rules still only apply after the next `visit`.

## [0.12.0] - 2026-08-28

> **Update Lightpanda before upgrading.** This release requires a Lightpanda nightly build ≥ 8875, and the rolling `nightly` tag now carries it (8982 as of 2026-08-28), so updating the browser is all it takes. **No tagged Lightpanda release is new enough yet**: 0.3.7 is below the floor, so version pinning stays unavailable until Lightpanda ships its next release.

### Added

- **The keyboard activates things.** Pressing Enter on a button, link or submit input — and Space on a button, checkbox or radio — now does what it does in a real browser: the control activates, forms submit, checkboxes toggle. Previously `send_keys(:enter)` and `send_keys(:space)` were silently ignored on those controls, so keyboard-accessibility specs passed by doing nothing. Printable keys also emit `keypress` now, and a handler that cancels `keypress` correctly suppresses Enter's implicit form submission.
- **A closed `<dialog>` is properly hidden.** Text and controls inside a `<dialog>` that has never been opened no longer match Capybara's default visibility filter. Suites using the `<dialog>`-as-confirmation idiom (Turbo, Spree 5's admin) could previously "find" and click a confirm button that was not on screen — passing where Chrome would have raised `ElementNotFound`.
- **Uppercase inline styles hide elements.** `style="display: NONE"` and `style="visibility: HIDDEN"` are now treated as hidden, matching the CSS spec's case-insensitive keywords. Legacy templates and CMS output that upcase keywords no longer read as visible.
- **`ws_url:` accepts `localhost`.** Connecting to an externally-managed Lightpanda over `ws://localhost:PORT/` works; previously only an IP literal such as `ws://127.0.0.1:PORT/` was accepted by the browser's handshake.

### Fixed

- **Keyboard-triggered navigation is waited for.** Now that Enter activates a submit button, pressing it starts a real navigation — but `send_keys` returned without waiting for it, so the very next `current_url` (or any non-waiting assertion) could still report the previous page. Keystrokes now settle the page the same way a click does. As with a click, a navigation whose server round-trip is slow still needs one of Capybara's waiting matchers, such as `have_current_path`.

- **Iframes keep working when the browser stops loading them by default.** Lightpanda build 8946 turns off `<iframe>` and Web Worker loading unless asked: the parser still puts the iframe in the DOM, but no frame is ever created, so `within_frame` and `switch_to_frame` find nothing and report no cause. The driver now asks for both on every session, which holds today's behavior across the change and needs no newer browser — the request is understood by every build the gem supports. Nothing to configure. If you run the rolling nightly, take this before your browser passes 8946.

- **A browser you manage yourself is version-checked like one the gem spawns.** `ws_url:` was the only way into the driver that skipped the version floor: a Lightpanda too old for the gem connected happily, then failed further along as a CDP error naming neither the version nor the option that let it through. The driver now reads the version over CDP at connect and refuses anything below the floor, with the same message the spawn path produces. An endpoint that cannot report a version at all — a Lightpanda older than the command, or a Chrome pointed at by mistake — is refused for the same reason. `page.driver.browser.version`, `.nightly_build` and `.release` report the browser on this path now instead of returning `nil`.

## [0.11.0] - 2026-08-25

> **Update Lightpanda before upgrading.** This release requires a Lightpanda nightly build ≥ 8796 (2026-08-25 or newer). **No tagged Lightpanda release is new enough yet**: 0.3.7 is below the floor and is now refused, so version pinning is unavailable until Lightpanda ships its next release — CI runs on the rolling nightly in the meantime.

### Added

- **Drag and drop between elements.** `element.drag_to(target)` performs an HTML5 drag — `dragstart` through `drop` with a shared `DataTransfer`, so dropzone pages and `setData`/`getData` handlers behave as in Chrome, and drag events carry whole-number coordinates like Chrome's. Libraries that only respond to real mouse movement (SortableJS's fallback mode) remain out of reach — there is still no layout engine to drive a pointer through.
- **`load_images` driver option.** `load_images: true` makes the browser fetch `<img>` sources over the network, so image requests appear in `network.traffic` and are counted by `wait_for_network_idle` — useful for suites that assert on image traffic. Off by default (images are skipped entirely, as before). Needs a nightly from 2026-08-26 onward.
- **Screenshots show the page.** `save_screenshot` — and the automatic failure screenshots capybara-screenshot takes — now produce a real rendering of the page's content instead of a fixed placeholder image. It is a text-layout rendering, useful for seeing what the DOM held at failure time; pixel-accurate visual regression still needs a full browser.

### Removed

- The internal workaround for reading an element's `draggable` state is gone now that the browser answers natively — no change required on your end.

## [0.10.0] - 2026-08-19

> **Update Lightpanda before upgrading.** This release requires a Lightpanda nightly build ≥ 8448 **or a tagged release ≥ 0.3.7**. The driver refuses to start below either floor and tells you which version it found. If you pin the browser (see below), pin `0.3.7` or newer.

### Added

- **Tagged Lightpanda releases are accepted, and can be pinned.** Set `Capybara::Lightpanda::Binary.required_version = "0.3.7"` and the driver downloads that exact release, so CI runs against the same browser every time instead of whatever the rolling nightly is that morning. Pinned binaries live in their own path (`~/.cache/lightpanda/lightpanda-0.3.7`), so several can coexist and a stale nightly can no longer shadow the pin. The docs have a CI recipe, including the pre-provisioning step suites that stub HTTP (VCR/WebMock) need.
- **File downloads.** When your app sends a file with `Content-Disposition: attachment` (`send_file`, `send_data`), the browser saves it to disk. `page.driver.downloads` lists the completed files, `page.driver.wait_for_download` blocks until in-flight ones finish. Turned on automatically when a destination exists: the new `:save_path` driver option, else `Capybara.save_path`. Responses that rely on MIME type alone (a bare `text/csv` with no `Content-Disposition`) are rendered as a page, not downloaded.
- **Uncaught JavaScript errors are captured.** `page.driver.browser.page_errors` returns every uncaught exception and unhandled promise rejection from page JS (message, file, line, column, stack). Previously a handler dying on a `TypeError` left `console_logs` empty and the failure surfaced far away as `ElementNotFound`. Kept separate from `console_logs`, which still holds only explicit `console.*` calls.
- **`raise_on_unhandled_modal` driver option.** A `confirm`/`prompt`/`alert` that opens outside an `accept_*`/`dismiss_*` block used to be silently cancelled by the browser, so a runaway confirm cancelled the action and the spec still passed. The driver now warns on stderr naming the dialog text; with `raise_on_unhandled_modal: true` it raises `Capybara::Lightpanda::UnhandledModalError` from the click or `visit` that opened it. Wrapped dialogs are unaffected.
- **Window API.** `page.current_window.resize_to(w, h)`, `.size`, `.maximize`, `current_window_handle`/`window_handles`, `switch_to_window` — all single-window (Lightpanda has one page per connection; `open_new_window` says so). One sharp edge: resizing changes `window.innerWidth` and `matchMedia` immediately but does not re-evaluate `@media` for the page already loaded, so **resize, then `visit`** for responsive specs.
- **The `:window_size` driver option now does something.** It sets the viewport that `window.innerWidth`/`innerHeight`, `matchMedia` and `@media` rules see, so `@media`-gated markup resolves at the size you ask for. Nothing reflows (there is no layout engine), so an element off-viewport is not reported as obscured.
- **Selenium-named helpers shared across Rails suites work.** `page.driver.browser.logs.get(:browser)` (the "no JS errors" helper), `browser.execute_async_script` (axe-core), `element.native.send_keys(...)`, and `browser.execute_cdp` for raw protocol calls. `browser.switch_to.alert` raises with a message pointing at `accept_confirm`/`accept_alert` — dialogs here are answered before they open, so there is nothing to switch to afterwards.
- `Node#path` returns an XPath that re-finds the element (Capybara's contract), and `"(: Shadow DOM element - no XPath :)"` for an element inside a shadow root, as Selenium does. `Node#exists?` answers whether a node is still attached without raising.
- **Intel Macs and arm64 Linux** (Graviton-class CI runners) are supported; Lightpanda publishes binaries for both, the gem just refused to look them up.

### Changed

- **Minimum Lightpanda version raised** (nightly 8448 / release 0.3.7). What that buys your suite: elements hidden by Tailwind v4's layered CSS are correctly invisible; `<form method="dialog">` closes its dialog (the Turbo-confirm pattern in Spree 5's admin) instead of navigating away; `select` reaches options inside `<optgroup>`; pages scheduling more than 512 timers no longer stall; dynamically inserted scripts load and fire `load`/`error` correctly; setting a `<select>` value can no longer crash the browser mid-spec; and non-ASCII download filenames come through intact.
- **`Element#drop` hands files to the browser** instead of streaming their bytes through the driver, so there is no longer a size ceiling on dropped files and `file.type` is what the browser sniffs. Same call, same behavior for the page. Capybara's own `Element#drop` shared specs now run against the driver.
- **Visible text is what the browser renders.** `text` uses the browser's own `innerText`, so block breaks, hidden descendants and whitespace match what a real browser reports, instead of the driver's approximation.
- **Clicking a wrapper element reaches the widget inside it.** A click on a plain container descends to the first interactive child a pointer would have hit, so select2 dropdowns (and similar widgets that bind on an inner node) open when a helper clicks the outer container.
- **`hover` fires `mouseenter` as well as `mouseover`**, so Stimulus `mouseenter->` actions, Floating UI and tippy menus open. CSS `:hover` rules still do not apply (no pointer state).
- Default `window_size` is `[1920, 1080]`, Lightpanda's own default, rather than `[1024, 768]`; suites that want the old size pass it explicitly. An invalid `window_size` raises `ArgumentError` at driver construction.
- Large `execute_script` payloads (axe-core-sized bundles and bigger) no longer drop the connection: the CDP message cap is 100 MiB.
- More of Capybara's shared specs run and pass, and stay as regression cover: shadow DOM (`#shadow_root` finding/clicking/text), `node #style`/`#matches_style?`, `send_keys` key events, and `fetch`/XHR `FormData` submissions.

### Fixed

- **A redirect no longer stalls `wait_for_network_idle` for the rest of the session.** After any `redirect_to` (post-create, post-login), `page.driver.network.pending_connections` stayed at 1 and every `wait_for_network_idle` burned its full timeout. Redirect chains are tracked correctly now, `network.traffic` shows the 302 and the final 200 on the right URLs, and `status_code` still reports the final page. Regular clicks and visits were never affected.
- **A pinned browser version was silently ignored** whenever a binary was already cached, so CI kept running the nightly the pin was meant to replace. Pins are now self-verifying (see Added).
- **An interrupted browser download no longer corrupts the cached binary.** The refresh wrote over the file in place, so a dropped connection left a zero-byte "executable" that the fallback path then handed back as usable. Downloads go to a temp file and are renamed into place atomically.

### Internal

- Docs site resynced with what the gem does; a local `script/real-app` harness boots the real-apps CI targets and captures `console_logs`/`network.traffic` per failing example.

## [0.9.0] - 2026-06-18

### Fixed

- `send_keys(:ctrl, …)` (held or `[:ctrl, "a"]` array form) crashed with `NoMethodError` — `MODIFIERS` advertised `:ctrl` but `KEYS` lacked the entry. Both forms now dispatch Control correctly, and an unknown key symbol raises `ArgumentError` naming the key everywhere.
- `Driver#headers` no longer reports phantom values after `reset!` — the cached `extra_headers` are cleared with the disposed BrowserContext.
- A connection reset (RST) during the WebSocket handshake now raises `DeadBrowserError` like the FIN path instead of leaking a raw `Errno::ECONNRESET`.
- A duplicate CDP response frame for an already-answered command id no longer kills the process (`IVar#try_set` on the message thread).

### Changed

- `Browser` is now composed of include-modules (`Browser::Runtime` / `Finder` / `Navigation` / `Modals` / `Console`) — pure code motion, public API unchanged (verified method-for-method by reflection).
- The Network CDP domain has a single owner: `Network` captures the navigation response behind `Browser#status_code` / `#response_headers`, and traffic tracking is always on (cleared per `reset`, ferrum parity). `driver.network.disable` now visibly owns the caveat that it freezes status tracking.
- Port-in-use recovery dispatches on a typed `PortInUseError` (subclass of `ProcessTimeoutError`, so existing rescues keep working) instead of matching the error message; HTTP download failures raise `BinaryError` instead of `BinaryNotFoundError`.
- `Driver#reset!` rescues the gem's error hierarchy (plus `SystemCallError`/`IOError`) instead of `StandardError`, and warns on respawn — programmer errors no longer degrade into a silent browser restart per test.
- `Node#shadow_root` routes through the guarded `#call` path: reading the shadow root of a detached host now raises `ObsoleteNode` (handled by Capybara's `automatic_reload`) instead of silently returning stale content.
- Arrays without modifier symbols passed to `send_keys` now type via `insertText`, consistent with plain strings (previously synthesized per-char keyDown/keyUp).

- No-args `evaluate_script` / `execute_script` send the expression with `replMode: true` (DevTools-console REPL semantics) instead of wrapping it in an IIFE. Top-level `const`/`let` can now be redeclared across calls *and* state persists between calls, matching what users see in the Chrome console. JS exceptions still raise `JavaScriptError`.

### Removed

- Dead internal API swept (pre-1.0 cleanup; none had a caller or documented use): `Binary.run` / `.exec` / `.fetch` / `.version` / `.path` and the `Binary::Result` struct; `Browser#document_node_id`; `Client#ws_url` / `#options` readers; `WebSocket#open?`. Cuprite/Ferrum drop-in surface is deliberately KEPT and documented: `Options#window_size` / `#headless` (accepted, inert) and the never-raised `MouseEventFailed` / `NoSuchPageError` / `StatusError` (peer-taxonomy mirrors so migrated rescue lists keep loading).
- UPSTREAM_BUGS.md Bug #9 (`requestSubmit()` threw when a listener canceled the SubmitEvent) retired: fixed upstream, verified on the nightly this gem already requires. Contract tests pin both retired bugs in `test/features/upstream_bugs_test.rb`.

## [0.8.0] - 2026-06-12

> **Update Lightpanda before upgrading.** Requires a nightly build ≥ 6736 (published 2026-06-12). The driver refuses to start against older binaries.

### Added

- `lightpanda:binary:*` rake tasks now load automatically inside Rails apps (via a Railtie), and the "Lightpanda is too old" error suggests a require-the-gem one-liner instead of those rake tasks. The old hint was a dead end: the tasks weren't loaded in Rails apps at all, and even with the Railtie they only exist under `RAILS_ENV=test` when the gem sits in the `:test` Gemfile group. (Found beta-testing a private Rails suite.)
- `Driver#render` as an alias of `save_screenshot`. capybara-screenshot calls `driver.render(path)` for drivers it doesn't know, so every failing test in a capybara-screenshot suite logged "Screenshot could not be saved: undefined method 'render'" — once per failure.
- `Driver#headers=` / `#add_headers` / `#headers`, delegating to the existing `Network` support. Cuprite exposes header writers on the driver and real suites call them there (`page.driver.headers = …`).
- `Cookies#[]` as an alias of `#get` — the Ferrum/Cuprite spelling (`browser.cookies["session_id"]`).
- `Browser#console_logs` / `#clear_console_logs` — console messages captured since the last session reset, as `{type:, text:, timestamp:, args:}` hashes (driver-internal Turbo sentinels excluded, buffer capped at 1,000 entries). Suites that assert "no JS errors leaked" no longer need to wire a custom Ferrum-style logger: `page.driver.browser.console_logs.select { |m| m[:type] == "error" }`. Note that Lightpanda currently reports both `console.log` and `console.warn` as type `"info"` — filter on `text` when you need to distinguish them.

### Changed

- Modal assertions match dialogs by message text regardless of the alert/confirm/prompt type, like Selenium and Cuprite — `accept_alert` around a `data-confirm` delete button now works.
- Clicks dispatch the full pointer sequence (mousedown → mouseup → click). Widgets that open on mousedown — select2 v3 dropdowns, for example — now react to `click` / `select_from`.
- The driver no longer re-dispatches `readystatechange` itself. Lightpanda fires the event natively as of nightly 6736 (lightpanda-io/browser#2708), so the shim added in 0.7.0 became redundant and was removed. Behavior is unchanged for Turbo/Hotwire apps — `turbo:load` still fires on every visit, now from the browser's own event.

### Fixed

- A failed binary download that falls back to a stale cached binary now warns loudly on stderr (with the original error and a re-provision one-liner) instead of logging only under `LIGHTPANDA_DEBUG`. VCR-guarded suites hit this path silently — VCR's blocking error is a `StandardError`, unlike raw WebMock's — and the only visible symptom was a confusing "Lightpanda is too old" error much later.
- Turbo Streams over ActionCable now connect. Page-initiated WebSocket upgrades carry the document's `Origin` header as of nightly 6736 (lightpanda-io/browser#2710, guaranteed by the new minimum build), so ActionCable's request-forgery protection accepts the connection instead of rejecting it with `Request origin not allowed: nil`. `turbo-cable-stream-source` elements reach `[connected]` and `turbo_stream_for` broadcasts (solid_cable or any adapter) arrive in specs. If you had added `config.action_cable.disable_request_forgery_protection = true` to your test environment to work around this, you can remove it.

## [0.7.0] - 2026-06-12

### Changed

- The driver now lets the OS pick a free port by default instead of always binding `9222`. Parallel test suites (`parallel_tests`, `parallel_rspec`) work with zero configuration — each worker gets its own ephemeral port instead of every worker fighting over `9222` and all but one dying with a startup timeout — and a Lightpanda you started by hand on `9222` no longer collides with the one the driver spawns. If you rely on a fixed port (external tooling attaching to the browser, for instance), pin it with `Capybara::Lightpanda.configure { |c| c.port = 9222 }`.

### Fixed

- Turbo's `turbo:load` now fires on every visit. Lightpanda advances `document.readyState` and fires `DOMContentLoaded`/`load` correctly, but never dispatched `readystatechange` — the single event Turbo's page observer waits on — so on Turbo Drive pages `turbo:load` never ran, and any Stimulus controller or initializer hanging off it stayed dormant. The driver now emits `readystatechange` itself, so Hotwire apps behave the way they do in a real browser. (Caught by a beta tester running real Turbo 8.0.23.)

## [0.6.0] - 2026-06-11

> **Update Lightpanda before upgrading.** Requires a nightly build ≥ 6699 (published 2026-06-11). The driver refuses to start against older binaries.

### Added

- File upload through Capybara's standard `attach_file` now works end to end. `attach_file("Avatar", "/path/to/photo.png")` populates the `<input type=file>` and fires `change`, and — the piece that was missing before — the file's bytes are submitted with the form as proper multipart data (filename, `Content-Type`, content). So uploads the server actually receives (avatar pickers, CSV/import forms, ActiveStorage attachments) can be driven and asserted, not just the client-side `change` handler. File paths are read on the machine running Lightpanda.
- Drag-and-drop file and data upload through Capybara's standard `Element#drop`. `find("#dropzone").drop("/path/to/report.pdf")` reads the file and rebuilds it as a `File` inside the page; `find("#dropzone").drop("text/plain" => "hello")` drops typed string data. The driver builds a `DataTransfer` and fires `dragenter` → `dragover` → `drop`, so HTML5 dropzones (React Dropzone, Uppy, ActiveStorage direct-upload) receive the payload through `event.dataTransfer.files` / `.items`. This is drag-and-drop *upload*, not element-to-element `drag_to`, which still needs the layout geometry Lightpanda doesn't have.

## [0.5.0] - 2026-05-22

> **Update Lightpanda before upgrading.** Requires a nightly build ≥ 6353 (published 2026-05-21). The driver refuses to start against older binaries.

### Changed

- External `<link rel="stylesheet">` CSS is now fetched and applied by default. Responsive variants gated by an external stylesheet — a desktop-vs-mobile CTA defined in your app's compiled CSS bundle, say — now resolve to the single variant matching the fixed 1920×1080 viewport, so finding or clicking them no longer raises `Capybara::Ambiguous`. Specs that previously had to fall back to cuprite or Selenium for externally-loaded responsive CSS now run on lightpanda. The cost is one extra synchronous CSS fetch per `<link>` while the page loads.

### Fixed

- Suites no longer hang at exit. After the last test, the browser process could absorb the shutdown signal and keep the run blocked for minutes (much longer on CI) before being force-killed. The gem now closes the CDP connection before signaling the process and escalates to a hard kill if it doesn't exit promptly, so the process always dies fast and leaves no orphaned `lightpanda` behind.
- Elements toggled via the `[hidden]` attribute now respect an explicit `display` set by your app's CSS, the way a real browser does. This clears the `Capybara::ElementNotFound` and visibility failures that hit dropdowns and disclosure widgets built with Stimulus or Alpine.
- When your installed Lightpanda binary is too old, the update hint now matches where that binary actually lives — a `PATH` install, the gem's download cache, or a Homebrew install each get the right command instead of a generic one. Especially handy this release, since the raised floor means an outdated binary will refuse to start.

## [0.4.1] - 2026-05-19

### Fixed

- The gem now picks up a pre-installed `lightpanda` from `PATH` (e.g. `brew install lightpanda-io/lightpanda/lightpanda` or a manual `curl` install) instead of always re-downloading the nightly binary into `~/.cache/lightpanda/`. Test suites that block outbound HTTP via VCR/WebMock no longer crash on the surprise GET to `github.com` the first time the driver starts. Auto-download still kicks in if no `lightpanda` is on `PATH` and the gem cache is empty/stale, so default setups are unaffected.

## [0.4.0] - 2026-05-17

> **Update Lightpanda before upgrading.** Requires a nightly build ≥ 6269 (published 2026-05-16 or later). The driver refuses to start against older binaries.

### Added

- `Driver#status_code` and `Driver#response_headers` — read the HTTP status code and response headers from the most recent document navigation. Lookups on `response_headers` are case-insensitive (`response_headers["Content-Type"]` works against any header casing). Caveat: calling `driver.network.disable` also disables the navigation-response handler — they share a CDP toggle.
- `Driver#with_lightpanda_browser { |browser| … }` and `element.with_lightpanda_node { |node| … }` — escape hatches for tests that need raw access to Lightpanda's CDP client and `LP.*` extensions. Mixed-driver setups are safe: the element helper no-ops against non-Lightpanda elements.
- Shifted-symbol keyboard input — `send_keys([:shift, "1"])` now produces `"!"`, `[:shift, "2"]` produces `"@"`, etc., matching a US keyboard layout. Letters fall through to their existing upcase path unchanged.
- `LIGHTPANDA_EXTRA_ARGS` env var — whitespace-split tokens get appended to the spawned `lightpanda serve` command line, so you can experiment with opt-in upstream flags (e.g. `LIGHTPANDA_EXTRA_ARGS="--log_format pretty"`) without forking the gem.
- `Binary.configure { |b| b.required_version = "…"; b.cache_time = …; b.install_dir = "…"; b.proxy_addr = … }`, plus `Binary.update`, `Binary.remove`, `Binary.current_version`, `Binary.install_path` — explicit, scriptable binary management. Pair with the new `rake lightpanda:binary:{version, update[version], remove}` tasks if you want to download the binary once before parallel workers start.

### Changed

- Inline `<style> @media` rules and `window.matchMedia(q).matches` now evaluate against the fixed 1920×1080 viewport, so visibility checks on mobile-vs-desktop CTAs gated by **inline** `@media` queries no longer surface both variants. External `<link rel="stylesheet">` responsive CSS is still out of scope (browser limitation — see README).
- `network.headers = { … }`, `network.add_headers(…)`, and `network.clear_headers` now enable the Network domain on first call. No need to flip `network.enable` separately.

### Fixed

- A WebSocket-level error (bad frame, oversized message) no longer tears down the Ruby process. Pending CDP commands now fail immediately on disconnect instead of blocking for the full 30 s timeout, so teardown after a browser crash no longer freezes the suite.
- `Cookies#load` now restores the `SameSite` attribute. Auth-cookie flows that rely on `SameSite=Strict` / `Lax` survive a YAML round-trip through `cookies.store` / `cookies.load`.
- Stale (detached) element references now raise `ObsoleteNode` from every node operation, not just `text` / `all_text` / `visible_text`. Capybara's automatic-reload re-runs the original query instead of silently reading stale data.
- A browser crash followed by reconnect now wipes session state (modal subscriptions, frame stack). Subsequent tests no longer see "no dialog fired" or stale iframe handles.
- `save_screenshot` from Rails' `before_teardown` after a failed system test no longer masks the original failure with a "browser already gone" stack trace.
- `find_modal` of the wrong type now reports the message of whatever other dialog actually fired — so an `alert` firing where the test expected a `confirm` shows up clearly in the failure message.
- A `find(...)` immediately after a click that triggers navigation no longer raises `NoExecutionContextError`.
- A broken or permission-denied `lsof` now surfaces as a `BinaryError` pointing at the underlying problem instead of silently failing port reclamation.
- `session.scroll_to(node)` no longer raises `NotImplementedError`. Lightpanda still has no rendering so the call does nothing, but callers who didn't care about the result no longer crash.
- `network.traffic` reads (used by `wait_for_network_idle`) are now thread-safe — no more inconsistent counts when the CDP message thread is busy.
- Several internal browser-side handle leaks plugged — long shared-spec sessions no longer accumulate orphaned object references.

### Removed

- The last JavaScript polyfill bundle (form-IDL accessors like `form.enctype` and submitter `formAction` / `formMethod`) is gone — Lightpanda implements these natively now. No code change required on your end.
- The iframe-context retry workaround and the `HTMLDialogElement.show` / `showModal` / `close` polyfill — both implemented natively upstream. No code change required.

### Internal

- `rake spec:shared:parallel` — the Capybara shared-spec battery now runs in parallel across N worker processes (~3.7× at 4 workers, ~6.6× at 8). Default worker count is `Etc.nprocessors / 2`; override with `RSPEC_WORKERS=N`.

## [0.3.0] - 2026-05-12

> **Update Lightpanda before upgrading.** Requires a nightly build ≥ 6109 (published 2026-05-12). The driver refuses to start against older binaries.

### Fixed

- Iframe tests no longer crash with `NoExecutionContextError` when the page inside the iframe navigates. `switch_to_frame` and `within_frame` now re-resolve the iframe element on a stale-handle error and retry once, so multi-step flows inside an `<iframe>` (logins, embedded checkouts, OAuth dialogs) stay stable across child-frame navigations.
- Clicking a submit button no longer fires `submit` twice. On Turbo Drive pages this previously produced duplicate `turbo:submit-start` events and could abort the real fetch mid-flight.

### Removed

- The gem no longer ships its own XPath engine — Lightpanda evaluates XPath natively now, including the full XPath 1.0 selector surface. `find(:xpath, …)`, Capybara's automatic XPath fallback, and any custom XPath finders all keep working unchanged; the same behavior, with ~750 fewer lines injected per test process.
- The gem's JavaScript shim for `back` / `forward` is gone. Navigation history now routes through Lightpanda directly, which is more reliable across navigation crashes.

## [0.2.2] - 2026-05-06

> **Update Lightpanda before upgrading.** Requires a nightly build ≥ 6065 (published 2026-05-06). The driver refuses to start against older binaries.

### Fixed

- Turbo Drive `<form>` submissions now intercept correctly. Forms inside a
  Hotwire / Turbo Drive page no longer crash on submit, and Turbo's `submit`
  interceptors fire as they should — `click_button`, `find('form').submit`,
  and Enter-key implicit submission all complete end-to-end.
- `evaluate_script` and `execute_script` calls with top-level `const` / `let`
  no longer collide across calls. Consecutive scripts that each declare the
  same identifier used to fail with `Identifier 'foo' has already been
  declared`; they're now isolated. `execute_script` also now raises on
  JavaScript errors instead of silently swallowing them.
- Same-document fragment-only `<a href="#…">` clicks update the URL hash
  instead of triggering a real navigation. Tests that drive DOM updates from
  an anchor click no longer lose pending `setTimeout` callbacks or have form
  values cleared from under them.
- `body` returns an empty string rather than crashing during the brief window
  after `reset_session!` when the new session has a target but no document yet.
- Stale element references during cross-document navigation now resolve to
  `nil` internally instead of bubbling a browser error up to your test,
  letting Capybara's automatic-reload pick a fresh element.

### Internal

- One internal polyfill removed: Lightpanda now matches the spec when a DOM
  event listener throws (a throwing listener no longer halts the rest of the
  bubble walk), so the gem doesn't need to compensate. No code change required
  on your end.

## [0.2.1] - 2026-05-05

### Fixed

- Turbo Frame links now correctly swap the frame instead of falling through to a full-page navigation. Affects any test that clicks a link or submits a form inside a `<turbo-frame>`.
- Internal driver errors (`NoMethodError`, `NameError`, `Errno::*`) inside `extract_node_object_ids` and `page_ready?` are no longer swallowed and silently downgraded to `[]` / `false` — they surface as real exceptions so bugs are visible.

### Internal

- Local test suite migrated from RSpec to Minitest::Spec. The Capybara shared-spec battery (`spec/features/session_spec.rb`) still runs on RSpec.

## [0.2.0] - 2026-05-04

Reliability and feature polish as Lightpanda matured. **Update Lightpanda before upgrading**: this release requires a current nightly (the gem will tell you if yours is too old).

### Added

- `Driver#wait_for_network_idle(timeout:, connections:)` — wait until in-flight HTTP requests drop to a threshold. Useful for SPAs and pages with deferred XHR.
- `handshake_timeout` driver option — cap how long the gem waits for the browser process to come up, separate from per-command timeouts.
- `Cookies` is now `Enumerable` — `cookies.find`, `cookies.select`, etc. work directly.
- `set_cookie` now infers the domain from the current URL (or `Capybara.app_host`) when you don't pass one.

### Changed

- `accept_modal(:confirm)` and `accept_modal(:prompt)` now actually drive the JS return value. Previously they only captured the dialog message; the page-side `confirm()` / `prompt()` always saw the dismiss outcome.
- `prompt` dialogs now respect the `defaultText` argument when you call `accept_modal(:prompt)` without `with:`.
- Form interactions are noticeably more reliable on Turbo Drive pages, redirects, and JS-heavy SPAs — many subtle navigation/form-submit edge cases are now handled natively.
- All transient CDP errors inherit from `BrowserError`. A single `rescue Capybara::Lightpanda::BrowserError` catches the lot.

### Fixed

- Capybara's `node #send_keys should generate key events`, `#has_field with valid`, `#fill_in` with range/date/time inputs, `#refresh reposts`, `attach_file` (most cases), `accept_confirm`, label clicks, image-button submits, and `<summary>` clicks all pass against the new nightly floor.
- A subscription leak in `Page.loadEventFired` after navigation could slowly accumulate listeners on long-running suites.
- `visibleText` no longer inserts a stray newline between adjacent empty block elements.
- A clearer error message when `lsof` isn't installed and the gem can't reclaim a stuck port.

### Removed

- Most of the gem's JS polyfills — Lightpanda implements these natively now: the `#id` selector rewriter, the form-submission fetch+swap, the label/image-button/summary click handlers, and large parts of the visibility/disabled-state polyfills. No code change required on your end; tests should just pass.

### Internal

- 91-case XPath 1.0 conformance battery (replaced ad-hoc specs).
- README redesign.

## [0.1.0] - 2026-04-27

Initial release. Capybara driver for the [Lightpanda](https://github.com/lightpanda-io/browser) headless browser.

### Driver

- Capybara driver registered as `:lightpanda`
- Auto-downloads the Lightpanda binary on first use; binary version exposed via `Browser#binary_version`
- Reliable navigation: `Page.loadEventFired` + `document.readyState` polling fallback
- Crash recovery: detects WebSocket disconnects on heavy SPAs and reconnects transparently

### CDP client (no external browser-client gem)

- WebSocket transport, command dispatch, process management — all in-gem
- `Capybara::Lightpanda::Utils::Event` (iteration-counted `Concurrent::Event` wrapper, Ferrum-style)

### Nodes

- Identity via CDP remote object IDs (`Runtime.callFunctionOn`)
- `Node#[]` resolves URLs for `src`/`href`/`action` and returns live property values for boolean attributes
- `Node#rect`, `Node#obscured?`, `Node#shadow_root`, `Node#moving?`, `Node#wait_for_stop_moving`
- Whitespace-normalized `Node#text` / `#all_text` (works around Lightpanda's `textContent` divergence from Chrome)

### JavaScript polyfills (auto-injected via `Page.addScriptToEvaluateOnNewDocument`)

- XPath 1.0 evaluator (`document.evaluate` + `XPathResult` shim — Lightpanda doesn't implement XPath natively)
- `#id` selector rewriter for `querySelector{,All}` (Turbo Drive snapshot+swap workaround)
- `requestSubmit` polyfill
- Turbo activity tracking sentinels for event-driven `wait_for_turbo` / `wait_for_idle`
- `fetch()` + body-swap submit pipeline (works around Lightpanda's no-op `form.submit()`)

### Cookies

- Typed `Cookie` wrapper (Ferrum-style: `name`, `value`, `domain`, `httponly?`, `secure?`, `same_site`, `expires`)
- `Cookies#store` / `Cookies#load` — YAML round-trip
- Cross-origin `Cookies#clear` sweep via `visited_origins` tracking (works around `Network.clearBrowserCookies` returning `InvalidParams` on current Lightpanda nightly)

### Frames & modals

- Frame switching via `contentDocument` scoping; XPath polyfill inherited
- Frame metadata view populated from CDP frame events (`Frame#parent_id`, etc.)
- Modal capture via `Page.javascriptDialogOpening`. `accept_modal(:alert)` and `dismiss_modal(:confirm|:prompt)` work; `accept_modal(:confirm|:prompt)` cannot override Lightpanda's auto-dismiss

### Tested against

- Capybara `>= 3.0, < 5` — runs Capybara's shared spec suite
- Ruby 3.3 and 4.0
- Lightpanda nightly (verified against `1.0.0-nightly.5812+b3257754`, 2026-04-26)
