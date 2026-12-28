---
paths: ["lib/capybara/lightpanda/**", "test/compatibility/**"]
---

# Ruby CDP Peer Gems

Current design comparisons maintained by sync-upstream. Paths on the gem side are relative to `lib/capybara/lightpanda/`; peer paths are relative to `lib/`. Use symbol names rather than drifting line numbers.

## Ferrum

https://github.com/rubycdp/ferrum — reviewed 2026-12-28. Release v1.0.0 (`53a8d7e25a`), main `87c767131a`. Neither unreleased fix applies here: #775 stops same-document navigations from resetting node ids, and our handles are objectId-only; #774 restores frames when attaching to a loaded popup, and we never attach to one. We retain the removed `extensions:`/add_extension, network.clear and browser.reset aliases for older suites. Open PRs: motion sampling (#773), WebSocket URLs and read size (#777), and the screenshot clip on a scrolled page (#778), which doesn't apply because we send no default clip.

Ferrum 0.22 audit: `downloads.rb#allow_downloads` re-arms download settings after context reset (#753), `browser.rb#quit` tears down in `ensure` without `Browser.close` (#754), and default-context wait is bounded while frame calls fail immediately when the context is gone (#758). Handle release and stale-node mapping are covered below.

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
- `ferrum/utils/attempt.rb` ↔ `utils/attempt.rb`. Ferrum sets 6 × 0.1 s in frame/runtime. Our context wait uses 3 event-driven tries and our TCP connect retries a refusal up to 10 attempts, 0.1 s apart.
- `ferrum/errors.rb` ↔ `errors.rb`: CDP error hierarchy, response/code/data and JavaScript stack formatting; compat-only classes remain valid rescue constants.
- Ferrum callback dispatch ↔ `client/subscriber.rb#dispatch`: per-callback rescue prevents one handler from blocking others.
- Ferrum #730 newline as Enter ↔ `keyboard.rb#char_definition`: a typed `"\n"` is the Enter key, so `send_keys("query\n")` runs Enter handlers and submits the form, as with chromedriver.
- `ferrum/frame/runtime.rb` ↔ `browser/runtime.rb`: evaluate awaits promises, execute discards values, evaluate_async supplies Capybara's callback. Ferrum's named-argument API differs; keep Capybara positional arguments here.
- `ferrum/downloads.rb` ↔ `downloads.rb`, `download.rb`. The block form sets the baseline before yielding because click can beat downloadWillBegin. Download is a String path with metadata, computed from the guid for allowAndName or the suggested name otherwise. Only allow modes require save_path. Keep downloads.wait for older suites.
- Ferrum #757 release returned objects ↔ `browser/runtime.rb#unwrap_call_result`/`#serialize_remote_object`/`#serialize_remote_array`, `#execute`: every non-node result handle is released, including the completion value `execute` discards (`execute_script_release_test.rb`).
- Ferrum Process::Output ↔ `process.rb#output`, `browser/navigation.rb#crash_output`: retain bounded startup/runtime output for crash diagnosis.
- Ferrum WebSocket#force_close ↔ `client/web_socket.rb#close_socket`: release the socket even when the connection is already dead.
- Ferrum bounded write ↔ `client/web_socket.rb#write`: nonblocking send with a no-progress timeout; a stalled browser must not freeze caller and close under the driver mutex.
- `ferrum/cookies.rb#set` (≤ 0.20) ↔ `cookies.rb#set`: return the browser's success verdict rather than claiming every cookie was accepted. Ferrum 0.21 returns nil and raises on a refusal (`Storage.setCookies`); ours keeps the verdict, so a caller testing truthiness still works.
- Ferrum CyclicObject ↔ `browser/runtime.rb#serialize_remote_object`: ours replaces the whole refused value; Ferrum's deep serializer can preserve everything but the back-reference.
- Ferrum lone-surrogate recovery ↔ `client/web_socket.rb#parse_message`: replace unpaired UTF-16 escapes with U+FFFD only after JSON parse failure, so the response is delivered rather than lost.
- Ferrum cross-world error mapping ↔ `client.rb#handle_error`: stale argument handles map to NodeNotFoundError, allowing Capybara reload.
- Ferrum #723 connect bounds ↔ `client/web_socket.rb#connect_with_retry`, `#connect`: the TCP connect shares `handshake_timeout` (an unreachable `ws_url` host no longer waits out the OS timeout), and a connect that fails before the reader starts closes its socket.
- Ferrum #738/#740 ↔ `client/web_socket.rb#close`, `client.rb#close`, `browser.rb#quit`, `process.rb#stop`. Nested ensures release pending calls, stop the process and reset state even if interrupted during the SIGTERM grace.
- Ferrum #739 ↔ `client/web_socket.rb#dead_error`. Both ends cap messages at 100 MiB. Record the reader error or remote 1009 before waking waiters so later calls retain the close reason.
- Ferrum #756 `init_scripts:`/`add_init_script` (Cuprite #404) ↔ `options.rb#init_scripts=`, `browser.rb#register_init_scripts`/`#add_init_script`: registered after the `_lightpanda` bundle on every page (reset included), `extensions:` accepted and run first, files read before the spawn; not evaluated into about:blank, as in Chrome.

### Transport constraints

- Ferrum [#776](https://github.com/rubycdp/ferrum/issues/776) (open) ↔ `client/subscriber.rb`: a callback that waits for a reply while setting up a worker stalls every later event and leaves a stale context. We never auto-attach workers.
- Ferrum [#777](https://github.com/rubycdp/ferrum/pull/777) (open) ↔ `client/web_socket.rb#connect`: String and IPv6 URLs already work here, because we parse the URL and connect to `uri.hostname`. Its larger reads are an outstanding candidate below.
- `browser.rb#subscribe_to_execution_context`: the newest default id replaces the old one per frame. A late destroy removes only the matching pair. Replaying create 1, create 2, isolated 3, destroy 1 retained 2.
- `client.rb#next_command_id` locks ids; WebSocket text/close/parse share @driver_mutex. The handshake parse precedes the reader thread. This avoids the two races described by Ferrum #602.
- JRuby audit (2026-10-26): script/audit_websocket.rb passed an idle reader plus 100 messages from four senders with pings on MRI 4.0.9/JRuby 10.1.2.0 + websocket-driver 0.8.1. Removing the reader-readiness guard hung past 15 s. Ferrum #680's merged writer queue is not a reason to remove that guard; this is a bounded probe, not universal JRuby safety.
- `client.rb#command`'s `timeout` is one deadline for lock wait, write and response. A frame still queued behind `@driver_mutex` at the deadline raises TimeoutError and keeps the connection; a frame cut off mid-write raises DeadBrowserError and closes it (a partial frame can't be reused); a response that landed during the send is still returned. Close/pong frames keep the no-progress `options.timeout`.
- `client.rb#observe_async_command`: navigation arms its handlers before `Page.navigate` is sent and never blocks on the reply, so a late reply can't delay the page or answer the next visit. `command(on_success:)` applies its state change on the message thread before the caller wakes or the next event dispatches; the callback must not issue CDP commands.

### Outstanding adoption candidates

- **[tiny]** Ferrum #777 (open) `READ_CHUNK_SIZE` ↔ `client/web_socket.rb#start_reader_thread`: we read 4 KB at a time. On 1.0.11, 64 KB reads cut a 5 MB `evaluate` result from about 9 ms to 6–7 ms (macOS arm64, 2026-12-28). Small replies showed no clear change.
- **[medium]** `ferrum/network.rb#offline=` ↔ `network.rb`. From Lightpanda #5105 (13205), Network.emulateNetworkConditions can switch offline. Gate at 13205 / 1.0.10. On 1.0.10 and 13427 duplicate offline commands fired one event, fetch failed offline and succeeded online, and reset restored connectivity. Both older supported releases rejected offline mode. Keep throttling unsupported.
- **[medium]** Ferrum Frame lifecycle events ↔ Network idle/Turbo tracking: Lightpanda exposes lifecycle events and, from 11698, `LP.waitUntil` with a `settled` state, but adopt another signal only after a real-app failure demonstrates a gap.

### Diverged on purpose

- `ferrum/frame/runtime.rb` ↔ `browser/runtime.rb`: no Chrome deep serialization in Lightpanda; use node/array handles and plain-object returnByValue. Node identity stays objectId-only, avoiding peer frontend-nodeId invalidation bugs.
- Ferrum #755 single-call evaluate + `ExecutionContextDestroyedError`/`ForeignObjectError` ↔ `browser/runtime.rb#serialize_remote_object`, `client.rb#handle_error`: without deep serialization an object result takes a second call, so a script that navigates then returns an object can raise NoExecutionContextError. Errors stay mapped by message (destroyed context → NoExecutionContextError, cross-world → NodeNotFoundError), both in `driver.rb#invalid_element_errors`, the outcome of Cuprite #403.
- Ferrum isolated worlds ↔ `_lightpanda` page-world bundle: frame node handles and Lightpanda's top-context callFunctionOn require the existing page-world/frame-eval paths.
- Ferrum console ↔ `browser/console.rb`: page_errors is separate from console_logs; combining Runtime.exceptionThrown/Log with console messages breaks suites asserting a clean console. Console stackTrace is browser-blocked.
- `ferrum/mouse.rb` ↔ `mouse.rb` (`move`/`down`/`up` only, trusted `Input.dispatchMouseEvent`), `node.rb#click`: approximate geometry does not justify coordinate clicks or `wheel`. Synthetic CLICK_JS events drive anchor navigation; do not assume native click-in-progress behavior applies.
- Ferrum NodeMovingError ↔ `node.rb#wait_for_stop_moving`: proceed after bounded polls; without real animation/layout, persistent rect changes are script mutation rather than a reason to fail.
- Ferrum [#773](https://github.com/rubycdp/ferrum/pull/773) (open) two-frame sampling ↔ `node.rb#MOVING_WAIT_DELAY` (50 ms): page animation frames last 17 ms from Lightpanda #5347 (13654), so reads 10 ms apart matched mid-animation. Ferrum's frames start a fresh rAF chain, which Lightpanda runs faster than the page's own: 0 of 24 waits reached the end on 13659, against 24 of 24 with reads 20 ms or more apart (macOS arm64, 2026-12-24).
- Ferrum Frame ↔ `browser.rb#frame_stack`: iframe Nodes already provide the top/parent/element switching surface; a wrapper has no demonstrated consumer.
- Ferrum #672/#685 frame idling ↔ `browser.rb` navigation sniff: ours waits on the main frame, so the Chrome PDF/OOPIF child-detach wait defect does not transfer directly. No claim of child-frame idle parity.
- Ferrum #675 thrown values ↔ `browser/runtime.rb#raise_on_js_error!`: inspect exceptionDetails regardless of Error subtype; a returned Error is a value, not an exception.

## Cuprite

https://github.com/rubycdp/cuprite — reviewed 2026-12-28. Release v1.0 (`492f9864fe`), main `9e422a5ece` (documentation and docs CI only). No open PRs. Issue #409 (KeyError on a window kept across a reset) does not apply: we keep no window map. The Gemfile pins Cuprite 1.0 and the lockfile resolves Ferrum 1.0.0. Cuprite exposes a plain Ferrum browser and `driver.current_page`. URL lists and the unhandled-modal setter live on the driver (#406). Our driver accepts `raise_on_unhandled_modal:` at launch and lacks the URL lists and `current_page`.

Cuprite 0.21 audit: `CLICK_JS` checks attachment in the same call and skips hit testing (#360), `node.rb#fill_text_input` avoids refocusing after Enter submits (#382), and select values read `selectedOptions` across optgroups (#387).

### Adopted

- `capybara/cuprite/driver.rb#send_keys` ↔ `driver.rb#send_keys`: target the active element; node send_keys focuses without clicking.
- Peer `driver.rb#invalid_element_errors` ↔ `driver.rb`. Retry missing nodes, stale contexts, obsolete handles and `MouseEventFailed` (hover coordinates). `native_args` unwraps Capybara nodes.
- Peer Node#[] ↔ `node.rb#PROPERTY_OR_ATTRIBUTE_JS`: resolve URL attributes and live boolean properties.
- Peer all_text ↔ `node.rb#filter_text`: normalize controls, whitespace and NBSP for Capybara matching.
- Peer shadow_root/parents ↔ `node.rb`, `browser/finder.rb#parents_of`: Node wrappers, excluding ownerDocument from ancestors.
- Peer time inputs ↔ `node.rb#fill_input`: month %Y-%m and ISO week %G-W%V; calendar year is wrong around New Year.
- Peer default_domain ↔ `driver.rb#default_domain`: current host, app_host, then loopback; @started permits cookie setup before first visit.
- Peer trigger ↔ `node.rb#TRIGGER_JS`: constructor appropriate to mouse/focus/input; unknown custom names still dispatch a generic Event.
- Peer invalid selector mapping ↔ `browser/finder.rb`: LIGHTPANDA_INVALID_SELECTOR marker wraps CSS parse errors, since Lightpanda may throw generic Error rather than DOMException.
- Peer unhandled modal option ↔ `browser/modals.rb#check_unhandled_modal!`: accept and defer the error to the caller thread; LP pre-arm bookkeeping is single-shot.
- Peer `driver/window/modals.rb#find_modal` ↔ `browser/modals.rb#wait_for_modal_message`. A ConditionVariable wakes on arrival and retains unmatched dialogs for diagnostics. Disarm on timeout.
- Peer node attachment check ↔ `node.rb#wrap_with_attached_guard`: fold isConnected into the operation's own callFunctionOn, avoiding a check/use race and extra round-trip.
- Peer page extension setup ↔ `browser.rb#register_auto_scripts`: register for future documents AND evaluate into the initial blank page; the idempotency guard permits both.
- Peer HTML5 drag script ↔ `node.rb#HTML5_DRAG_JS`: drop only when accepted, otherwise dragleave; never both. Keep the port's corrected rect/key variables. A source that isn't HTML5-draggable takes `node.rb#pointer_drag_to` (trusted CDP mouse input), like the peer's Chrome mouse path.
- Peer registration ↔ `cuprite_driver.rb`. Reject unsupported endpoints, headed mode and unknown options before launch. A refused visit raises StatusError and blocked-traffic queries raise explicitly. See `CUPRITE_COMPATIBILITY.md` and `test/compatibility/cuprite_contract.rb`.
- Peer driver.rb#evaluate_async_script + Ferrum ScriptTimeoutError ↔ `driver.rb#evaluate_async_script`, `browser/runtime.rb#evaluate_async`: the Capybara session wait bounds the callback; a miss raises ScriptTimeoutError, transport and JavaScript errors keep their types.
- Peer click modifiers ↔ `node.rb#mouse_event_options`: Shift/Control/Alt/Meta reach mouse handlers.
- Peer `Node#set` Array guard (#389) ↔ `node.rb#set`: an Array for a field without `multiple` raises Selenium's ArgumentError instead of typing its inspect string; `multiple?` is read only for an Array.
- Peer `Node#set(clear:)` (#378, Selenium's `set_text`) ↔ `node.rb#write_text`: `:none` appends, an Array of keys is typed before the value, `:backspace` writes like nil (same end value), any other value raises; `rapid:` is accepted silently (we never type), other options warn. Pinned by `selenium_contract.rb`.
- Ferrum navigation and emulation ↔ `browser/navigation.rb`, `network.rb`, `downloads.rb`. Keep both 0.20 and 0.21 names. await_download returns a Download path. RequestHeaders resets Referer. Resend navigator defaults on emulate because builds before 13068 treat an empty UA literally.
- Ferrum #749/#759 ↔ `network.rb#clear_traffic` and `#clear_cache`. clear_traffic forgets the page response. Keep clear(:traffic) in cuprite_driver.rb to preserve status for older suites. traffic.clear mutates a copy.
- Cuprite [#410](https://github.com/rubycdp/cuprite/issues/410) (open bug, no peer fix yet) ↔ `node.rb#focus_for_typing`, `javascripts/turbo.js`. Turbo gives focus back to the previously active element one frame after a stream render, and a key sent in between went to the other field. `send_keys`, and `set` on a field with `minlength` or `maxlength`, now wait for that frame before they take focus. Focus is not corrected between keys, so one-digit code fields still work (`turbo_focus_test.rb`). A plain `set` was immune because SET_VALUE_JS writes in one call.

### Outstanding adoption candidates

- **[tiny]** Peer javascripts/index.js#setValue native HTMLInputElement setter ↔ node.rb#SET_VALUE_JS: bypass framework value interception only when a real-app regression motivates it.
- **[medium]** Cuprite `driver.rb` URL lists ↔ `options.rb` and `browser.rb`. Registration rejects both. Support mutually exclusive Regexp lists and an empty blocklist to unblock. Network.setBlockedURLs needs urlPatterns and explicit reset on versions before #5143 (13246). Allowlisting needs Fetch interception. Browser-wide Fetch from #5242 can pause popup requests too.

### Diverged on purpose

- Peer set types characters ↔ `node.rb#SET_VALUE_JS`: direct value plus input/change is faster and more robust here, with one synthetic keydown/keyup pair around it so keyup-bound filters run (beta feedback 2026-11-18); use send_keys for per-keystroke handlers.
- Peer `finder/hints.rb` ↔ `predicates.js#findHints`. Cache only immutable tag names because Capybara filters lazy results later. Cap text filtering at 512 candidates and keep 10 on a miss for diagnostics (finder-hints.md).
- Peer coordinate clicks ↔ `node.rb#CLICK_JS`: same constraint as Ferrum; clicks stay synthetic (no hit test), while drags use CDP mouse input.
- Peer iframe-offset obscuration ↔ `javascripts/predicates.js`: owning-document hit tests descend outer shadow roots first; feature-detect ShadowRoot.elementFromPoint and keep the older-browser host fallback.
- Peer visibility walker ↔ native checkVisibility: native handles stylesheet/UA cascade more accurately here. Opacity zero remains visible unless a real app requires an explicit check.
- Peer visibleText walker ↔ native innerText behind an isVisible gate: hidden innerText falls back to textContent, so keep the gate; fragments need visible-child concatenation.
- Peer JS bundle ↔ `javascripts/{turbo,navigation,predicates,attach}.js` + auto_scripts.rb: classic scripts linked into an idempotent IIFE, without module syntax/build tooling.
- Peer drop ↔ `node.rb#attach_drop_input`/DROP_JS: same disk-file transport, but ours attaches in the dropzone's document (iframe-safe) and fires dragenter/dragover/drop; preserve both differences.
- Peer XPath handling ↔ `browser/finder.rb#XPATH_FIND_FRAGMENT`: parse errors return [] so Capybara can retry without its empty exact-text hint; invalid XPath consequently matches nothing instead of raising InvalidSelector. capybara#2860 remains watched.
