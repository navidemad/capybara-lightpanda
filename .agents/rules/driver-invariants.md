---
paths: ["lib/capybara/lightpanda/**", "test/**", "spec/**"]
---

# Driver invariants

What a change to the driver must keep, and why. The mechanics are in the code comments; the browser facts behind them are in `lightpanda-io.md`.

## Navigation and waiting

- Keep the `readyState` polling fallback in `Browser#go_to`: `Page.loadEventFired` may never fire on complex pages.
- Wait on the main frame's `Page.frameStoppedLoading` (`go_to`) or `Page.lifecycleEvent` (clicks), not on `Page.loadEventFired` or `Page.domContentEventFired`. Those two carry no frameId and also fire for iframes (`visit_readiness_test.rb`).
- `Browser#back`/`#forward` run `history.back()`/`history.forward()` in the page, so a `pushState` entry keeps its document and fires `popstate`. `Page.navigateToHistoryEntry` handles that too since 11113, but switching to it has not been validated (`history_navigation_test.rb`).
- `Browser#wait_for_idle` watches for the start of a main-frame navigation, not only for `Runtime.executionContextsCleared`. The start arrives about 5 ms after the click, sometimes 60-125 ms, while the context is swapped only when the response lands (`click_navigation_wait_test.rb`).
  - When the sniff window expires, `navigation_requested?` reads the count kept by `javascripts/navigation.js` and extends the wait up to `NAVIGATION_REQUEST_GRACE`. Requests that the page cancels or intercepts must be un-counted, or every link of a Navigation API router costs that full second (`wait_for_idle_navigation_request_test.rb`, `navigation.test.ts`).
  - `Network.loadingFailed` on the Document request must end the wait: a refused connection emits nothing else, and the click would hang for the full timeout.
  - The new context exists before the page's module scripts run (Stimulus, Turbo, Bootstrap), so `wait_for_document_ready` must follow, or an action sent in that gap is lost.
  - The Turbo sentinel must not end the sniff. On a link that Turbo hands back to the browser, it goes busy then idle before the navigation starts.

## Nodes and frames

- Lightpanda runs `callFunctionOn` in the top document's context even when `this` is in an iframe. Node JavaScript reaches its window and document through `this.ownerDocument(.defaultView)`: a bare `window.location` in `CLICK_JS` made a link inside a frame navigate the whole page (`frame_link_navigation_test.rb`).
- `CLICK_JS` never navigates. The browser follows the click it dispatches, on every supported version, with the link's `target`, fragment, `download` and `javascript:` handled. Navigating again replaced the page when a link opened an iframe or a new window (`link_target_test.rb`).
- Inside `within_frame`, scripts are compiled with the frame's own `eval` and called from the `<iframe>` element. The frame's execution context can't take the top-context node handles that `find` returns (`frame_script_test.rb`).
- A cross-origin iframe has no reachable `contentDocument`, so `Browser#in_frame_scope` retries in the frame's own context. Try the same-origin path first: it costs no extra round trip (`cross_origin_frame_test.rb`).
- Route node operations through `Node#call`, which holds the stale-node error handling.

## Injected JavaScript

- Files in `javascripts/` contain no IIFE, `import` or `export`. `auto_scripts.rb` links them, and the Bun tests load the same sources through `new Function`.
- `Browser#create_page` registers the bundle for later documents and also evaluates it in the initial `about:blank`. Without the second step, a `find` before the first `visit` raises `ReferenceError` (`blank_page_bundle_test.rb`).

## Page state

- Keep `Browser#page_errors` separate from `#console_logs`, as Chrome, Playwright and Puppeteer do. Suites assert that `console_logs` holds no errors. `Console.page_error_entry` keeps the entry shape (`page_error_entry_test.rb`).
- Filter driver messages out of `consoleAPICalled` with `driver_sentinel?`, which covers every prefix.
- `accept_modal`/`dismiss_modal` send `LP.handleJavaScriptDialog` before the action that opens the dialog. `Page.handleJavaScriptDialog` always errors in Lightpanda.
- Keep `Options::DEFAULT_WINDOW_SIZE` at Lightpanda's native 1920×1080. A smaller default flips the `@media` branches of every existing suite. `window_size` also sets the width that blocks lay out in, though geometry stays approximate.
- Initialize instance variables in `Browser#initialize`, whichever `browser/` module uses them.
