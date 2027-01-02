---
paths: ["lib/capybara/lightpanda/**", "test/**", "spec/**", ".github/real-apps/causes.yml"]
---

# Lightpanda Browser Reference

Upstream: https://github.com/lightpanda-io/browser (AGPL-3.0). Reviewed 2027-01-02 at `b6a521bb2` (14062). The published macOS arm64 nightly is `3b48494f5` (14051). Release 1.0.12 is `b816f7e4b` (13904), pinned by `Binary::DEFAULT_VERSION`.

## Version and transport constraints

- Floors: `Process::MINIMUM_NIGHTLY_BUILD = 13033` and `MINIMUM_RELEASE = 1.0.8` refer to the same commit (`dc2af9568`, raised 2026-12-18). `process.rb` owns the floor rationale. Release binaries have no `nightly_build`; only gate behavior above the floor and remove gates when raising it.
- A release prints bare semver; a nightly includes `git rev-list --count` and a hash. Keep both floors aligned. Only releases are reproducible pins: the rolling nightly tag is overwritten. A release candidate prints `<semver>-rcN.<count>+<hash>` (`build.zig#resolveVersion`); `Process::RC_VERSION` checks its counter against the nightly floor, so an RC takes the nightly-gated paths.
- The gem selects `{aarch64,x86_64}-{linux,macos}`. Keep Intel Macs and Graviton supported. Standard Linux builds require glibc 2.38 on arm64 and 2.35 on amd64. Debian 12 and Ubuntu 22.04 arm64 fall short. From 1.0.11, releases also ship `lightpanda-{aarch64,x86_64}-linux-musl` (#5251). `Binary::PLATFORMS` doesn’t select them, and we haven’t run them yet.
- Zig 0.17 + V8, html5ever, libcurl and CSSOM; geometry and screenshots remain approximate, without a full layout/paint engine.
- WebSocket upgrade rejects `Origin` unless `--remote-allow-origins` permits it. `Host` accepts IP literals, exact lowercase `localhost:<port>`, or explicit `--advertise-host`; bare/uppercase localhost and suffix attacks fail. Spawned clients use the logged address and send no Origin. The Host check also guards HTTP routes including `/json/*`.

## CDP commands used by the gem

All **40 distinct literal commands** have dispatch paths from the floor through main 14062. The inventory includes `selenium_compat.rb`’s document-scoped cookie helpers. Runtime evaluate/callFunctionOn/getProperties/releaseObject pass through `sendInspector` → `Target.callInspector` → V8.

**Multi-target CDP.** Each Target has an inspector context group. The root frame id equals target_id, which navigation relies on. Context disposal closes all targets. Target.createTarget caps the count at 16 through 1.0.9 and 32 from #5151 (13263). The driver exposes one window. The gem leaves experimental sharedbrowser off.

From #5035/#5076 (13035/13085, in 1.0.9), Network and Runtime events go to sessions that enabled the domain. Page events reach the primary session and Page-enabled others. Commands without sessionId generally default to the primary session. From #5242 a sessionless Fetch.enable intercepts every target from its first request, including popups. Page-scoped Fetch stays separate. From #5239 an unattached popup registers its context before attachment. Keep Network.enable after attachment because it silently does nothing before a target exists.

| Domain | Commands |
|---|---|
| Accessibility | `getPartialAXTree` (`node.rb#accessible_name`) |
| Browser | `setDownloadBehavior` |
| DOM | `describeNode`, `getContentQuads`, `setFileInputFiles` |
| Emulation | `setDeviceMetricsOverride`, `setUserAgentOverride` |
| Input | `dispatchKeyEvent`, `dispatchMouseEvent`, `insertText` |
| LP | `configureLoading`, `handleJavaScriptDialog`, `version`, `waitUntil` |
| Network | `clearBrowserCache`, `clearBrowserCookies`, `deleteCookies`, `disable`, `enable`, `getAllCookies`, `getCookies`, `setCookie`, `setCookies`, `setExtraHTTPHeaders` |
| Page | `addScriptToEvaluateOnNewDocument`, `captureScreenshot`, `enable`, `getLayoutMetrics`, `navigate`, `reload`, `setLifecycleEventsEnabled` |
| Runtime | `callFunctionOn`, `enable`, `evaluate`, `getProperties`, `releaseObject` |
| Target | `attachToTarget`, `createBrowserContext`, `createTarget`, `disposeBrowserContext` |

Caller-supplied CDP names are outside the inventory. `cuprite_page.rb#command` checks the effect of `Emulation.setTimezoneOverride` against Intl because older browsers acknowledge it without changing the zone. See Emulation stubs.

Before the first user input in a new main-frame document, `Browser#prepare_user_input` uses `LP.waitUntil` with `until: "settled"` to wait for brief page-initialization tasks, including requests started by timers. Lightpanda excludes intervals, timers longer than 100 ms and IntersectionObserver work from this condition.

### Subscribed events (16 distinct names)

```
Browser.downloadProgress Browser.downloadWillBegin
Network.loadingFailed Network.loadingFinished Network.requestWillBeSent Network.responseReceived
Page.frameStartedNavigating Page.frameStoppedLoading Page.javascriptDialogOpening Page.lifecycleEvent Page.navigatedWithinDocument
Runtime.consoleAPICalled Runtime.exceptionThrown Runtime.executionContextCreated Runtime.executionContextDestroyed Runtime.executionContextsCleared
```

Emission sites: `domains/browser.zig` (downloads), `network.zig` (requests/responses/finishes/failures), `page.zig` (navigation incl. same-document/dialogs/context clearing), `runtime.zig` (console/exceptions). `Runtime.executionContextCreated`/`Destroyed` come from V8's inspector via `Inspector.contextCreated` in `domains/page.zig` and `contextDestroyed` in `js/Env.zig`; a missing literal emitter in Zig is not missing support. Presence is a source check, not a guarantee of event timing: keep the readyState fallback.

### Available CDP methods (not yet used by this gem)

```
Page.setDocumentContent      Performance.getMetrics
CSS.getComputedStyleForNode  Log.enable / Log.disable
Page.createIsolatedWorld     Page.getFrameTree
Page.getNavigationHistory    Page.navigateToHistoryEntry (see History)
Page.removeScriptToEvaluateOnNewDocument
DOM.querySelector            DOM.querySelectorAll (finds go through JS in Runtime.callFunctionOn)
Page.stopLoading (stub)    Page.close
Page.printToPDF (fake PDF)
DOM.getDocument              DOM.resolveNode
DOM.getBoxModel (getBoundingClientRect geometry; errors under display:none, as Chrome does)
DOM.scrollIntoViewIfNeeded
DOM.performSearch            DOM.getSearchResults        DOM.discardSearchResults
DOM.requestChildNodes
DOM.getFrameOwner            DOM.getOuterHTML            DOM.requestNode
DOM.getAttributes / setAttributeValue / removeAttribute / setOuterHTML (#5605, 14030)
Input.dispatchTouchEvent
Input.setInterceptDrags      Input.dispatchDragEvent (external text drag only, no files or native dragstart)
Page.frameDetached (event, removed iframes)
Page.setInterceptFileChooserDialog → Page.fileChooserOpened (#5170, 13348, trusted activation)
Page.javascriptDialogClosed (#5200, 13357, immediate result/userInput, keep LP pre-arm)
Input.dispatchKeyEvent {commands: ["selectAll"]} (#5220, 13388, only selectAll, respects cancellation)
Network.setBlockedURLs (urlPatterns: [{urlPattern, block}] only, see Reset)
Network.emulateNetworkConditions (offline from #5105, 13205, no throttling)
DOMStorage.getDOMStorageItems / setDOMStorageItem / removeDOMStorageItem / clear
  (#5133, 13233, requires a matching frame, no change events)
LP.getMarkdown               LP.configureLoading {beacon}, {media}
DOM.getNodeForLocation (#5115, 13167, in 1.0.9)          Page.disable
LP.dump {format, withFrames} (withFrames: html only, inlines nested iframe documents)
Network.getResponseBody      Network.setCacheDisabled     Network.canClearBrowserCache
Network.requestServedFromCache (event)                    Network.getRequestPostData
Runtime.addBinding           Runtime.runIfWaitingForDebugger (stub)
DOM.enable                   CSS.enable
Fetch.enable                 Fetch.disable
Fetch.continueRequest        Fetch.failRequest
Fetch.fulfillRequest         Fetch.continueWithAuth
Target.closeTarget           Target.getBrowserContexts
Target.getTargets            Target.getTargetInfo        Target.setAutoAttach
Target.setDiscoverTargets (page filter)  Target.activateTarget (stub)
Target.attachToBrowserTarget Target.detachFromTarget     Target.sendMessageToTarget
Browser.grantPermissions / setPermission / resetPermissions
Browser.setWindowBounds (noop)  Browser.getWindowForTarget (fixed windowId)
Emulation.clearDeviceMetricsOverride  Emulation.setEmulatedMedia
Emulation.setFocusEmulationEnabled    Emulation.setTouchEmulationEnabled
Emulation.setGeolocationOverride      Emulation.clearGeolocationOverride
LP.getSemanticTree           LP.getInteractiveElements
LP.getStructuredData         LP.waitForSelector
LP.getNodeDetails
LP.detectForms               LP.clickNode
LP.fillNode                  LP.scrollNode
LP.configureCDP              LP.getContentSignal
Storage.clearDataForOrigin (#5385, 13705)
```

## Constraints the driver must preserve

- **Navigation:** Keep the readyState fallback. Page.loadEventFired can be absent. Neither it nor Page.domContentEventFired identifies the frame, and both fire for iframes. Match the root frame on `frameStoppedLoading` or `lifecycleEvent`. Fragment visits emit only `navigatedWithinDocument` with no loaderId in the reply. Match the requested URL too or the wait costs 2 s. Clicks need navigation start and document readiness even after Turbo idle. Deferred and module scripts can run after `interactive`, so require `complete` or proof of DOMContentLoaded in navigation timing. Refused, DNS, TLS and unsafe-port navigations commit an error page at the failed URL. Cancellation keeps the old document. From #5455 (13773) a 204 or 205 reply to a top-level navigation keeps it too, as in Chrome: `Page.navigate` answers `net::ERR_ABORTED` and no `frameStoppedLoading` follows. The document request's `loadingFailed` with that error ends the wait. A navigation replaced by another one fails with `Shutdown`, which must not end it.
- **History:** The floor supports same-document Page.navigateToHistoryEntry. Keep history.back/forward until a switch is validated. Before #5357 (13568) an iframe navigation joins the top page’s history, so going back can load the iframe’s URL in the top page. Read URLs from location because frame events can miss changes.
- **Frames:** Same-origin finds use top-context handles. Use ownerDocument/defaultView for nodes and the frame’s eval for scripts. Cross-origin contentDocument is null. Browser#in_frame_scope retries on CROSS_ORIGIN_FRAME_MARKER or cross-world argument errors using the default context whose auxData.frameId matches DOM.describeNode(iframe).node.frameId. Focus unreachable frames from the parent before typing.
- **Node handles:** old-document `this` can raise NoExecutionContextError; old nodes passed as arguments can raise a cross-world error mapped to NodeNotFoundError. Only actual nodes have subtype node; ordinary objects serialize by value and cyclic values can be refused.
- **Modals:** form method=dialog closes the ancestor dialog without navigation; a closed dialog subtree is invisible, which the Spree/Turbo confirm flow depends on. Use LP.handleJavaScriptDialog before the action. Page.handleJavaScriptDialog deliberately errors. One pre-arm slot is consumed once; do not raise from the event-dispatch thread.
- **Resources:** CLI resource loading defaults off. Process passes `--load-resources stylesheet` (+ image when requested); create_page sends LP.configureLoading with subFrame/worker true. Keep iframe/worker configuration on the existing per-context CDP path; the frame-loading/build-args tests prevent CLI/CDP drift. `subFrame: false` is not a cheap middle ground: the iframe gets an about:blank window whose HTTP and WebSocket requests are all refused.
- **External CSS:** loaded synchronously into the cascade; a sheet over 4 MiB is dropped whole. A large development sheet can expose normally hidden menus. The floor respects link media and treats rel as a case-insensitive keyword list.
- **Viewport:** Emulation changes innerWidth/Height, matchMedia and layout metrics. From #5138 (13283), changing a tracked media query also invalidates the stylesheet cascade. Older builds need a visit after resizing. Keep the 1920×1080 default to preserve media branches.
- **Hit testing:** Check the owning frame and descend shadow roots from outside in. Native shadow visibility excludes unslotted light DOM and replaced fallback content. CLICK_JS skips hit testing.
- **Styles/text:** Keep native checkVisibility for UA rules and stylesheets. The floor supports @supports, var() and capitalize. Keep passing `computedstyle` for 1.0.8–1.0.9. From #5181 (13309) broad reads are always on and the flag is ignored. Screenshots use approximate layout.
- **Emulation stubs:** `Emulation.setTimezoneOverride` needs a dedicated process and `--cdp-allow-timezone-override` because ICU is process-wide. Gem-managed browsers always pass the flag. An empty id or disposal restores the zone. The launch option sets TZ. A refused Mozilla UA also returns success, so retain `network.rb#check_user_agent!` even with Log warnings. Accepted overrides change both the request and navigator until disposal. An empty UA sets an empty string before 13068 and clears the override thereafter (#5074).
- **Scrolling:** Element-target scroll_to uses scrollIntoView. Coordinate and named-position scrolling and scroll_by remain no-ops. From #5196 (13313), non-root scrollers include padding and contained absolute boxes in their extents and clamp offsets. Keep the general scroll skip.
- **Pointer focus:** untrusted mousedown does not focus; CLICK_JS must focus the enabled target (labels resolve to controls, contenteditable to the editing host), or blur when appropriate. A non-focusable send_keys target must blur the previous field.
- **Typing:** a US-layout character goes out as keyDown (with `text`) + keyUp so keydown/keypress/keyup fire; Lightpanda inserts the keyDown's text itself. A `"\n"` is the Enter key (text `"\r"`), as chromedriver and Ferrum type it: newline in a textarea, paragraph in an editing host, implicit submission in an input. Other characters stay on Input.insertText (`input` only). Keys follow the chain of focused `<iframe>` elements (`user_input.zig#focusedFrame`): `focus()` on a `<body>` editing host does not focus its iframe, so SEND_KEYS_FOCUS_JS focuses each owning iframe itself (`key_listeners_test.rb`).
- **Text caret:** Input.insertText inserts at the caret; SEND_KEYS_FOCUS_JS moves it to the end only for a newly focused field. Preserve an already-focused caret. Ctrl/Meta chords omit text to avoid inserting stray characters; use keyDown, not rawKeyDown.
- **Keyboard:** trusted Enter/Space can activate controls; cancelled keypress suppresses Enter submit. Backspace/Delete emit beforeinput/input; blur/Enter commits change. Keys within frames target the frame's active field. JS-written values do not satisfy user-edited tooShort/tooLong validation. Selecting a disabled option is legal in native IDL, so SELECT_OPTION_JS must reject it.
- **Contenteditable:** Keep predicates.js#contentEditableState for SVG (no native getter) and pointerFocusTarget (needs own state before inheritance). designMode makes body the editing host. Trusted text, deletion, Ctrl+A, Enter and Shift+Enter work. Focus collapses to the start unless the selection is already inside. Node#set writes innerHTML.
- **Popovers:** from #5187 (13502) a trusted Escape or pointer press outside closes an auto popover. `send_keys(:escape)` does so. From #5474 (13990) the same press closes a `closedby=any` dialog. CLICK_JS is untrusted, so clicking elsewhere leaves both open (seen on 14051).
- **Errors:** page_errors stays separate from console_logs. `consoleAPICalled`/`exceptionThrown` `timestamp` is whole seconds since boot through 1.0.9 and epoch milliseconds from #5135 (13195). Keep `received_at` for Selenium LogEntry across supported versions. Runtime.exceptionThrown is absent when page error is cancelled, for handled same-tick rejections and for driver Runtime failures. No stackTrace; line/column are zero-based; rejections have 0/0 and no URL. Console object arguments have descriptions but no value; keep primitive sentinels and console_arg_text fallback. From 13112/13114 (#4730, #4788) an uncaught error from a no-cors cross-origin classic script reaches the page as "Script error." (muted, per spec), while `Runtime.exceptionThrown` keeps the real message and location, as in Chrome.
- **Network:** From #5247 network timestamps carry fractional seconds. Redirects repeat requestId with redirectResponse and no intermediate responseReceived. Close each previous hop and resolve responses onto the last open entry, or idle waits strand pending traffic. Cross-origin hops drop Authorization; response names are lowercase. Worker fetches count in page traffic. From #5136 (13213), request.url and response.url omit fragments. Only request.urlFragment carries the hash. Exchange reads request.url directly, so a visit to /probe#hash records /probe on 13271 and /probe#hash on 1.0.9.
- **WebSockets:** on 1.0.10 the browser closes every page socket after 15 s with code 1006, because `--http-timeout` covers its whole life. Only six per host open, and other requests to that host then wait. Action Cable has to reconnect. #5358 (13571) fixes both. Ten sockets stayed open for 43 s on 1.0.11-rc1, and 1.0.11 has the same code.
- **Headers/CORS:** fixed Sec-Ch-Ua outranks CLI, then CDP, script and defaults. From #5384 (13625) navigations also send Upgrade-Insecure-Requests, and HTTPS and localhost requests send Sec-Ch-Ua-Platform and Sec-Ch-Ua-Mobile. Mozilla-containing UA overrides are rejected. CORS is on by default; keep it. Blocked requests emit loadingFailed/CorsBlocked without a response; the traffic entry must close. Fetch/XHR hide cross-origin response headers not listed in Access-Control-Expose-Headers. Preflight cache survives context reset.
- **Cookies:** insecure SameSite=None is refused with success:false; invalid names/values raise -32602. Unspecified SameSite is Lax and omitted from output; legacy stores may need None stripped from insecure cookies. From #5523 (13875) every cookie also carries a fixed `priority`, `sourceScheme` and `sourcePort`. Cookie files still load back on 1.0.12. Domain without a leading dot is host-only; HTTPS URL forces Secure. deleteCookies ignores partitionKey. A cross-site subrequest's response can only set SameSite=None cookies; Lax/Strict need a same-site request or a top-level navigation (Chrome parity).
- **Reset/teardown:** dispose the context before clearing Network enabled state; replies route by command id, not sessionId. Keep quit_all's socket close before SIGTERM and TERM→3s→KILL escalation for crash/GC paths. CDP blocklists and disabled cache can survive context disposal through 1.0.9. From #5143 (13246) disposal restores the configured blocklist and re-enables cache. New contexts start online.
- **Files/downloads:** DOM.setFileInputFiles reads browser-host paths. CLICK_JS never navigates, because a second navigation would cancel a download. MIME alone does not trigger one. From #5224 (13368), completed disk downloads report `Browser.downloadProgress.filePath`. Keep deriving the path from the start event for older builds.
- **Drag:** hidden upload input belongs in the dropzone's document; fire dragenter→dragover→drop. HTML5 drag_to ends with drop OR dragleave, never both. A non-HTML5 drag_to drives trusted `Input.dispatchMouseEvent` press/moves/release between the two centers (`node.rb#pointer_drag_to`); `LEGACY_DRAG_CHECK_JS` releases its probe mousedown, or jQuery UI starts dragging from 0,0. Pointer drags send modifiers. `drag_by` remains unsupported. Input.dispatchDragEvent does not yet support files/native dragstart and does not replace this path.

## Floor behavior that surprises Chrome-trained readers

- `showModal()` on an already-modal dialog is a no-op (no InvalidStateError) and `close` is queued.
- `navigator.sendBeacon` sends nothing: the gem enables no `beacon` resource loading.
- An unsized iframe is 300×150 and is its own viewport, so isObscured reports content below 150px as obscured, as Chrome does. From #5512 (14000) its layout uses that viewport too.
- Runtime.exceptionThrown lines are document-relative for parser-inserted inline scripts; dynamic, document.write and `sourceURL` scripts stay script-relative.
- CSS animation events require `--experimental-features animation`. Gem-managed browsers enable it and `serviceworker` on all supported versions. External servers need their own flags. Infinite animations never emit animationend.
- Trusted mouse events stop at the first disabled form control in the path. CLICK_JS dispatches untrusted events, so it is unaffected.
- Trusted pointer input skips inert subtrees. CSS :hover follows the pointer through flat-tree ancestors. `(hover: hover)` never matches, so rules inside it stay off, including Tailwind 4 `hover:` classes. From #5521 (13839) `(hover: none)` matches, as in headless Chrome. Synthetic clicks still need explicit focus handling.
- Clipboard text is scoped to the CDP connection and survives navigation. It never uses the system clipboard.
- Navigation API interception can commit in the same document. Keep cancelled and intercepted requests out of the cross-document navigation count.
- Shadow hosts exclude unrendered light children from innerText. Trusted keyboard input reaches the focused shadow descendant.
- A non-empty HTTP media source can play on a simulated timeline. Playback events alone do not prove decoding.

## Behavior above the floor (13033)

Release 1.0.9 is build 13186.

- Pointer Capture API (#5093, 13148) directs pointer input to the capture target, which GoodJob's chart drags need.
- Shadow trees match only their own stylesheets, with `:host` (#5066, 13072; #5090, 13124), and `adoptedStyleSheets` apply (#5086, 13120): visibility inside web components follows their own CSS. `innerHTML` inserting `<style>`/`<link>` now applies and loads them (#5060, 13044).
- `<noscript>` and closed `<details>` content stay hidden under an author `display` (#5094, 13155); `content-visibility: hidden` and `hidden="until-found"` hide content from checkVisibility/innerText (#5097, 13136). Matches Chrome; `has_text?` can stop matching text a stale page showed.
- A timer-queued navigation holds `LP.waitUntil settled` (#5091, 13128). `rejectionhandled` carries the reason (#5080, 13079). `performance.mark`/`measure` exist (#5095, 13134). `select.item()`/`namedItem()`/`select[i]` (#5079, 13077).
- With `--experimental-features computedstyle`, `getComputedStyle` resolves `font-size` and lengths (#5092/#5101, 13130/13144) and `background-image` (#5063, 13048). The cascade honors `@layer` (#5077, 13165) and innerText preserves `white-space: pre-line` newlines (#5096, 13174).
- Page.getLayoutMetrics includes scroll offsets (#5120, 13169). Popups are separate pages (#5121, 13180) but do not yet announce their targets. The gem leaves experimental privatecache off.

Release 1.0.10 is build 13365.

- From #5128 (13198), media queries match light and report no preference for reduced motion and contrast. Builds 12702–13197 honor link media but match neither color scheme, so Solidus loses both admin stylesheets. Emulation.setEmulatedMedia remains a no-op.
- From #4977 (13240), showModal() focuses the dialog’s autofocus field, which the Advent gallery needs for arrow keys.
- In contenteditable, Home/End reach hard line boundaries from #4978 (13334). Ctrl+Home/End reach the host boundaries on Linux and Windows only. The Advent comment and reply editors depend on Ctrl+End.
- Rule subjects can use `:focus-within` from #5184 (13339) and `:focus`/`:target` from #5217 (13372).
- Pending XHR and FileReader keep their JS properties across GC from #5208 (13363).
- Download filenames from URLs and Content-Disposition are percent-decoded from #5141 (13211).
- From #5151 (13263), discovery reports popup targets with openerId and openerFrameId. Auto-attach can attach them. This does not add window switching to Driver.
- The `outline` shorthand resolves its longhands from #5198 (13422). GoodJob’s range-control example then stops at a 32px label height instead (#5290).
- Element geometry can shift with shrink-to-fit wrapping (#5222, 13377), block flow through display:contents (#5226, 13379), loaded image dimensions (#5132, 13391) and clipped aspect-ratio boxes (#5240, 13399). #5244 changes hit order for overlapping boxes and horizontal scrollIntoView. #5246 changes flex row alignment.
- Window methods such as setTimeout use the owning frame’s realm from #5223 (13397). #5243 extends frame ownership to fetch, matchMedia and open. Keep CDP handle scoping separate.

Release 1.0.11 is build 13618: rc1 plus one string-ownership fix (#5423). It passed 944 Minitest runs and the shared specs on macOS arm64 (2026-12-26). In its [Linux real-apps run](https://github.com/navidemad/capybara-lightpanda/actions/runs/51932664498) all 11 apps passed, with GoodJob’s label height as the one accepted failure (#5290). `obscured?` for elements outside the viewport works from this release and still fails on 1.0.10.

After 1.0.10, in 1.0.11:

- Accessible names skip aria-hidden content (#5293, 13582), and a wrapping label names only its own control (#5340, 13605). `accessible_name` returned “Inbox 3 3 unread” on 1.0.10 and “Inbox 3 unread” on 1.0.11-rc1.
- Inline handlers see their element, form and document by name (#5336, 13560). Clicking a link with an empty href reloads the page (#5322, 13532).
- Layout applies Chrome’s default margins (#5326, 13540), collapses margins (#5308, 13494), moves boxes by stylesheet transforms (#5276, 13492) and measures offsetTop/Left from the offsetParent (#5329, 13542). innerText keeps the spaces around inputs and inline blocks (#5321, 13530).

Release 1.0.12 is build 13904. It passed 959 Minitest runs and the shared specs on macOS arm64 (2027-01-02), and the skip audit found no obsolete skip (0 of 7 pass). In its [Linux real-apps run](https://github.com/navidemad/capybara-lightpanda/actions/runs/53289695781) all 11 apps passed, with GoodJob’s label height as the one accepted failure, now 34px (#5290).

After 1.0.11, in 1.0.12:

- requestAnimationFrame slows from about 6 ms to 17 ms after 10 nested frames, and to 250 ms after 160 (#5347, 13654). See the motion entry in `ruby-cdp-peers.md`.
- `getAnimations()` on the document and on elements lists running and paused `Element.animate` animations, but not CSS ones (#5295, 13678), so a wait built on it ends at once. Through 1.0.11 `document.getAnimations` is undefined and such a wait throws.
- Scripts in a shadow tree run when its host is inserted, not only when the host was already connected (#5337, 13710).
- Label and aria-labelledby names skip aria-hidden and CSS-hidden text (#5374, 13748): `accessible_name` returns “*Name” on 1.0.11 and “Name” on 1.0.12.
- `:focus-visible` matches after script or keyboard focus (#5430, 13762). The main `<summary>` of a `<details>` can take focus (#5451, 13771). Tab from a negative tabindex moves in document order (#5495, 13804).
- `DOM.describeNode` defaults to depth 0 (#5438, 13778). The gem reads only `backendNodeId` and `frameId`, which it still returns.
- `new Request(url).signal` is an AbortSignal (#5254, 13801). It is null from 1.0.9 through 13775, so passing it to AbortSignal.any can fail before fetch.
- A drop-down select is one line tall and as wide as its widest option, so elements after it move up (#5402, 13717). `min()`, `max()` and `clamp()` lengths resolve (#5377, 13697), and `@supports` rejects unknown keywords (#5390, 13713).
- Borders count in box sizes (#5531, 13877), and form controls, iframes, fieldsets and `hr` have Chrome’s default borders (#5532, 13880). A button with a one-letter label measures 25.6×26 instead of 9.6×20. A modal dialog is centered in the viewport (#5473, 13894).
- A `commandfor` button runs its command, so `click` opens its dialog or popover (#5458, 13850). On 1.0.11 nothing happens.

After 1.0.12:

- Tab skips hidden and inert elements instead of stopping before them (#5513, 13922).
- Rects shift again: table rows and columns (#5470, 13917; #5549, 14057), flex grow and shrink (#5469, 13912) and grid tracks (#5155, 13987; #5614, 14045).
- The Origin of a form POST is the page that sends it, and no longer the target (#5597, 14018). It is `null` when that page has a `no-referrer` policy. A same-origin POST keeps the value Rails expects (checked on 14051).

## Upstream open issues that affect this gem

| Issue | Impact | Description |
|---|---|---|
| #4251 | Keyboard | Ctrl deletion/arrows do not perform word editing. |
| #5171 | Isolation | Same-origin pages in one context share sessionStorage. Check before adding popup support. |
| #5290 | Layout | A bordered inline-flex label measures 34px where Chrome gives 38px, and 32px through 1.0.11. GoodJob’s range-control example fails on it. The line height is the rest of the gap (open PR #5304). |
| #5489 | Navigation | After a failed visit while a popup with an opener is open, the page has no execution context, so every call raises NoExecutionContextError until the next good visit or reset. Seen on 1.0.11 and 13775. `noopener` popups, including a plain `target=_blank`, are not affected. |
| #5353 | Frames | An iframe keeps about:blank and a null origin after document.open(), which slows Stripe.js by 6 s per payment method. |
| #5368 | Resources | With image loading on, 40 or more images delay DOMContentLoaded and fetch. |
| #5372 | Requests | Requests queued behind six slow ones to the same host can fail with OperationTimedout. |
| #5192 | Memory | Long-lived SPAs can retain detached DOM nodes until page teardown. |

## CLI details that affect the gem

- Canonical flags are kebab-case, but snake_case aliases still parse; the gem's log_level remains valid.
- --cdp-max-message-size is an inbound WS byte cap (browser default 1 MiB, gem 100 MiB = `Client::WebSocket::MAX_MESSAGE_SIZE`, also the reader's limit). Over it, Lightpanda closes the socket with 1009 and no JSON-RPC error; `close_reason` names it.
- --http-header outranks CDP extra headers; --ca-cert/--ca-path replace the system trust store.
- --storage-engine sqlite backs IndexedDB, not localStorage/sessionStorage. Web Storage is session-local.
- LIGHTPANDA_DISABLE_TELEMETRY=true disables telemetry. Other optional flags belong in upstream CLI help, not this reference.
