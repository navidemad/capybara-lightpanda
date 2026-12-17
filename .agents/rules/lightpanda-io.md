# Lightpanda Browser Reference

Upstream: https://github.com/lightpanda-io/browser (AGPL-3.0). Reviewed 2026-12-17 at `67e94d354` (13399). Published macOS arm64 nightly `89cfd3ca6` (13395) and 1.0.10-rc1 `eced51f07` (13365). The gem pins the latest stable release, 1.0.9 (`ef4003498`, 13186).

## Version and transport constraints

- Floors: `Process::MINIMUM_NIGHTLY_BUILD = 12015`, `MINIMUM_RELEASE = 1.0.4`, the same commit (raised 2026-11-16; suites green on the 1.0.4 aarch64-macos binary). `process.rb` owns the floor rationale. Release binaries have no `nightly_build`; only gate behavior above the floor and remove gates when raising it.
- A release prints bare semver; a nightly includes `git rev-list --count` and a hash. Keep both floors aligned. Only releases are reproducible pins: the rolling nightly tag is overwritten. A release candidate prints `<semver>-rcN.<count>+<hash>` (`build.zig#resolveVersion`); `Process::RC_VERSION` checks its counter against the nightly floor, so an RC takes the nightly-gated paths.
- Four binary targets: `{aarch64,x86_64}-{linux,macos}`. Keep all four in `Binary::PLATFORMS`; two-entry maps broke Intel Macs and Graviton runners. Official Linux binaries require glibc 2.38 on arm64 and 2.35 on amd64. Debian 12/Ubuntu 22.04 arm64 are below the requirement. From #4979 (12927) the Debian package declares the correct per-arch dependency, so APT can reject the install before launch. 1.0.8's package carries it; 1.0.7's predates it.
- Zig 0.17 + V8, html5ever, libcurl and CSSOM; geometry and screenshots remain approximate, without a full layout/paint engine.
- WebSocket upgrade rejects `Origin` unless `--remote-allow-origins` permits it. `Host` accepts IP literals, exact lowercase `localhost:<port>`, or explicit `--advertise-host`; bare/uppercase localhost and suffix attacks fail. Spawned clients use the logged address and send no Origin. The Host check also guards HTTP routes including `/json/*`.

## CDP commands used by the gem

All **39 distinct literal commands** have dispatch paths on the floor, 1.0.9, 1.0.10-rc1, nightly 13395 and main 13399. The inventory includes `selenium_compat.rb`’s document-scoped cookie helpers. Runtime evaluate/callFunctionOn/getProperties/releaseObject pass through `sendInspector` → `Target.callInspector` → V8.

**Multi-target CDP.** Each Target has an inspector context group. The root frame id equals target_id, which navigation relies on. Context disposal closes all targets. Target.createTarget caps the count at 16 through 1.0.9 and 32 from #5151 (13263). The driver exposes one window. The gem leaves experimental sharedbrowser off.

From #5035/#5076 (13035/13085, in 1.0.9), Network and Runtime events go to sessions that enabled the domain. Page events reach the primary session and Page-enabled others. Commands without sessionId default to the primary session. Keep Network.enable after attachment because it silently does nothing before a target exists.

| Domain | Commands |
|---|---|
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
DOM.getBoxModel (real getBoundingClientRect geometry; Chrome's error under display:none from #4684, 12280)
DOM.scrollIntoViewIfNeeded
DOM.performSearch            DOM.getSearchResults        DOM.discardSearchResults
DOM.requestChildNodes
DOM.getFrameOwner            DOM.getOuterHTML            DOM.requestNode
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
LP.getMarkdown               LP.configureLoading {beacon}, {media} (#5004, 12952)
DOM.getNodeForLocation (#5115, 13167, in 1.0.9)          Page.disable
LP.dump {format, withFrames} (withFrames #4657, 12166: html only, inlines each iframe's document, nested ones too)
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
```

## Constraints the driver must preserve

- **Navigation:** Keep the readyState fallback. Page.loadEventFired can be absent. Neither it nor Page.domContentEventFired identifies the frame, and both fire for iframes. Match the root frame on `frameStoppedLoading` or `lifecycleEvent`. From #5022 (13027, 1.0.8), fragment visits emit only `navigatedWithinDocument` with no loaderId in the reply. Match the requested URL too or the wait costs 2 s. Clicks need navigation start and document readiness even after Turbo idle. Deferred and module scripts can run after `interactive`, so require `complete` or proof of DOMContentLoaded in navigation timing. Refused, DNS, TLS and unsafe-port navigations commit an error page at the failed URL. Cancellation keeps the old document.
- **History:** The floor supports same-document Page.navigateToHistoryEntry. Keep history.back/forward until a switch is validated. Read URLs from location because frame events can miss changes.
- **Frames:** `callFunctionOn` executes in the context its object handle belongs to. A same-origin frame is reached from the `<iframe>` handle (top context): node JS uses `this.ownerDocument/defaultView`, frame scripts compile through the frame's own eval while accepting top-context handles. A cross-origin iframe has a null `contentDocument`, no `contentWindow.eval`, and its own `frameElement` throws "no access" up to 12605, null from #4831 (12606, ours) as in Chrome; SEND_KEYS_FOCUS_JS's `frameOf` try/catch takes both. From #4778 (12515) other cross-origin property access throws SecurityError. It still gets its own default execution context (`auxData.frameId` = `DOM.describeNode(iframe).node.frameId`), and a `document` handle evaluated there runs finds, scripts and node operations in the frame (verified 2026-11-28 on 1.0.5, 1.0.6, nightly 12585): `Browser#in_frame_scope` falls back to it on `CROSS_ORIGIN_FRAME_MARKER` or the cross-world argument error, and `focus_unreachable_frames` focuses the `<iframe>` from the parent before typing. #4192's listener-world fix does not establish that the same-origin constraint changed or resolve issue #3833.
- **Node handles:** old-document `this` can raise NoExecutionContextError; old nodes passed as arguments can raise a cross-world error mapped to NodeNotFoundError. Only actual nodes have subtype node; ordinary objects serialize by value and cyclic values can be refused.
- **Modals:** form method=dialog closes the ancestor dialog without navigation; a closed dialog subtree is invisible, which the Spree/Turbo confirm flow depends on. Use LP.handleJavaScriptDialog before the action. Page.handleJavaScriptDialog deliberately errors. One pre-arm slot is consumed once; do not raise from the event-dispatch thread.
- **Resources:** CLI resource loading defaults off. Process passes `--load-resources stylesheet` (+ image when requested); create_page sends LP.configureLoading with subFrame/worker true. Keep iframe/worker configuration on the existing per-context CDP path; the frame-loading/build-args tests prevent CLI/CDP drift. `subFrame: false` is not a cheap middle ground: the iframe gets an about:blank window whose HTTP and WebSocket requests are all refused.
- **External CSS:** loaded synchronously into the cascade; a sheet over 4 MiB is dropped whole. A large development sheet can expose normally hidden menus. Up to 12701 a `<link>`'s `media` attribute is ignored, so a `media="print"` sheet applies on screen; from #4887 (12702) it applies only when its media matches. Up to 12790 only a `rel` of exactly `stylesheet` loads a sheet, so VitePress's `rel="preload stylesheet"` pages get no CSS and show their hidden menus; from #4921 (12791) `rel` is a case-insensitive keyword list.
- **Viewport:** Emulation changes innerWidth/Height, matchMedia and layout metrics. From #5138 (13283), changing a tracked media query also invalidates the stylesheet cascade. Older builds need a visit after resizing. Keep the 1920×1080 default to preserve media branches.
- **Hit testing:** Check the owning frame and descend shadow roots from outside in. Native shadow visibility excludes unslotted light DOM and replaced fallback content. On the floor an empty following block can obscure an absolutely positioned sibling (#4371). CLICK_JS skips hit testing.
- **Styles/text:** Keep native checkVisibility for UA rules and stylesheets. The floor drops @supports, leaves var() unresolved and ignores capitalize (see version thresholds below). From #5181 (13309), broader computed styles are always on. Keep passing `computedstyle` for builds 12854–13308 and releases 1.0.8–1.0.9. Newer builds accept and ignore it. Screenshots use text layout through 1.0.5 and approximate layout from #4734 (12387).
- **Emulation stubs:** `Emulation.setTimezoneOverride` needs a dedicated process and `--cdp-allow-timezone-override` because ICU is process-wide. Gate the flag at 12374 / 1.0.6 (#4701). Older binaries reject the flag and silently ignore the command. An empty id or disposal restores the zone. The launch option sets TZ. A refused Mozilla UA also returns success, so retain `network.rb#check_user_agent!` even with Log warnings (#4933, 12819). Accepted overrides change both the request and navigator until disposal. An empty UA sets an empty string before 13068 and clears the override thereafter (#5074).
- **Scrolling:** Element-target scroll_to uses scrollIntoView. Coordinate and named-position scrolling and scroll_by remain no-ops. From #5196 (13313), non-root scrollers include padding and contained absolute boxes in their extents and clamp offsets. Keep the general scroll skip.
- **Pointer focus:** untrusted mousedown does not focus; CLICK_JS must focus the enabled target (labels resolve to controls, contenteditable to the editing host), or blur when appropriate. A non-focusable send_keys target must blur the previous field.
- **Typing:** a US-layout character goes out as keyDown (with `text`) + keyUp so keydown/keypress/keyup fire; Lightpanda inserts the keyDown's text itself. A `"\n"` is the Enter key (text `"\r"`), as chromedriver and Ferrum type it: newline in a textarea, paragraph in an editing host, implicit submission in an input (verified 2026-11-25 on 1.0.5). Other characters stay on Input.insertText (`input` only). Keys follow the chain of focused `<iframe>` elements (`user_input.zig#focusedFrame`): `focus()` on a `<body>` editing host does not focus its iframe, so SEND_KEYS_FOCUS_JS focuses each owning iframe itself (`key_listeners_test.rb`).
- **Text caret:** Input.insertText inserts at the caret; SEND_KEYS_FOCUS_JS moves it to the end only for a newly focused field. Preserve an already-focused caret. Ctrl/Meta chords omit text to avoid inserting stray characters; use keyDown, not rawKeyDown.
- **Keyboard:** trusted Enter/Space can activate controls; cancelled keypress suppresses Enter submit. Backspace/Delete emit beforeinput/input; blur/Enter commits change. Keys within frames target the frame's active field. JS-written values do not satisfy user-edited tooShort/tooLong validation. Selecting a disabled option is legal in native IDL, so SELECT_OPTION_JS must reject it.
- **Contenteditable:** Keep predicates.js#contentEditableState for SVG (no native getter) and pointerFocusTarget (needs own state before inheritance). designMode makes body the editing host. Trusted text, deletion, Ctrl+A, Enter and Shift+Enter work. Focus collapses to the start unless the selection is already inside. Node#set writes innerHTML.
- **Errors:** page_errors stays separate from console_logs. `consoleAPICalled`/`exceptionThrown` `timestamp` is whole seconds since boot through 1.0.9 and epoch milliseconds from #5135 (13195). Keep `received_at` for Selenium LogEntry across supported versions. Runtime.exceptionThrown is absent when page error is cancelled, for handled same-tick rejections and for driver Runtime failures. No stackTrace; line/column are zero-based; rejections have 0/0 and no URL. Console object arguments have descriptions but no value; keep primitive sentinels and console_arg_text fallback. From 13112/13114 (#4730, #4788) an uncaught error from a no-cors cross-origin classic script reaches the page as "Script error." (muted, per spec), while `Runtime.exceptionThrown` keeps the real message and location, as in Chrome.
- **Network:** redirects repeat requestId with redirectResponse and no intermediate responseReceived. Close each previous hop and resolve responses onto the last open entry, or idle waits strand pending traffic. Cross-origin hops drop Authorization; response names are lowercase. Worker fetches count in page traffic. From #5136 (13213), request.url and response.url omit fragments. Only request.urlFragment carries the hash. Exchange reads request.url directly, so a visit to /probe#hash records /probe on 13271 and /probe#hash on 1.0.9.
- **Headers/CORS:** fixed Sec-Ch-Ua outranks CLI, then CDP, script and defaults. Mozilla-containing UA overrides are rejected. CORS is on by default; keep it. Blocked requests emit loadingFailed/CorsBlocked without a response; the traffic entry must close. Fetch/XHR hide cross-origin response headers not listed in Access-Control-Expose-Headers. Preflight cache survives context reset.
- **Cookies:** insecure SameSite=None is refused with success:false; invalid names/values raise -32602. Unspecified SameSite is Lax and omitted from output; legacy stores may need None stripped from insecure cookies. Domain without a leading dot is host-only; HTTPS URL forces Secure. deleteCookies ignores partitionKey. A cross-site subrequest's response can only set SameSite=None cookies; Lax/Strict need a same-site request or a top-level navigation (Chrome parity).
- **Reset/teardown:** dispose the context before clearing Network enabled state; replies route by command id, not sessionId. Keep quit_all's socket close before SIGTERM and TERM→3s→KILL escalation for crash/GC paths. CDP blocklists and disabled cache can survive context disposal through 1.0.9. From #5143 (13246) disposal restores the configured blocklist and re-enables cache. New contexts start online.
- **Files/downloads:** DOM.setFileInputFiles reads browser-host paths. CLICK_JS avoids a second navigation that would cancel a download. MIME alone does not trigger one. From #5224 (13368), completed disk downloads report `Browser.downloadProgress.filePath`. Keep deriving the path from the start event for older builds, including 1.0.10-rc1.
- **Drag:** hidden upload input belongs in the dropzone's document; fire dragenter→dragover→drop. HTML5 drag_to ends with drop OR dragleave, never both. A non-HTML5 drag_to drives trusted `Input.dispatchMouseEvent` press/moves/release between the two centers (`node.rb#pointer_drag_to`); `LEGACY_DRAG_CHECK_JS` releases its probe mousedown, or jQuery UI starts dragging from 0,0. `dispatchMouseEvent` ignores `modifiers` up to 1.0.6, so drop modifiers reach a pointer drag only from #4851 (12625, ours; in 1.0.7), which `pointer_drag_to` already sends; `drag_by` remains unsupported. Input.dispatchDragEvent does not yet support files/native dragstart and does not replace this path.

## Floor behavior that surprises Chrome-trained readers

- `showModal()` on an already-modal dialog is a no-op (no InvalidStateError) and `close` is queued.
- `navigator.sendBeacon` sends nothing: the gem enables no `beacon` resource loading.
- An unsized iframe is 300×150 and is its own viewport, so isObscured reports content below 150px as obscured, as Chrome does.
- Runtime.exceptionThrown lines are document-relative for parser-inserted inline scripts; dynamic, document.write and `sourceURL` scripts stay script-relative.
- CSS animation events require `--experimental-features animation`. Gem-managed browsers enable it and `serviceworker` on all supported versions. External servers need their own flags. Infinite animations never emit animationend.
- Trusted mouse events stop at the first disabled form control in the path. CLICK_JS dispatches untrusted events, so it is unaffected.

## Behavior above the floor (12015)

Release 1.0.5 (12297). Validated 2026-11-20 on macOS arm64 (810 Minitest runs, shared suite green, skip audit 0/43).

- `elementFromPoint` and trusted mouse input skip `inert` subtrees (#4548, 12019), so isObscured stops reporting an inert overlay as covering what is beneath it (Chrome parity).
- `xhr.upload` dispatches `loadstart`/`progress`/`load`/`loadend` (or `error`/`abort`/`timeout`) (#4529, ours, 12116); below it a page waiting on upload progress never saw the upload finish.
- Style invalidation is selective (#4583, 12029, then #4610–#4641, extended to layout caches by #4651, 12226): an attribute write clears the style cache only when a stylesheet selector names that attribute, and DOM insertion/removal invalidates the parent's subtree unless `:has`/`:empty`/form pseudo-classes reach further. An `isVisible` that stays stale after a DOM mutation on a nightly but not on 1.0.4 is an upstream invalidation bug, not a predicate bug.
- Navigation API `NavigateEvent.intercept()` (#4243, 12199) keeps an intercepted cross-document navigation in the document: a same-document commit that emits only `Page.navigatedWithinDocument`, never `frameStartedNavigating`, so the click sniff sees no navigation, as for `pushState`.
- Layout rewrite (#4650, 12212): box tops follow block flow and `position: absolute/relative`, heights follow content (a text line is 20px; an empty block keeps a fallback height, #4679 open) instead of the 5px-per-element stack, and widths are text-aware. isObscured, `wait_for_stop_moving`, HTML5_DRAG_JS and `DOM.getBoxModel` see other rects than on 1.0.4.
- `display: grid` layout, and text wraps at the computed width rather than only an explicit one (#4673, 12238); `em`/`rem`/basic `calc()` lengths (#4692, 12263) and `min-height`/`max-height` (#4693, 12266). Rects shift again.
- Hit testing layers paint order (#4689, 12260): a positioned box and its subtree win over the normal flow even earlier in the tree, a negative `z-index` loses to it; other `z-index` values counted as `auto` until #4767 (12436), which orders hit testing by every `z-index`. Within a layer the last element in tree order still wins. It clears #4371's symptom: on the issue's page the empty `#out` block still overlaps `#knob` on 1.0.5, but `elementFromPoint` returns the knob and `#knob.obscured?` is false (true on 1.0.4; verified 2026-11-20).

Release 1.0.6 (12298–12447). Validated 2026-11-28 on macOS arm64 (823 Minitest runs, shared suite green, skip audit 0/43).

- Rules inside `@supports` apply (#4708, ours, 12324); 1.0.5 still drops them.
- `navigator.clipboard.readText`/`writeText` exist (#4728, 12347), on a text buffer per CDP connection, never the system clipboard, kept across navigations. `writeText` succeeds unless `clipboard-write` is denied; `readText` rejects with NotAllowedError unless `Browser.grantPermissions` granted `clipboard-read`, which the gem never sends. Below it a copy button calling `writeText` threw.
- Layout adds padding and `box-sizing` (#4725/#4726, 12342–12344), sizes `html`/`body` from a declared height (#4724, 12354; `html`'s percentage is of the viewport), counts text between flex items as an item (#4735, 12358), moves boxes by `margin-left`/`margin-right` (`margin: 0 auto` centers, #4744, 12414) and separates flex items by `gap` (#4746, 12419). The root box now takes the viewport width instead of a hard-coded 1920 (#4746), so `window_size` moves layout as well as `innerWidth`. Rects shift again.
- `Access-Control-Allow-Headers: *` also covers `Authorization` (#4729, 12377), as every browser does against the spec.
- `getComputedStyle().display` reports the value stylesheets set (#4762, 12427). A fixed or absolute box with `top` and `bottom` takes its height from both (#4765, 12434), closing #4263 (fixed inset overlays). Hit testing orders by every `z-index` (#4767, 12436).

Release 1.0.7 (12448–12734). Gem #380 validated the official macOS arm64 binary before pinning it (918 Minitest runs, shared suite green). A targeted audit on 2026-12-06 passed the three legacy `drag_to` modifier examples and the datalist selection example on 1.0.7. All four failed on 1.0.4. Gem #392 now runs them from release 1.0.7 or build 12734.

- IntersectionObserver keeps every observation and re-checks it against layout geometry (#4772, 12451): an element that moves or scrolls into the viewport now fires later, where it used to get one entry and no more. Turbo lazy frames (`loading="lazy"`) ride this path. ResizeObserver honors `box` and fires on content changes (#4770, 12453). Both deliver on one rendering task (#4803, 12548), every 5 ms slowing to 100 ms, that doesn't hold the page from being done; the use-after-free it introduced (ResizeObserver callbacks queueing microtasks) is fixed by #4829 (12587).
- A property read resolves `var(--x)` (#4781, 12520), so `display: var(--d)` hides and Tailwind 4 utilities apply; `getComputedStyle` still returns unsubstituted values for properties the style manager doesn't track. `text-transform: capitalize` applies to innerText, and form controls default to `none` (#4779, 12497).
- Vertical margins move boxes (#4793, 12505), and a preserved newline in `white-space: pre*` text ends a line box (#4826, 12597). Rects shift again.
- An iframe's `name` names its window: `window.name`, `frames[name]` and `window[name]` (#4769, 12523). `:modal` matches a `showModal()` dialog (#4807, 12530). Clicking an indeterminate checkbox clears `indeterminate` (#4784, 12526).
- An object kept from a frame whose document navigated holds a realm handle and returns null once that realm is gone, instead of using the destroyed context (#4639, 12491).
- `document.timeline` exists (#4791, 12546): React/Next hydration that reads `document.timeline.currentTime` stopped throwing. A no-op WebGL context is opt-in behind `--experimental-features webgl` (#4752, 12541).
- An iframe whose queued navigation is still pending when its parent navigates no longer crashes the browser (#4822, 12574: the navigation was released twice). XHR `responseText` drops a leading UTF-8 BOM (#4810, 12577), so jQuery/axios JSON from servers that write one parses. SVG elements have `tabIndex` (#4815, 12579), so focus-trap libraries order SVG icons as Chrome does.
- `FormData.delete()`/`set()` keep entry order, `set()` replacing the first match in place (#4840, 12603): htmx's `hx-params`/`hx-include` edits no longer reorder fields a server reads by position (Rack `items[][…]`).
- `document.execCommand` `bold`/`italic`/`underline`/`strikeThrough` format a selection in an editing host, with `queryCommandState` and `formatBold`… `input` events (#4833, ours, 12610); other formatting commands (`insertHTML`, `formatBlock`, lists, `createLink`) still return `false`.
- innerText breaks lines by computed `display`, not by tag (#4889, 12683, closing #4298): `visible_text` newlines now match Chrome for a `display: block` span or an inline `div`.
- `@container` size queries apply in the cascade (#4796, 12674), so a `display` toggled inside one no longer stays at its default. `<link media>` is honored (#4887, 12702, see External CSS).
- Deferred module graphs are fetched before V8 instantiates them (#4867, ours, 12708): an already-due timer no longer runs between a deferred module and its static imports (Campfire drafts restored before the editor upgraded).
- Layout: a zero flex basis is honored (#4866, ours, 12634), a textarea defaults to `inline-block` (#4861, ours, 12631), `HTMLDataListElement.options` exists (#4850, ours, 12621). Rects shift again.
- `Input.dispatchMouseEvent` honors `modifiers` (#4851, ours, 12625; see Drag) and `Input.dispatchKeyEvent` passes `autoRepeat` to `KeyboardEvent.repeat` (#4892, 12724; the gem never sets it).
- XHR decodes `responseText` with the declared charset (#4858, 12662).

Release 1.0.8 (12735–13033). Validated 2026-12-11 on macOS arm64 before pinning it (934 Minitest runs, shared suite green, skip audit 2/10: both `#all with obscured filter … outside the viewport` examples, now run from 1.0.8 / build 13033).

- ResizeObserver handles viewport resize through CDP (#4918, 12762), and `<link rel>` is a keyword list (#4921, 12791). Web Locks drops pending requests when their realm navigates away (#4821, 12780).
- Flex items position on wrapped rows with per-line heights (#4865, 12799); flex grow still distributes space across the row. Hit testing honors overflow clips (#4915, 12801). An element's scroll moves its contents, and `scrollIntoView`/CDP `DOM.scrollIntoViewIfNeeded` scroll ancestor containers (#4928, 12840). `scrollIntoView` honors block alignment and container inline alignment. Verified center alignment in a nested scroller on 12925 (1.0.7 left its scrollTop at 0). Keep the HTML5 drag centering helper for the floor.
- `--experimental-features computedstyle` enables broader, inherited stylesheet reads and variable resolution in `getComputedStyle` (#4935, 12854). The gem enables this flag on 1.0.8 and nightlies from 12854 (#393). One stylesheet color read returned its authored RGB with the flag and default black without it on 12925. Color assertions involving shorthands and geometry still need case-specific verification.
- `:has()` specificity excludes its generated anchor (#4982, 12915). CSS `:hover` matches the native pointer target and its flat-tree ancestors, including a containing iframe (#4984, 12925). Verified that `driver.browser.mouse.move` reveals an ancestor's CSS tooltip on 12925. `Node#hover` moves the native pointer using the target's CDP content quad. A hidden target or missing quad raises `MouseEventFailed` so Capybara can retry.
- A non-empty HTTP media source gets a simulated five-second timeline and metadata events (#4983, 12913). Playback advances the simulated clock to `ended`. Embedded WAV data keeps its measured duration.
- XHR honors `overrideMimeType` charsets and uses the document charset for document responses (#4907/#4909/#4908, 12742/12751/12817). In-flight `abort()` dispatches its events at DONE, then resets to UNSENT. Aborting after completion resets the response without redispatching events (#4959, 12908).
- Popover invokers (`popovertarget`/`commandfor`) activate on dispatched mouse clicks (#4974, ours, 12940), so CLICK_JS opens and toggles popovers (real-apps cause `advent-popover-invoker`).
- An empty `href`/`src` reflects as the document's URL (#5044, 13015), so `Node#[]` resolves `href=""` as Chrome does. innerText skips a shadow host's unrendered light children (#5046, 13017).
- `Input.dispatchKeyEvent` targets the focused element inside a shadow root instead of its host (#5054, 13030), so `send_keys` reaches web-component inputs.
- Hit testing puts an in-flow child of a positioned `z-index: auto` box below that box's positioned descendants (#5043, 13013), so a later `<label>` no longer obscures a custom checkbox. Layout: default sizes for text controls (#5010, 12964), flex-grow from the base size (#5040, 13007), `display: contents` children in their flex line (#5006, 12956). Rects shift again.
- The `Cookie` header in `Network.requestWillBeSent` keeps its last character (#5012, 12978).

Release 1.0.9 (13186). Validated 2026-12-15 on macOS arm64 (934 Minitest runs, shared suite green, skip audit 0/8). The [real-app run](https://github.com/navidemad/capybara-lightpanda/actions/runs/49549689297) had five Solidus failures, three Advent failures and one GoodJob failure. [Forem passed after #406](https://github.com/navidemad/capybara-lightpanda/actions/runs/49551258371).

- Per-session Network and Runtime events (#5035, 13035; #5076, 13085; see Multi-target CDP). Muted cross-origin script errors (#4730/#4788, 13112/13114; see Errors). An empty UA override clears it (#5074, 13068).
- Pointer Capture API (#5093, 13148, closes #4568) directs pointer input to the capture target, enabling GoodJob chart drags. Both chart drag examples pass on the 1.0.9 pin.
- Shadow trees match only their own stylesheets, with `:host` (#5066, 13072; #5090, 13124), and `adoptedStyleSheets` apply (#5086, 13120): visibility inside web components follows their own CSS. `innerHTML` inserting `<style>`/`<link>` now applies and loads them (#5060, 13044).
- `<noscript>` and closed `<details>` content stay hidden under an author `display` (#5094, 13155); `content-visibility: hidden` and `hidden="until-found"` hide content from checkVisibility/innerText (#5097, 13136). Matches Chrome; `has_text?` can stop matching text a stale page showed.
- A timer-queued navigation holds `LP.waitUntil settled` (#5091, 13128). `rejectionhandled` carries the reason (#5080, 13079). `performance.mark`/`measure` exist (#5095, 13134). `select.item()`/`namedItem()`/`select[i]` (#5079, 13077).
- With `--experimental-features computedstyle`, `getComputedStyle` resolves `font-size` and lengths (#5092/#5101, 13130/13144) and `background-image` (#5063, 13048). The cascade honors `@layer` (#5077, 13165) and innerText preserves `white-space: pre-line` newlines (#5096, 13174).
- Page.getLayoutMetrics includes scroll offsets (#5120, 13169). Popups are separate pages (#5121, 13180) but do not yet announce their targets. The gem leaves experimental privatecache off.

1.0.10-rc1 (13365). On macOS arm64, all 936 Minitest cases and 1,435 active shared examples passed (2026-12-17). The skip audit forced the eight pending examples to run and all eight still failed. The live breakpoint and Solidus color-scheme examples passed on both RC1 and nightly 13395. Stable releases take a separate version check.

Capybara’s feature filters exclude another 89 examples before the skip audit. With those filters lifted on RC1, 30 passed (download 1/1, hover 3/3, spatial 6/8, scroll 8/16, windows 12/61). The CSV fixture uses an anchor with `download` and also passed on 1.0.4. All three hover examples passed on 1.0.8 and 1.0.9 and failed on 1.0.4 and 1.0.7.

The [Linux RC1 matrix](https://github.com/navidemad/capybara-lightpanda/actions/runs/50174515799) passed all five Solidus and three Advent examples that [failed on 1.0.9](https://github.com/navidemad/capybara-lightpanda/actions/runs/49556084797). GoodJob still expects a solid focus outline and gets none (#5197).

- From #5128 (13198), media queries match light and report no preference for reduced motion and contrast. Builds 12702–13197 honor link media but match neither color scheme, so Solidus loses both admin stylesheets. Emulation.setEmulatedMedia remains a no-op.
- From #4977 (13240), showModal() focuses the dialog’s autofocus field on both tested binaries. This lets the Advent gallery handle arrow keys.
- In contenteditable, Home/End reach hard line boundaries from #4978 (13334). Ctrl+Home/End reach the host boundaries on Linux and Windows only. The Advent comment and reply editors depend on Ctrl+End.
- Rule subjects can use `:focus-within` from #5184 (13339) and `:focus`/`:target` from #5217 (13372). The parent’s outline longhand after focusing its child worked on both binaries. Only the nightly applied the input’s `:focus` color and replaced the field value via the CDP selectAll command.
- Pending XHR and FileReader keep their JS properties across GC from #5208 (13363).
- Network.emulateNetworkConditions switched navigator.onLine to false on 13271 and reset restored it. 1.0.9 rejects offline mode. Download filenames from URLs and Content-Disposition are percent-decoded from #5141 (13211).
- From #5151 (13263), discovery reports popup targets with openerId and openerFrameId. Auto-attach can attach them. This does not add window switching to Driver.
- Element geometry can shift with shrink-to-fit wrapping (#5222, 13377), block flow through display:contents (#5226, 13379), loaded image dimensions (#5132, 13391) and clipped aspect-ratio boxes (#5240, 13399).
- Window methods such as setTimeout use the owning frame’s realm from #5223 (13397). This does not establish a change to CDP object handles or resolve #3833.

## Upstream open issues that affect this gem

| Issue | Impact | Description |
|---|---|---|
| #4371 | Hit testing | An empty block can obscure a positioned sibling on 1.0.4. Layered hit testing clears the symptom from 12260. |
| #4251 | Keyboard | Ctrl deletion/arrows do not perform word editing. |
| #5197 | Styles | `outline: 3px solid red` still computes to `none` on 1.0.10-rc1 and 13395. With [#5198](https://github.com/lightpanda-io/browser/pull/5198) and #5184 on Linux arm64, GoodJob passed focus but measured 32px against a 38px minimum. |
| #5171 | Isolation | Same-origin pages in one context share sessionStorage. Check before adding popup support. |
| #5203 | Popups | Attaching after load can leave a popup without a default context. |
| #5209 | Interception | The opener’s Fetch session can miss the first popup request on 1.0.9. Check before adding URL filters. |
| #5253 | Requests | `new Request(url).signal` was null on 1.0.9, 1.0.10-rc1 and 13395. Passing it to AbortSignal.any can fail before fetch. |
| #5192 | Memory | Long-lived SPAs can retain detached DOM nodes until page teardown. |

## CLI details that affect the gem

- Canonical flags are kebab-case, but snake_case aliases still parse; the gem's log_level remains valid.
- --cdp-max-message-size is an inbound WS byte cap (browser default 1 MiB, gem 100 MiB = `Client::WebSocket::MAX_MESSAGE_SIZE`, also the reader's limit). Over it, Lightpanda closes the socket with 1009 and no JSON-RPC error; `close_reason` names it.
- --http-header outranks CDP extra headers; --ca-cert/--ca-path replace the system trust store.
- --storage-engine sqlite backs IndexedDB, not localStorage/sessionStorage. Web Storage is session-local.
- LIGHTPANDA_DISABLE_TELEMETRY=true disables telemetry. Other optional flags belong in upstream CLI help, not this reference.
