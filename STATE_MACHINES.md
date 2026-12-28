# State machines

Every stateful part of the driver, explicit (a `@status` symbol) or implicit (flags, events, buffers that only make sense together). For each one: its states, the invariants that must hold, and its transitions. **Violated** marks an invariant the code breaks today. **Defects** lists the invalid states or transitions the code could actually reach, with evidence and the issue that tracks them.

Paths are relative to `lib/capybara/lightpanda/`. Symbols are named instead of line numbers, so references don't go stale. Initial audit: 2026-11-08 at `104b3d0` against Lightpanda 1.0.3. Follow-up audit: 2026-11-08 against `68958c6`; D7 reproduced deterministically with the shipped JavaScript tracker and Turbo 8.0.23 event semantics.

Threads involved:

- **main**: the test, plus Capybara's server thread when a request handler calls back into the driver.
- **reader** (`WebSocket#start_reader_thread`): parses socket bytes into `@messages`.
- **dispatch** (`Client#start_message_thread`): resolves command replies and runs every `on(...)` callback. Every CDP event handler below runs here, never on main.
- **drain** (`Process#start_drain_thread`): copies the browser's stdout and stderr into `Process#output`.

## Contents

1. [Process](#1-process): spawned binary lifecycle
2. [WebSocket transport](#2-websocket-transport): `@status`
3. [Client command](#3-client-command): one CDP request
4. [Browser session](#4-browser-session): context, target, subscriptions, buffers
5. [Driver browser slot](#5-driver-browser-slot): respawn and reset
6. [Navigation tracking events](#6-navigation-tracking-events): context, navigation, document-ready
7. [`go_to` / `refresh`](#7-go_to--refresh-await_navigation): `await_navigation`
8. [`wait_for_idle`](#8-wait_for_idle-after-click--send_keys--submit--back--forward): after click, send_keys, submit, back, forward
9. [Turbo activity](#9-turbo-activity-javascriptsturbojs--turbo_event): `turbo.js` + `@turbo_event`
10. [Modal pre-arm](#10-modal-pre-arm-browsermodals)
11. [Network traffic entry](#11-network-traffic-entry-and-tracker): one request, plus tracker enablement
12. [Downloads](#12-downloads)
13. [Frame stack](#13-frame-stack-and-frame-scoped-nodes)
14. [Keyboard modifiers](#14-keyboard-modifiers-one-type-call)
15. [Retry helper and event generations](#15-retry-helper-and-event-generations)
16. [Defects](#defects): status and issues

---

## 1. Process

`process.rb`. Implicit states derived from `@pid`, the OS state of that pid, and `@ws_url`.

| State | `@pid` | OS | Meaning |
|---|---|---|---|
| Idle | nil | none | Never started, or stopped |
| Starting | set | running | Spawned, `wait_for_ready` scanning output for `READY_PATTERN` |
| Running | set | running | `@ws_url` known, drain thread started |
| Exited | set | zombie until reaped | Crashed or killed; nothing has called `waitpid` yet |

| From | Event | To | Code |
|---|---|---|---|
| Idle | `start` | Starting | `attempt_start` → `spawn_process`, `register_finalizer` |
| Starting | ready line | Running | `wait_for_ready` sets `@ws_url`, then `start_drain_thread` |
| Starting | "address in use" | Idle, then one retry | `stop` + `PortInUseError` → `kill_process_on_port` → `attempt_start` |
| Starting | `process_timeout` | Idle | `stop` + `ProcessTimeoutError` |
| Running | crash or signal | Exited | (external) |
| Running / Exited | `stop` | Idle | `terminate` (TERM, then KILL after `STOP_GRACE_SECONDS`, then reap; skipped once reaped), `disarm_finalizer`, `cleanup_pipes` |
| Exited | `alive?` | Exited (reaped) | `waitpid(WNOHANG)` returns the pid |
| any | GC finalizer | (process gone) | `weak_kill` → `terminate` |

Invariants:

- `alive?` is true only in Starting/Running. An Exited child must read as dead: `restart_process_if_dead` depends on it. `alive?` therefore reaps with `waitpid(WNOHANG)` instead of probing with `kill(0)` (D2, fixed).
- Exactly one finalizer per instance, aimed at the latest pid (`register_finalizer`), and none after `stop`. A reaped pid is never signalled again, because it may belong to another process by then (D2b, fixed).
- `stop` is safe in any state and on an already-reaped pid (`reap_within` treats `ECHILD` as reaped).
- An interrupt (`Timeout.timeout`, Ctrl-C, `Thread#raise`) during the SIGTERM grace still sends SIGKILL and reaps, and `stop` still disarms the finalizer and drops `@pid`: both run in `ensure`s (D8, fixed).

## 2. WebSocket transport

`client/web_socket.rb`. Explicit: `@status ∈ {:closed, :open, :closing, :error}`. `:closed` is both the initial (connecting) state and the final one.

| From | Event | To | Code / thread |
|---|---|---|---|
| `:closed` (initial) | handshake done | `:open` | `@driver.on(:open)` during `read_handshake_response` (main) |
| `:closed` (initial) | handshake EOF / timeout | (raise) | `DeadBrowserError` / `TimeoutError` from `connect` |
| `:closed` (initial) | TCP connect exceeds `handshake_timeout` | (raise) | `TimeoutError` from `connect_with_retry`; any failure before the reader starts closes the socket in `connect`'s `ensure` |
| `:open` | peer close frame | `:closed` | `on(:close)` → `mark_dead` (reader) |
| `:open` | protocol error | `:error` | `on(:error)` → `mark_dead(:error)` (reader) |
| `:open` | EOF / `ECONNRESET` / `EPIPE` | `:closed` | reader rescue → `mark_dead` |
| `:open` | unexpected reader error | `:error` | reader rescue → `mark_dead(:error)` |
| `:open` | write stalled past deadline | `:error` | `abandon_stalled_write` (caller thread) |
| `:open` | dispatch thread died | `:error` | `Client#start_message_thread` → `mark_dead(:error)` |
| `:open` / `:error` | `close` | `:closing` → `:closed` | `close` (main) |
| `:closed` | `close` | `:closed` | `close_socket` only |

Invariants:

- **Dead implies the queue is closed.** Every path into `:closed`/`:error` goes through `mark_dead`, which sets the status *before* closing `@messages`. A woken waiter therefore already sees `closed?`.
- `send_message` requires `:open`, and every frame write and parse holds `@driver_mutex`.
- `closed?` covers every state in which no reply can still arrive, `:closing` included (D6b, fixed).
- `close` always completes and releases the socket, even when writing the close frame fails: a stalled close frame is given up on, not raised (D6c, fixed). An interrupt during the reader join still kills the reader and closes the socket (D8, fixed). A message over `MAX_MESSAGE_SIZE` in either direction records `close_reason` before the connection is marked dead, so every DeadBrowserError raised afterwards names the limit (D9, fixed).

## 3. Client command

`client.rb#command`. One `Concurrent::IVar` in `@pendings[id]`.

| From | Event | To |
|---|---|---|
| — | `command` (sync) | Pending (registered **before** the send) |
| Pending | reply with `id` | Resolved → result, or `handle_error` raises |
| Pending | duplicate reply | Resolved (`try_set` ignores the duplicate) |
| Pending | deadline passes | TimedOut → `TimeoutError` |
| Pending | transport dies / `close` | Released (`nil`) → `DeadBrowserError` |
| any | `ensure` | removed from `@pendings` |

Invariants:

- One deadline covers lock wait, write and reply (`Utils::Wait.deadline`).
- Registering before sending means a reply can never beat its IVar. `mark_dead` sets the status before `fail_pending_commands` runs, so a command registered after the release still fails fast on `send_message`'s `:open` check.
- A `nil` reply means the connection is gone, and the error must say so (`DeadBrowserError`), during `close` too (D6b, fixed).

## 4. Browser session

`browser.rb`. Implicit state spread across `@started`, `@client`, `@process`, `@browser_context_id`, `@target_id`, `@session_id`, the subscriber list, and the flags `@page_events_enabled` and `@modal_handler_installed`.

| State | Holds |
|---|---|
| New | nothing (inside `initialize` before `start`) |
| Started | client open, context, target, session, every `create_page` subscription |
| Disposed | context/target/session nil, subscriptions cleared (inside `reset`, between dispose and create) |
| Quit | client nil, process nil, `@started` false, untracked |

| From | Event | To | Code |
|---|---|---|---|
| New | `start` ok | Started (tracked for `at_exit`) | `start` |
| New | `start` raises | Quit (nothing left running) | `start`'s `ensure` → `quit` |
| Started | `reset` | Disposed → Started | `dispose_browser_context`, `clear_subscriptions`, `clear_session_state`, `create_browser_context`, `create_page` |
| Started | crash mid-`go_to` | Started (new client and context) | `handle_navigation_crash` → `reconnect` |
| Started | `quit` | Quit | `quit` |
| Quit | `start` | Started | `start` (supported reuse, see `quit`'s comment) |

Invariants:

- Every `on(...)` subscription belongs to the current `@client`. `reset` clears them before `create_page` re-adds them, and `reconnect` gets them fresh with the new client.
- Per-session buffers (console, page errors, modal queue, frames, Network, Downloads) are wiped whenever the context is replaced (`clear_session_state`).
- `@page_events_enabled` mirrors whether `Page.enable` was sent **on the current connection**. `quit` does not reset it. Lightpanda 1.0.3 still delivers Page events on the reused connection (dialogs and navigations were observed after `quit` → `start`), so this has no visible effect. It is a latent risk: see L1.
- A Browser that failed to start leaves no process and no socket behind (D3, fixed).
- `quit` reaches Quit even when interrupted: `Client#close` kills its message thread and releases pending commands in an `ensure`, and `quit` stops the process and clears its state in nested `ensure`s, so an interrupt in the client close or in the SIGTERM grace skips neither. The interrupt still reaches the caller (D8, fixed).

## 5. Driver browser slot

`driver.rb`. `@browser ∈ {nil, alive Browser, dead Browser}`.

| From | Event | To | Code |
|---|---|---|---|
| nil | any call through `browser` | alive | `Browser.new` |
| alive | transport dies | dead | (detected lazily by `browser_alive?`) |
| dead | any call through `browser` | alive (new instance) | `browser` quits the dead one first |
| alive | `reset!` ok | alive | `Browser#reset` |
| alive | `reset!` raises a gem/IO error | nil | `quit` + nil |
| any | `quit` | nil | `Browser#quit` |

Invariants:

- At most one Lightpanda process per driver.
- A replaced browser is always quit, so its process is stopped (TERM, then KILL) and it is untracked (D3, fixed).

## 6. Navigation tracking events

`browser.rb`, `subscribe_to_execution_context` / `subscribe_to_navigation` / `subscribe_to_document_ready`. Three `Utils::Event`s, recreated by every `create_page`. *Set* means settled; `reset` bumps the iteration counter.

| Event | Reset by | Set by |
|---|---|---|
| `@default_context_event` | `Runtime.executionContextsCleared` | `executionContextCreated` with `isDefault` |
| `@navigation_event` | main-frame, cross-document `Page.frameStartedNavigating` | main frame's new default context, main-frame `frameStoppedLoading`, `loadingFailed` for the main Document request |
| `@document_ready_event` | same as navigation | main-frame `lifecycleEvent` (`DOMContentLoaded`, `load`), main-frame `frameStoppedLoading`, main Document `loadingFailed` |

Invariants:

- Each event starts set (an idle page has nothing to wait for).
- Same-document navigations and iframe navigations never reset `@navigation_event` (`main_frame_navigation_start?` checks `frameId == @target_id` and skips `same*` types).
- A refused or failed main navigation must still set both navigation events: `loadingFailed` keyed by `@navigation_request_id`.

## 7. `go_to` / `refresh` (`await_navigation`)

`browser/navigation.rb`.

```mermaid
stateDiagram-v2
  [*] --> Triggered: enable_page_events, subscribe main-frame frameStoppedLoading, send
  Triggered --> Loaded: main-frame frameStoppedLoading within min(2s, timeout)
  Triggered --> Loaded: go_to only, main-frame navigatedWithinDocument to the requested URL
  Triggered --> Loaded: main Document loadingFailed with net::ERR_ABORTED
  Triggered --> Polling: no load event
  Polling --> Loaded: readyState complete, or interactive after DOMContentLoaded, at a new URL
  Polling --> Loaded: client closed (crash)
  Polling --> Loaded: deadline (TimeoutError swallowed)
  Loaded --> CrashCheck: unsubscribe (ensure)
  CrashCheck --> [*]: client open
  CrashCheck --> Reconnect: client closed and not retried
  Reconnect --> Triggered: reconnect ok and time left (retried = true)
  Reconnect --> Dead: reconnect raised
  CrashCheck --> Dead: client closed and retried
  Dead --> [*]: DeadBrowserError + browser output
```

Invariants:

- One deadline for the whole navigation, so the worst case is 1× timeout.
- `interactive` alone is not loaded: from Lightpanda #4554 (11988) it starts before deferred and module scripts run. The poll reads DOMContentLoaded from the navigation timing entry (`domContentLoadedEventStart > 0`) and trusts `interactive` only when the page has no entry. Pinned by `test/features/visit_readiness_test.rb`.
- A `go_to` to another fragment of the current page is same-document from Lightpanda #5022 (13027, in 1.0.8): no `frameStoppedLoading` comes, so `Page.navigatedWithinDocument` for the requested URL also ends the wait. Any other URL does not, so a `pushState` on the old page can't end a cross-document visit early. Pinned by `test/features/visit_readiness_test.rb`.
- A 204 or 205 reply keeps the current document from Lightpanda #5455 (13773): neither a load nor a new URL comes, so the main Document request's `net::ERR_ABORTED` ends the wait, in Polling too. A replaced navigation fails with `Shutdown` instead and must not end it, because the replacement is still loading. Pinned by `test/features/visit_readiness_test.rb`.
- At most one reconnect per `go_to` (the `retried:` flag).
- `reconnect` restarts the process only when it is really gone. That needs `Process#alive?` to treat a zombie as dead (D2, fixed).
- A transport already dead **before** `go_to` raises `DeadBrowserError` from the send. This path is not recovered here: `Driver#browser` respawns on the next call.

The first user input in each main-frame navigation waits for the browser's load-caused work with `LP.waitUntil(settled)`. A short timer can start a fetch after the load event. The main-frame navigation iteration makes this wait apply once per document, including after refresh or a link navigation. Each new target starts at iteration zero. Reads do not consume the wait. Either the browser settles or the 250 ms budget (capped by the driver timeout) expires, then the input proceeds.

## 8. `wait_for_idle` (after click, send_keys, submit, back, forward)

`browser.rb#wait_for_idle`. Runs on main and reads iteration counters that the dispatch thread bumps.

| Phase | Exit when | Next |
|---|---|---|
| Sniff (≤ `SNIFF_WINDOW` = 50 ms) | navigation iteration grew | Navigating |
| Sniff | context iteration grew | Settle |
| Sniff | window elapsed, page requested a cross-document navigation (`_lightpanda.navigation.takeRequests() > 0`) | Grace |
| Sniff | window elapsed, no request | Settle |
| Grace (≤ `NAVIGATION_REQUEST_GRACE` = 1 s) | navigation iteration grew | Navigating |
| Grace | context iteration grew, or grace elapsed | Settle |
| Navigating | `@navigation_event` set (≤ timeout) | DocumentReady |
| DocumentReady | `@document_ready_event` set (≤ 2 s), else readyState polling | Settle |
| Settle | `@default_context_event` set, then `@turbo_event` set (each ≤ timeout) | ModalCheck |
| ModalCheck | `check_unhandled_modal!` | done |

Invariants:

- Only a navigation this action started is awaited (comparison against the prior iteration).
- Grace is entered at most once per call, and only when the page's `navigate` listener (`javascripts/navigation.js`, top frame, cross-document only) counted a request. Lightpanda started a requested navigation 60-125 ms after the click in ~1 of 3 runs of `click_navigation_wait_test.rb` (1.0.6, 2026-11-29); without Grace the click returned on the page being left. The count is read and reset in one evaluate; a request the page cancels (`preventDefault`) or intercepts (`intercept`) is taken back out of the count during the same dispatch, so it doesn't enter Grace; one that still never starts costs the 1 s bound, never the timeout.
- No phase can wait on a signal that will never come, or the action pays the full timeout every time. The Turbo phase depends on §9 settling (D1, fixed).

A delayed synthetic click retains a CDP reference to the release function
after dispatching the press. The release uses the original target and pointer
coordinates. If the target is detached or its document goes away, the release
is discarded. The driver frees the reference on exit. It snapshots the
navigation counters before pressing, so a navigation started during the hold
is included in the readiness wait.

## 9. Turbo activity (`javascripts/turbo.js` + `@turbo_event`)

JS side: a per-document counter `_pendingTurboOps`. It emits a `__lightpanda_turbo_busy` sentinel on 0 → 1 and `__lightpanda_turbo_idle` on 1 → 0. Ruby side: `@turbo_event` is reset on busy, and set on idle or on `executionContextsCleared`.

| Operation | Starts on | Ends on |
|---|---|---|
| fetch | `turbo:before-fetch-request` | the first of: `turbo:before-fetch-response` or `turbo:fetch-request-error` for its target, or `abort` on its `fetchOptions.signal` (once per fetch, via a token) |
| form submission | `turbo:submit-start` | `turbo:submit-end` |
| frame render | `turbo:before-frame-render` | `turbo:frame-render` |
| stream render | wrapped `render` is invoked (a canceled event never starts work) | returns, throws, or settles; only decrements its own generation |
| (reset) | `turbo:load` | counter := 0, open fetch tokens dropped, idle re-signalled |

Invariants:

- Every operation that starts must end exactly once, whatever way it ends. An aborted fetch fires neither response nor error event (Turbo swallows `AbortError`), so the abort signal is what ends it (D1, fixed).
- The counter never goes below zero (`_turboEnd` guard). A fetch never ends twice (`token.open`).
- A navigation always re-arms the Ruby event (`executionContextsCleared` → set): a new document has a new counter.
- A stream invocation releases its count exactly once, including synchronous exceptions and rejected promises. Exceptions still propagate to Turbo's error handler.
- `turbo:load` advances `_turboGeneration`; an older stream completion cannot release a newer fetch or stream (D7, fixed in this branch).

Stream transitions (async callbacks interleave on the page's single JS thread):

| From | Event | To / counter effect |
|---|---|---|
| Announced | event canceled; render not invoked | No operation; no increment |
| Announced | wrapper invoked | Running; increment, capture generation |
| Running | synchronous return or throw | Finished; decrement once, preserve result/error |
| Running | returns promise/thenable | Awaiting settlement |
| Awaiting settlement | resolve or reject | Finished; decrement once, preserve value/error |
| Running / Awaiting settlement | `turbo:load` | Stale; reset counter and advance generation |
| Stale | completion | Finished; no effect on current activity |

Focus restoration is a second counter, `_pendingFocusRestorations`, read through `_lightpanda.turbo.restoringFocus()`. After a stream render, Turbo's `withPreservedFocus` waits one animation frame and refocuses the element that was active before. No sentinel is emitted and `wait_for_idle` ignores it: only typing waits for it (`node.rb#focus_for_typing`).

| From | Event | To |
|---|---|---|
| Settled | `turbo:before-stream-render` (capture phase, canceled or not) | Restoring; increment |
| Restoring | the next animation frame, then a 0 ms timer | decrement; Settled at zero |
| Restoring | the document goes away | gone with it; a new document starts at zero |

- The check and the focus share one JS call, so a restoration is either seen or starts after the target has focus, and then gives focus back to the target.
- The driver waits at most `FOCUS_RESTORATION_WAIT` (0.5 s), then types anyway. A page that froze `requestAnimationFrame` pays that bound on each later `send_keys`.
- Focus is not checked between keys. A page that moves it on purpose (one-digit code fields) looks the same as Turbo.
- A target that already had focus keeps its caret across the wait. If the stream replaces it, a node call raises `ObsoleteNode` before any key is sent, and `Driver#send_keys` types into the replacement.

## 10. Modal pre-arm (`browser/modals.rb`)

Two cooperating slots plus a queue:

- Lightpanda's `target.pending_dialog_response`: one slot, filled by `LP.handleJavaScriptDialog` and consumed by the next dialog.
- Ruby's `@modal_armed`, mirroring that slot.
- `@modal_messages`: dialogs waiting to be claimed by `find_modal`.
- `@unhandled_modal`: the first dialog that opened with nothing armed.

| From | Event | To |
|---|---|---|
| Idle | `accept_modal` / `dismiss_modal` | Armed. LP slot filled, `@modal_armed`, older queued dialogs dropped (`arm_modal`) |
| Armed | dialog opens | Idle. Slot consumed on both sides, entry queued, `@modal_arrived` broadcast |
| Idle | dialog opens (unwrapped) | Idle. Entry queued (the next arm drops it), `@unhandled_modal` recorded, `@modal_arrived` broadcast |
| any | `find_modal` claims a matching entry | returns its message (checked on entry and on every `@modal_arrived` wake-up, no polling) |
| Armed | `find_modal` times out | Idle. LP slot neutralised with Lightpanda's default `accept: false`, `@modal_armed` cleared (`disarm_modal`), then `ModalNotFound` |
| any | `check_unhandled_modal!` | `@unhandled_modal` cleared, then warn or `UnhandledModalError` |
| any | `clear_session_state` | everything cleared |

Invariants:

- `@modal_armed` ⇔ the LP slot holds a response that Capybara asked for.
- `find_modal` only returns a dialog that opened after its own arm (D4a, fixed).
- A dialog nobody wrapped is reported (warning or `UnhandledModalError`) and gets Lightpanda's default answer, never a stale pre-arm (D4b, fixed).
- `@modal_messages` and `@modal_armed` are only touched under `@modal_messages_mutex` (they are written on dispatch and read on main). `find_modal` waits on `@modal_arrived` with that mutex, which the wait releases so the handler can queue; every queued dialog broadcasts, and the waiter re-checks the queue on each wake-up (non-matching dialog, spurious wake).

An unarmed plain alert stays in the session queue after JavaScript resumes. Reading its text leaves it available. Selenium-style acceptance or a blockless Capybara `accept_alert` consumes it once. Resetting the session or arming a new response clears old notifications.

## 11. Network traffic entry and tracker

`network.rb`.

Tracker: `@enabled` false ⇄ true, together with the handler triple (`subscribe`/`unsubscribe`). `enable` subscribes before sending `Network.enable` and rolls back on failure. `disable` sends first, then unsubscribes. `reset` wipes state without any CDP call (the context is already gone).

Entry: Open (`response` and `error` both nil) → Responded | Failed | Redirected (closed by the next hop's `redirectResponse`).

Navigation capture: `@document_request_id` follows the **main frame's** Document request (`main_frame_document?`: `frameId == target_id`). `@last_navigation_response` is cleared when that request starts and filled by its response.

Invariants:

- Every entry ends: a response, a `loadingFailed`, or the next redirect hop. Otherwise `pending_connections` stays above zero and every `wait_for_idle` burns its whole timeout.
- The buffer is capped at `TRAFFIC_LIMIT`.
- `@enabled` is true ⇔ the handlers are subscribed on the current client.
- `status_code`/`response_headers` describe the top-level document only (D5, fixed).

| From | Event | To / effect |
|---|---|---|
| Disabled | `enable` succeeds | Enabled, handlers installed |
| Disabled | `enable` raises | Disabled, handlers removed |
| Enabled | `disable` succeeds / `reset` | Disabled; reset also clears entries |
| Open request | matching response / failure | Responded / Failed |
| Open request | redirect request reuses id | Old hop Redirected, new hop Open |

## 12. Downloads

`downloads.rb`. Tracker: disabled → enabled (only with a save path) → reset. Per download (`guid`): Pending (`downloadWillBegin`) → Completed (path appended to `@files`) | Canceled. `@started` grows monotonically so `wait` can tell that a download began even after the queue drained.

Invariants:

- `@pending` only holds downloads that began and have not finished.
- `reset` drops the handlers and the counters together with the disposed context.

| From | Event | To / effect |
|---|---|---|
| Disabled | enable with no path | Disabled |
| Disabled | enable succeeds / raises | Enabled / Disabled with handlers removed |
| Enabled | reset | Disabled, pending/files/count cleared |
| Unknown guid | valid `downloadWillBegin` | Pending; started count increments |
| Pending | progress completed / canceled | Completed (file recorded) / Canceled |
| Completed / Canceled / unknown | duplicate terminal progress | Ignored (no pending name) |

## 13. Frame stack and frame-scoped nodes

`browser.rb#frame_stack`. `switch_to_frame(Node)` pushes, `:parent` pops, `:top` clears. `clear_session_state` and `quit` also clear it. A `Node` found while the stack is non-empty is built `frame_scoped:`, so `Node#call` also checks that its frame document is still the current one.

Invariant: the stack never outlives the context its nodes came from. Every context replacement clears it.

Reaching the frame on top of the stack (`Browser#in_frame_scope`): first through the `<iframe>` handle (same origin). When the frame JS throws `CROSS_ORIGIN_FRAME_MARKER` or a frame node passed as an argument fails with the cross-world error (both before any JS runs), through a `document` handle evaluated in the frame's own context. `@frame_contexts` (frameId → default context id) follows `Runtime.executionContextCreated` / `Destroyed` / `Cleared` and is rebuilt per `create_page`.

Invariants:

- A frame-scoped call runs at most once: the fallback signals fire before the user's function executes.
- A cross-origin frame's context is looked up on every call, never cached on the Node, so a frame that navigated is reached in its new document; a missing context raises `NoExecutionContextError`, retried like a navigating page.

| From | Event | To |
|---|---|---|
| Top or nested frame | switch to frame Node | Push Node; nested scope |
| Nested frame | switch to parent | Pop Node; parent scope |
| Any scope | switch to top / context replacement / quit | Empty stack; top scope |

## 14. Keyboard modifiers (one `type` call)

`keyboard.rb`. `active_mods` grows with each modifier `keyDown`, and `release_modifiers` sends a `keyUp` per held modifier in reverse order. Nested arrays have their own scope (`type_with_modifiers`).

Invariant: every modifier `keyDown` gets its `keyUp`, even when a key in the chord raises (`holding_modifiers`; D6a, fixed).

| From | Event | To |
|---|---|---|
| No held modifiers | modifier keyDown succeeds | Held; record modifier |
| Held | nested chord | Inner held scope, then restore outer scope |
| Held | chord returns or raises | Release in reverse order; propagate original error |

## 15. Retry helper and event generations

`utils/attempt.rb#with_retry`: `attempts` counts rescued failures, not successful calls. Only listed exception classes are retried; the last exception is re-raised when the configured bound is reached. `Browser#with_default_context_wait` uses this with `NoExecutionContextError`, three total tries by default; each try waits for the default-context event first. Navigation crash retries are a separate machine (§7).

| From | Event | To |
|---|---|---|
| Ready / Retrying | block returns | Done (return value preserved) |
| Ready / Retrying | listed error, incremented attempts < max | Sleep configured wait, retry |
| Ready / Retrying | listed error reaches max, or unlisted error | Failed (propagate) |

`utils/event.rb`: `(set?, iteration)`; reset and iteration reads are synchronized. `reset` increments even if already unset. The counter records resets, not navigation identities.

| From | Event | To |
|---|---|---|
| Unset / Set, generation n | reset | Unset, n+1 |
| Unset / Set, generation n | set | Set, n |
| Any | wait(timeout) | Returns event outcome; does not consume signal |

Concurrency scope: transport callers share synchronized command IDs and per-command IVars; event callbacks execute serially on dispatch. Subscriber dispatch snapshots callbacks under a mutex, then invokes them outside it: unsubscribe prevents future snapshots but does not cancel an already captured callback. Browser lifecycle methods and frame-stack operations are not serialized for simultaneous user calls. The tables describe their sequential API use plus asynchronous CDP/page events, not a guarantee that sharing one session across caller threads is safe.

---

## 16. Coordinate mouse input

Each browser session starts at (0, 0) with no buttons held. A successful move updates the position after each step. Element hover uses the same mouse to move to the target, preserving held buttons and the position used by subsequent mouse actions. A hidden target or missing viewport quad raises MouseEventFailed before movement, so Capybara retries within its wait window. A press adds its button to the held set and a release removes it. A session reset or reconnect clears both the position and the held set.

## Defects

Ranked by impact. Evidence comes from probes against Lightpanda 1.0.3 through the real driver, unless marked as code reading.

| ID | Impact | Machine | Invalid state or transition | Evidence | Issue | Status |
|---|---|---|---|---|---|---|
| D7 | High (stuck busy); Medium (premature idle) | §9 Turbo, §8 | Canceled or synchronously throwing streams leak Busy; an old async stream completion after `turbo:load` decrements newer work | Three Bun regressions fail on `68958c6`: expected pending 0/0/1, observed 1/1/0. Bundled Turbo `StreamElement#render` skips the renderer on canceled events and awaits its result otherwise. Overlapping rejection control also covered | [#229](https://github.com/navidemad/capybara-lightpanda/issues/229) | fixed in this branch: invocation-scoped stream completion and reset generation; `test/js/turbo.test.ts` |
| D1 | High | §9 Turbo, §8 | An aborted Turbo fetch never decrements the counter, so Busy is stuck. Every later click / send_keys / back waits the full timeout | `turbo:before-fetch-request` with no response or error event; two plain clicks took 10.06 s each with `timeout: 10` | [#218](https://github.com/navidemad/capybara-lightpanda/issues/218) | fixed: `turbo.js` fetch tokens; `test/js/turbo.test.ts`, `test/features/turbo_abort_test.rb` |
| D2 | High | §1 Process, §7 | An exited, unreaped child reads as alive, so `reconnect` never restarts a browser that crashed mid-navigation and raises `DeadBrowserError` instead | `kill -9` then `process.alive?` → `true`; `kill(0)` succeeds on a zombie | [#219](https://github.com/navidemad/capybara-lightpanda/issues/219) | fixed: `alive?` reaps; `test/unit/process_test.rb`, `test/features/crash_recovery_test.rb` |
| D2b | Low | §1 Process | After `stop`, the GC finalizer stays armed on the reaped pid and later TERMs whatever process owns that pid by then | `stop` never undefined the finalizer (code reading) | [#219](https://github.com/navidemad/capybara-lightpanda/issues/219) | fixed: `disarm_finalizer`; `test/unit/process_test.rb` |
| D3 | High | §5 Driver, §4 | A dead browser is replaced without `quit`, so its process keeps running and stays tracked. A failed `start` leaks its process and CDP connection | 2 `lightpanda serve` processes after a respawn, old one alive and tracked; `start` has no cleanup (code reading) | [#219](https://github.com/navidemad/capybara-lightpanda/issues/219) | fixed: `Driver#browser` quits, `start` cleans up; `test/unit/driver_test.rb`, `test/unit/browser_start_test.rb` |
| D4a | Medium | §10 Modal | A dialog queued before the arm satisfies `find_modal`, so `accept_*` passes when its block opened nothing | `accept_alert { noop }` returned `"first"` from an earlier unwrapped alert | [#220](https://github.com/navidemad/capybara-lightpanda/issues/220) | fixed: `arm_modal` drops older dialogs; `test/features/modal_prearm_state_test.rb` |
| D4b | Medium | §10 Modal | Armed survives `ModalNotFound`, so the next unwrapped dialog gets the stale answer silently | unwrapped `confirm` returned `true` with no warning after a failed `accept_confirm` | [#220](https://github.com/navidemad/capybara-lightpanda/issues/220) | fixed: `disarm_modal`; `test/features/modal_prearm_state_test.rb` |
| D5 | Medium | §11 Network | An iframe's Document request becomes "the navigation", so `status_code` reports the iframe | page 200 with a 404 iframe → `status_code == 404` | [#221](https://github.com/navidemad/capybara-lightpanda/issues/221) | fixed: `Network#main_frame_document?`; `test/unit/network_test.rb`, `test/features/status_code_iframe_test.rb` |
| D6a | Low | §14 Keyboard | A raising key leaves held modifiers down (`keyDown` with no `keyUp`) | `type(:shift, :no_such_key)` sends Shift `keyDown` only | [#222](https://github.com/navidemad/capybara-lightpanda/issues/222) | fixed: `holding_modifiers`; `test/unit/keyboard_test.rb` |
| D6b | Low | §2/§3 | `:closing` is not `closed?`, so commands released by `close` raise `TimeoutError` instead of `DeadBrowserError` | a command released during `:closing` raised `TimeoutError` | [#222](https://github.com/navidemad/capybara-lightpanda/issues/222) | fixed: `closed?` includes `:closing`; `test/unit/client_test.rb` |
| D6c | Low | §2 | A stalled close-frame write raises out of `WebSocket#close`, so `Client#close` skips its teardown | full socket buffers → `close` raised `DeadBrowserError` | [#222](https://github.com/navidemad/capybara-lightpanda/issues/222) | fixed: `close` rescues it; `test/unit/web_socket_test.rb` |
| D8 | Medium | §1 Process, §2, §3, §4 | An interrupt (`Timeout.timeout { quit }` on a hung browser, Ctrl-C, `Thread#raise`) skipped every teardown step after the wait it landed in: none of them is a StandardError, and `quit` untracks first | SIGSTOPped browser, `Timeout.timeout(0.5) { quit }`: Lightpanda still running, `@started` true (1.0.5) | ferrum [#738](https://github.com/rubycdp/ferrum/pull/738), [#740](https://github.com/rubycdp/ferrum/pull/740) | fixed: `ensure`s in `WebSocket#close`, `Client#close`, `Browser#quit`, `Process#stop` and `.terminate`; `test/unit/interrupted_cleanup_test.rb`, `test/features/interrupted_quit_test.rb` |
| D9 | Low | §2, §3 | A message between the reader's 64 MiB (websocket-driver default) and the browser's 100 MiB cap killed the session, and any 1009 close read as a crash: "Browser closed during X", then "WebSocket is not open" | a 70 MiB `evaluate` result on 1.0.5 | ferrum [#739](https://github.com/rubycdp/ferrum/pull/739) | fixed: one `MAX_MESSAGE_SIZE` for both, `close_reason` in the error; `test/features/message_size_limit_test.rb` |

### Latent, not fixed

- **L1**: `quit` keeps `@page_events_enabled`, so `quit` → `start` reuse never re-sends `Page.enable`. On 1.0.3 the reused connection still delivers Page events (probe: `accept_alert` worked after `quit` → `start`), so nothing breaks today. Fix it if a Lightpanda build starts gating Page events on `Page.enable`.

### Checked and found sound

- Command-id allocation, IVar registration order and duplicate replies (§3).
- Redirect hops and `loadingFailed` closing traffic entries (§11).
- `Utils::Event` iteration guards in `wait_for_idle` (§8).
- `Network#enable` / `Downloads#enable` rollback on failure.
- The `retried:` bound on navigation crash recovery (§7).
- `reset` failure handling in `Driver#reset!`.
