# Ruby CDP Peer Gems

Current design comparisons maintained by sync-upstream. Paths on the gem side are relative to `lib/capybara/lightpanda/`; peer paths are relative to `lib/`. Use symbol names rather than drifting line numbers.

## Ferrum

https://github.com/rubycdp/ferrum — reviewed 2026-12-03; release v1.0.0 (2026-12-02, `53a8d7e25a`) = main. 1.0 is 0.22 without its deprecated names (#760: `:extensions`/`add_extension`, `network.clear`, `browser.reset`; ours keeps all three for older suites), on Ruby ≥ 3.3 (as ours) and with the dependency floors our gemspec shares (`websocket-driver` ≥ 0.9.1, `concurrent-ruby` ≥ 1.3.7, for advisories published 2026-12-01). No open PRs.

0.22 audited. Immune by design: per-context download behavior (#753: `downloads.rb#allow_downloads` sends `Browser.setDownloadBehavior` on the connection, one page per context, re-armed after reset), disconnect when close raises (#754: `browser.rb#quit` tears down in `ensure`s and never sends `Browser.close`), immediate NoExecutionContextError for a gone frame (#758: `with_default_context_wait` is bounded, `runtime.rb#call_in_frame` raises at once, a dead connection releases pending commands). Released result handles (#757) → Adopted, stale-node mapping (#755) → Diverged. N/A: #746 handle API, #747 viewport module, #752, `window_bounds`, `context`/`page.downloads`, detached-target callbacks (#750). The 0.22 names a migrating suite calls are under Cuprite.

### Adopted

- `ferrum/client.rb` ↔ `client.rb#start_message_thread`, `client/web_socket.rb#start_reader_thread`: connection death releases pending commands; transport exceptions must not abort the host process.
- `ferrum/node.rb#exists?` ↔ `node.rb#exists?`: attached-guard probe returns false only for obsolete/missing nodes or missing context; unrelated errors escape.
- `ferrum/utils/event.rb` ↔ `utils/event.rb`: reset iteration counters expose waits raced by a reset.
- `ferrum/cookies/{cookie.rb,../cookies.rb}` ↔ `cookies.rb`: typed/Enumerable cookies and YAML persistence; native `all` returns an Array, the opt-in Cuprite driver's `cuprite_cookies.rb#all` the name-keyed Hash. Ferrum 0.22 removed `cookies.all` (use `to_a`, which Enumerable answers here).
- `ferrum/node.rb#wait_for_stop_moving` ↔ `node.rb`: consecutive rect samples; our timeout behavior deliberately differs below.
- `ferrum/network.rb` ↔ `network.rb`: traffic, idle and headers; close redirectResponse hops and loadingFailed entries to avoid stranded pending requests. Only wait_for_idle! raises.
- `ferrum/network/exchange.rb` ↔ `network/exchange.rb`: Exchange/Response answer `request.url`, `response.status`, `finished?`, but subclass Hash so symbol-key traffic assertions keep working.
- `ferrum/headers.rb` ↔ `request_headers.rb`: get/set/add/clear; `add(permanent: false)` keeps a Referer off subrequests and sends it with `Page.navigate` only, as Ferrum 0.20 does; 0.21 replaced it with `go_to(referrer:)`, and both work here. Session reset clears overrides. Ferrum 0.22 sends a header `User-Agent`/`Accept-Language` with requests only (`network.emulate` moves `navigator`); ours still reaches `navigator`, and the shared contract uses `emulate` for it.
- Ferrum `Page#wait_for_reload` ↔ `browser/navigation.rb#wait_for_reload`: returns on a main-frame load, a same-document navigation or expiry, truthy either way.
- `ferrum/contexts.rb#reset` ↔ `browser.rb#reset`, `driver.rb#reset!`: context disposal isolates sessions; Network#reset must forget the disposed domain's enabled state. Failed reset discards the browser.
- `ferrum/utils/attempt.rb` ↔ `utils/attempt.rb`: bounded retry with the peer's 6 × 0.1 s defaults, which no caller uses: `browser.rb#with_default_context_wait` passes 3 tries with no sleep (it waits on executionContextCreated instead), `client/web_socket.rb#connect_with_retry` 10 × 0.1 s on a refused TCP connect.
- `ferrum/errors.rb` ↔ `errors.rb`: CDP error hierarchy, response/code/data and JavaScript stack formatting; compat-only classes remain valid rescue constants.
- Ferrum callback dispatch ↔ `client/subscriber.rb#dispatch`: per-callback rescue prevents one handler from blocking others.
- Ferrum #730 newline as Enter ↔ `keyboard.rb#char_definition`: a typed `"\n"` is the Enter key, so `send_keys("query\n")` runs Enter handlers and submits the form, as with chromedriver.
- `ferrum/frame/runtime.rb` ↔ `browser/runtime.rb`: evaluate awaits promises, execute discards values, evaluate_async supplies Capybara's callback. Ferrum's named-argument API differs; keep Capybara positional arguments here.
- `ferrum/downloads.rb` ↔ `downloads.rb`: browser-level events and blocking wait; ours needs begin-grace because click may return before downloadWillBegin is processed. The block form (`wait { click }`) records the baseline before yielding and gives the download the full timeout to start. Ferrum 0.22's `Download` objects (#751) ↔ `download.rb`: a String subclass that is the file's path (Lightpanda's events carry no `filePath`, so ours is computed), so native callers comparing paths keep working; `files` lists completed downloads only. Ferrum drops `downloads.wait`; ours keeps it. Its #753 `set_behavior` options are ours: `save_path` optional for `:deny`/`:default` and required (ArgumentError) for `:allow`/`:allow_and_name`; `:allow_and_name` (`allowAndName`, in the floor) records the file under its guid, where Lightpanda writes it.
- Ferrum #757 release returned objects ↔ `browser/runtime.rb#unwrap_call_result`/`#serialize_remote_object`/`#serialize_remote_array`, `#execute`: every non-node result handle is released, including the completion value `execute` discards (`execute_script_release_test.rb`).
- Ferrum Process::Output ↔ `process.rb#output`, `browser/navigation.rb#crash_output`: retain bounded startup/runtime output for crash diagnosis.
- Ferrum WebSocket#force_close ↔ `client/web_socket.rb#close_socket`: release the socket even when the connection is already dead.
- Ferrum bounded write ↔ `client/web_socket.rb#write`: nonblocking send with a no-progress timeout; a stalled browser must not freeze caller and close under the driver mutex.
- `ferrum/cookies.rb#set` (≤ 0.20) ↔ `cookies.rb#set`: return the browser's success verdict rather than claiming every cookie was accepted. Ferrum 0.21 returns nil and raises on a refusal (`Storage.setCookies`); ours keeps the verdict, so a caller testing truthiness still works.
- Ferrum CyclicObject ↔ `browser/runtime.rb#serialize_remote_object`: ours replaces the whole refused value; Ferrum's deep serializer can preserve everything but the back-reference.
- Ferrum lone-surrogate recovery ↔ `client/web_socket.rb#parse_message`: replace unpaired UTF-16 escapes with U+FFFD only after JSON parse failure, so the response is delivered rather than lost.
- Ferrum cross-world error mapping ↔ `client.rb#handle_error`: stale argument handles map to NodeNotFoundError, allowing Capybara reload.
- Ferrum #723 connect bounds ↔ `client/web_socket.rb#connect_with_retry`, `#connect`: the TCP connect shares `handshake_timeout` (an unreachable `ws_url` host no longer waits out the OS timeout), and a connect that fails before the reader starts closes its socket.
- Ferrum #738/#740 interrupted cleanup ↔ `client/web_socket.rb#close`, `client.rb#close`, `browser.rb#quit`, `process.rb#stop`/`.terminate`: thread kills, pending releases, the process stop (with its SIGKILL escalation) and the state reset run in `ensure`s, so an interrupt (`Timeout.timeout { quit }`, Ctrl-C) can't leave Lightpanda running or `@started` true. `quit` nests the state reset inside the stop's ensure, because the interrupt usually lands in the 3 s SIGTERM grace.
- Ferrum #739 receive-limit close reason ↔ `client/web_socket.rb` (`MAX_MESSAGE_SIZE`, `close_reason`, `dead_error`): the reader takes messages up to the same 100 MiB `process.rb#build_args` gives the browser, and a message over either side's cap raises DeadBrowserError naming it (our refusal from websocket-driver's `:error`, recorded before `mark_dead` wakes waiters; the browser's from its 1009 close frame), then and on every later call.
- Ferrum #756 `init_scripts:`/`add_init_script` (Cuprite #404) ↔ `options.rb#init_scripts=`, `browser.rb#register_init_scripts`/`#add_init_script`: registered after the `_lightpanda` bundle on every page (reset included), `extensions:` accepted and run first, files read before the spawn; not evaluated into about:blank, as in Chrome.

### Transport constraints

- `client.rb#next_command_id` locks ids; WebSocket text/close/parse share @driver_mutex. The handshake parse precedes the reader thread. This avoids the two races described by Ferrum #602.
- JRuby audit (2026-10-26): script/audit_websocket.rb passed an idle reader plus 100 messages from four senders with pings on MRI 4.0.9/JRuby 10.1.2.0 + websocket-driver 0.8.1. Removing the reader-readiness guard hung past 15 s. Ferrum #680's merged writer queue is not a reason to remove that guard; this is a bounded probe, not universal JRuby safety.
- `client.rb#command`'s `timeout` is one deadline for lock wait, write and response. A frame still queued behind `@driver_mutex` at the deadline raises TimeoutError and keeps the connection; a frame cut off mid-write raises DeadBrowserError and closes it (a partial frame can't be reused); a response that landed during the send is still returned. Close/pong frames keep the no-progress `options.timeout`.
- `client.rb#observe_async_command`: navigation arms its handlers before `Page.navigate` is sent and never blocks on the reply, so a late reply can't delay the page or answer the next visit. `command(on_success:)` applies its state change on the message thread before the caller wakes or the next event dispatches; the callback must not issue CDP commands.

### Outstanding adoption candidates

- **[medium]** Ferrum Frame lifecycle events ↔ Network idle/Turbo tracking: Lightpanda exposes lifecycle events and, from 11698, `LP.waitUntil` with a `settled` state, but adopt another signal only after a real-app failure demonstrates a gap.

### Diverged on purpose

- `ferrum/frame/runtime.rb` ↔ `browser/runtime.rb`: no Chrome deep serialization in Lightpanda; use node/array handles and plain-object returnByValue. Node identity stays objectId-only, avoiding peer frontend-nodeId invalidation bugs.
- Ferrum #755 single-call evaluate + `ExecutionContextDestroyedError`/`ForeignObjectError` ↔ `browser/runtime.rb#serialize_remote_object`, `client.rb#handle_error`: without deep serialization an object result takes a second call, so a script that navigates then returns an object can raise NoExecutionContextError. Errors stay mapped by message (destroyed context → NoExecutionContextError, cross-world → NodeNotFoundError), both in `driver.rb#invalid_element_errors`, the outcome of Cuprite #403.
- Ferrum isolated worlds ↔ `_lightpanda` page-world bundle: frame node handles and Lightpanda's top-context callFunctionOn require the existing page-world/frame-eval paths.
- Ferrum console ↔ `browser/console.rb`: page_errors is separate from console_logs; combining Runtime.exceptionThrown/Log with console messages breaks suites asserting a clean console. Console stackTrace is browser-blocked.
- `ferrum/mouse.rb` ↔ `mouse.rb` (`move`/`down`/`up` only, trusted `Input.dispatchMouseEvent`), `node.rb#click`: approximate geometry does not justify coordinate clicks or `wheel`. Synthetic CLICK_JS events drive anchor navigation; do not assume native click-in-progress behavior applies.
- Ferrum NodeMovingError ↔ `node.rb#wait_for_stop_moving`: proceed after bounded polls; without real animation/layout, persistent rect changes are script mutation rather than a reason to fail.
- Ferrum Frame ↔ `browser.rb#frame_stack`: iframe Nodes already provide the top/parent/element switching surface; a wrapper has no demonstrated consumer.
- Ferrum #672/#685 frame idling ↔ `browser.rb` navigation sniff: ours waits on the main frame, so the Chrome PDF/OOPIF child-detach wait defect does not transfer directly. No claim of child-frame idle parity.
- Ferrum #675 thrown values ↔ `browser/runtime.rb#raise_on_js_error!`: inspect exceptionDetails regardless of Error subtype; a returned Error is a value, not an exception.

## Cuprite

https://github.com/rubycdp/cuprite — reviewed 2026-12-03; release v1.0 (2026-12-02, `492f9864fe`) = main, requires Ferrum ~> 1.0 and Ruby ≥ 3.3. Since 0.22: plain Ferrum `driver.browser`, `driver.current_page` (ours has none), restart of a dead browser in `reset!`; 1.0 only removes `url_blocklist=`/`url_allowlist=`/`raise_on_unhandled_modal=` from `driver.browser` (#406, driver-only now; ours has only the `raise_on_unhandled_modal:` option). The `Gemfile` still pins the contract to Cuprite 0.22 / Ferrum 0.22.0; `cuprite_contract.rb` calls none of the names 1.0 removed (not run on 1.0). No open PRs.

0.21 audited, converging on ours or N/A. Immune by design: ObsoleteNode before a click hit test (#360: CLICK_JS's isConnected guard runs in its own callFunctionOn, which never hit-tests), refocusing after a `\n` submit (#382: `node.rb#fill_text_input` never refocuses), optgroup options in a multiple select's value (#387: value JS reads `selectedOptions`). Already ours: reset!/quit without a started browser, window url/title, `browser.html`, case-insensitive `response_headers`, `Node#style`, a navigation sniff after `trigger("click")` (`Browser::SNIFF_WINDOW`). The rest is N/A (dialog chains, several windows, coordinate clicks, Mozilla device UAs, awaited scroll). Real key typing is under Diverged `set`; the Ferrum 0.21 names under Adopted. 0.22: #402 N/A, #403 already ours (see Ferrum #755 under Diverged), #404/#405 → Adopted.

### Adopted

- `capybara/cuprite/driver.rb#send_keys` ↔ `driver.rb#send_keys`: target the active element; node send_keys focuses without clicking.
- Peer invalid_element_errors/native_args ↔ `driver.rb`: unwrap Capybara nodes and retry only missing-node/context/obsolete-node errors on this JS path.
- Peer Node#[] ↔ `node.rb#PROPERTY_OR_ATTRIBUTE_JS`: resolve URL attributes and live boolean properties.
- Peer all_text ↔ `node.rb#filter_text`: normalize controls, whitespace and NBSP for Capybara matching.
- Peer shadow_root/parents ↔ `node.rb`, `browser/finder.rb#parents_of`: Node wrappers, excluding ownerDocument from ancestors.
- Peer time inputs ↔ `node.rb#fill_input`: month %Y-%m and ISO week %G-W%V; calendar year is wrong around New Year.
- Peer default_domain ↔ `driver.rb#default_domain`: current host, app_host, then loopback; @started permits cookie setup before first visit.
- Peer trigger ↔ `node.rb#TRIGGER_JS`: constructor appropriate to mouse/focus/input; unknown custom names still dispatch a generic Event.
- Peer invalid selector mapping ↔ `browser/finder.rb`: LIGHTPANDA_INVALID_SELECTOR marker wraps CSS parse errors, since Lightpanda may throw generic Error rather than DOMException.
- Peer unhandled modal option ↔ `browser/modals.rb#check_unhandled_modal!`: accept and defer the error to the caller thread; LP pre-arm bookkeeping is single-shot.
- Peer `page/modals.rb#find_modal` on a `Thread::Queue` (#394) ↔ `browser/modals.rb#find_modal`/`#wait_for_modal_message`: the `Page.javascriptDialogOpening` handler broadcasts `@modal_arrived` and the waiter claims the dialog on arrival instead of on a 50 ms poll. A ConditionVariable over the existing array, not a Queue, keeps the text-mismatch skip (non-matching dialogs stay queued for the ModalNotFound diagnostic) and `disarm_modal` on timeout.
- Peer node attachment check ↔ `node.rb#wrap_with_attached_guard`: fold isConnected into the operation's own callFunctionOn, avoiding a check/use race and extra round-trip.
- Peer page extension setup ↔ `browser.rb#register_auto_scripts`: register for future documents AND evaluate into the initial blank page; the idempotency guard permits both.
- Peer HTML5 drag script ↔ `node.rb#HTML5_DRAG_JS`: drop only when accepted, otherwise dragleave; never both. Keep the port's corrected rect/key variables. A source that isn't HTML5-draggable takes `node.rb#pointer_drag_to` (trusted CDP mouse input), like the peer's Chrome mouse path.
- Peer registration and driver API ↔ `cuprite_driver.rb` (`Capybara::Lightpanda.register_cuprite_driver`): keeps the app's driver name, rejects before launch what Lightpanda can't honor (HTTP `url:`, non-`ws://` `ws_url`, headed mode, unknown options), and `visit` raises Ferrum's `StatusError` (ours without Ferrum) on a refused navigation. `network_traffic(:blocked)` raises rather than returning empty. Per-area boundaries: `CUPRITE_COMPATIBILITY.md`; shared examples: `test/compatibility/{cuprite,selenium}_contract.rb`.
- Peer driver.rb#evaluate_async_script + Ferrum ScriptTimeoutError ↔ `driver.rb#evaluate_async_script`, `browser/runtime.rb#evaluate_async`: the Capybara session wait bounds the callback; a miss raises ScriptTimeoutError, transport and JavaScript errors keep their types.
- Peer click modifiers ↔ `node.rb#mouse_event_options`: Shift/Control/Alt/Meta reach mouse handlers.
- Peer `Node#set` Array guard (#389) ↔ `node.rb#set`: an Array for a field without `multiple` raises Selenium's ArgumentError instead of typing its inspect string; `multiple?` is read only for an Array.
- Peer `Node#set(clear:)` (#378, Selenium's `set_text`) ↔ `node.rb#write_text`: `:none` appends, an Array of keys is typed before the value, `:backspace` writes like nil (same end value), any other value raises; `rapid:` is accepted silently (we never type), other options warn. Pinned by `selenium_contract.rb`.
- Ferrum 0.21 names (#716/#717, `5743cc85dc`, `4702d99a79`) as Cuprite 0.21's docs show them ↔ `browser/navigation.rb#go_to(referrer:)`/`#await_navigation(!)`/`#await_download(!)`, `network.rb#emulate`/`#wait_idle(!)`, `downloads.rb#await_download(!)`: a suite written for 0.21 runs unchanged; the 0.20 names stay. `await_download` returns a `Download` (also its path), not 0.21's hash; `emulate` resends the navigator defaults because Lightpanda keeps an empty userAgent literally; bang navigations and `wait_until` are not provided. Ferrum's go_to Referer-resend fix doesn't transfer: `RequestHeaders#set` already resets `@referrer`. Ferrum 0.22 deprecates `network.clear` (removed in 1.0) for `clear_traffic`/`clear_cache` (below), removes `downloads.wait` and `cookies.all`, and `await_download` returns a `Download` (adopted above).
- Ferrum 0.22 `network.clear_traffic`/`clear_cache` (#749/#759, Cuprite #405) ↔ `network.rb#clear_traffic`/`#clear_cache`: `clear_traffic` also forgets the page's response (`status` nil until the next navigation), as Ferrum 0.22 does; `clear(:traffic)` keeps it, as 0.21 did and `cuprite_contract.rb` asserts, and `cuprite_driver.rb#clear_network_traffic` stays on it. `traffic.clear` is a silent no-op here (`traffic` returns a copy).

### Outstanding adoption candidates

- **[tiny]** Peer javascripts/index.js#setValue native HTMLInputElement setter ↔ node.rb#SET_VALUE_JS: bypass framework value interception only when a real-app regression motivates it.
- **[medium]** Peer driver.rb `url_blocklist`/`url_allowlist` options (#361, legacy `url_blacklist`/`url_whitelist`) ↔ options.rb/browser.rb: the gem has neither, and `register_cuprite_driver` rejects them before launch. Lightpanda's `Network.setBlockedURLs` takes only `urlPatterns: [{urlPattern, block}]` and sets browser-wide state that context disposal keeps, so a blocklist must be cleared in `reset!`; an allowlist needs Fetch interception. Cuprite 0.21: string patterns raise ArgumentError (Regexp only, #375), both lists together raise ArgumentError, and an empty blocklist unblocks the current page (#393). Cuprite 1.0 keeps the setters on the driver only (#406).

### Diverged on purpose

- Peer set types characters ↔ `node.rb#SET_VALUE_JS`: direct value plus input/change is faster and more robust here, with one synthetic keydown/keyup pair around it so keyup-bound filters run (beta feedback 2026-11-18); use send_keys for per-keystroke handlers.
- Peer finder hints (#347, merged 2026-11-19: `finder/hints.rb` answers visibility, texts, styles and position in one evaluate and pins them as a snapshot, as Selenium does) ↔ `driver.rb`/`node.rb`/`predicates.js#findHints`: ours caches immutable tag names only and keeps mutable hints live, because Capybara filters a lazy Result after it returns; text filtering stops at 512 candidates and keeps the first 10 when none holds the text so Capybara keeps its failure message. Contract: `.agents/rules/finder-hints.md`.
- Peer coordinate clicks ↔ `node.rb#CLICK_JS`: same constraint as Ferrum; clicks stay synthetic (no hit test), while drags use CDP mouse input.
- Peer iframe-offset obscuration ↔ `javascripts/predicates.js`: owning-document hit tests descend outer shadow roots first; feature-detect ShadowRoot.elementFromPoint and keep the older-browser host fallback.
- Peer visibility walker ↔ native checkVisibility: native handles stylesheet/UA cascade more accurately here. Opacity zero remains visible unless a real app requires an explicit check.
- Peer visibleText walker ↔ native innerText behind an isVisible gate: hidden innerText falls back to textContent, so keep the gate; fragments need visible-child concatenation.
- Peer JS bundle ↔ `javascripts/{turbo,predicates,attach}.js` + auto_scripts.rb: classic scripts linked into an idempotent IIFE, without module syntax/build tooling.
- Peer drop ↔ `node.rb#attach_drop_input`/DROP_JS: same disk-file transport, but ours attaches in the dropzone's document (iframe-safe) and fires dragenter/dragover/drop; preserve both differences.
- Peer XPath handling ↔ `browser/finder.rb#XPATH_FIND_FRAGMENT`: parse errors return [] so Capybara can retry without its empty exact-text hint; invalid XPath consequently matches nothing instead of raising InvalidSelector. capybara#2860 remains watched.
