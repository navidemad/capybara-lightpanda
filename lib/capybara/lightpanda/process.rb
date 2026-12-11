# frozen_string_literal: true

require "open3"

module Capybara
  module Lightpanda
    class Process
      READY_PATTERN = /server running.*address\s*=\s*(\d+\.\d+\.\d+\.\d+:\d+)/m
      ADDRESS_IN_USE_PATTERN = /err=AddressInUse/

      # Seconds to wait for a graceful SIGTERM before escalating to SIGKILL in
      # `stop` / the GC finalizer. Lightpanda absorbs a *single* SIGTERM while a
      # CDP connection is still live (graceful shutdown blocks on the connection
      # worker — see .claude/rules/lightpanda-io.md limitation #7B). The PRIMARY
      # fix is gem-side: Browser closes the CDP WebSocket before SIGTERM at exit
      # (Browser.quit_all via at_exit), so SIGTERM lands after EOF and teardown is
      # instant. This escalation is the BACKSTOP for crash / GC-abandon paths the
      # at_exit can't reach — without it, a SIGTERM left to the finalizer (which
      # can't close the WS) blocked Process.wait forever (the 45-min
      # `rake test:all` hang). NOT the same as #2507/#2509 (telemetry curl-multi),
      # which the gem never hits because it disables telemetry.
      STOP_GRACE_SECONDS = 3

      # Floor for the cookie/navigation/redirect/modal/keyboard/css/forms/dispatch/
      # xpath/history/iframe-context/dialog fixes the gem now relies on:
      # PR #2255 (Network.clearBrowserCookies empty params + Network.getAllCookies),
      # PR #2257 (window.location.pathname/.search assignment triggers navigation),
      # PR #2265 (URL fragment inherited across fragment-less redirect),
      # PR #2261 (LP.handleJavaScriptDialog pre-arm), PR #2283 (Referer on
      # cross-page nav), PR #2292 (KeyboardEvent.keyCode/charCode), PR #2294
      # (UA stylesheet display:none for HEAD/SCRIPT/STYLE/NOSCRIPT/TEMPLATE/
      # TITLE/[type=hidden]), PR #2308 (textarea LF→CRLF), PR #2312 (<input
      # type=image> click submits form), PR #2315 (:disabled honors fieldset/
      # optgroup ancestors), PR #2322 (LP dialog defaultText fallback when
      # promptText is null), PR #2324 (<label> click runs activation behavior
      # on labeled control), PR #2286 (HTML constraint validation API:
      # el.validity, validationMessage, checkValidity, reportValidity),
      # PR #2342 (<summary> click toggles parent <details>.open),
      # PR #2352 (HTMLInputElement.pattern + patternMismatch via V8 RegExp),
      # PR #2368 (events: report listener exceptions instead of halting
      # dispatch — load-bearing for the gem's JS bundle dispatch assumptions),
      # PR #2289 (Page.getNavigationHistory + Page.navigateToHistoryEntry —
      # Browser#back / #forward deliberately keep history.back()/forward() in
      # the page: navigateToHistoryEntry reloaded pushState entries until #3903,
      # and a switch has not been validated), PR #2305 (XPath 1.0: Document.evaluate,
      # XPathResult, XPathEvaluator, XPathExpression — lets us drop the
      # ~700 LOC XPath polyfill in javascripts/index.js),
      # PR #2431 (cdp: remove duplicate Page.frameNavigated emission + reuse
      # child frame's V8 context — fixes issue #2400 iframe contextId churn,
      # lets us drop Browser#find_in_frame's refresh_frame_stack! rescue),
      # PR #2445 (cdp: reset browser context arena on Target.disposeBrowserContext
      # — restores per-spec state hygiene during Driver#reset!, cures the
      # batch-mode pollution that PR #2431 alone exposed),
      # PR #2435 (dom: implement HTMLDialogElement.{show, showModal, close}
      # natively — load-bearing for the gem's HTMLDialogElement assumptions
      # after polyfills.js was deleted),
      # PR #2450 (forms: add enctype + 5 submitter form-* IDL accessors +
      # text/plain submission — lets us delete polyfills.js entirely; reads
      # of form.enctype / submitter.form{Action,Enctype,Method,NoValidate,
      # Target} now return spec-typed values natively),
      # PR #2478 (css: evaluate @media and matchMedia against viewport —
      # inline <style> @media blocks now apply declarations against the
      # hardcoded 1920×1080 viewport, and window.matchMedia(q).matches
      # returns spec-correct booleans. Lets _lightpanda.isVisible detect
      # inline-@media-gated hides via el.checkVisibility() without any
      # gem-side workaround),
      # PR #2487 (css: external <link rel="stylesheet"> fetch behind a CLI
      # flag — build_args passes it unconditionally, so the floor MUST include
      # the build that introduced it; since #3305 (8946) the spelling is
      # `--load-resources stylesheet`, see the 2026-09-06 bump),
      # PR #2498 (StyleManager: author display rule beats UA [hidden] — fixes
      # the Stimulus/Alpine dropdown ElementNotFound),
      # PR #2635 (dom: DOM.setFileInputFiles backs input.files + fires change
      # for <input type=file>) AND PR #2654 (forms: encode file inputs as
      # multipart/form-data on submit — filename + Content-Type + bytes per
      # RFC 7578). Both halves are required for attach_file to upload end-to-end:
      # #2635 populates the FileList, #2654 makes form submission carry the
      # bytes. Node#fill_input's `when "file"` branch calls
      # Browser#set_file_input_files, so the floor MUST include the #2654 build;
      # on builds 6625–6671 the file attaches but the form submits empty.
      # NOTE: the gem's teardown hang is the live-CDP-connection SIGTERM hang
      # (limitation #7B) — telemetry-independent, present on 6353 AND on the #2509
      # fix build, handled by the at_exit WS-close plus the SIGKILL backstop
      # above. It is NOT #2507 (telemetry curl-multi, fixed by #2509): the gem
      # disables telemetry, so it never creates the curl multi #2507 needs. Keep
      # both teardown defenses even after #2511 (the variant-B fix, MERGED in
      # build 6371) lands in a nightly.
      # Build 6672 = the #2654 merge (22d1c5ec, 2026-06-08) — the first commit
      # carrying both file-upload halves.
      # PR #2671 (DataTransfer / DataTransferItem / DataTransferItemList +
      # DragEvent, merged 2026-06-10) provides the APIs Node#drop's DROP_JS
      # assembles its payload from; on builds without it the drop JS raises
      # "DataTransfer is not defined".
      # Build 6699 = the #2671 merge (d1f4c409, 2026-06-10) — the Node#drop
      # DataTransfer floor. (The prior 6672 file-upload floor — and 6353
      # before it — are subsumed.)
      # PR #2708 (document fires readystatechange on readiness changes,
      # merged 2026-06-12) made the index.js readystatechange re-dispatch
      # shim redundant, so it was removed — on builds without #2708 Turbo's
      # PageObserver never reaches pageLoaded() and turbo:load never fires.
      # Build 6736 carried the #2708 merge.
      # PR #2722 (Browser.setDownloadBehavior streams Content-Disposition:
      # attachment responses to disk under downloadPath + emits
      # Browser.downloadWillBegin / downloadProgress, merged 2026-06-19) backs
      # the Downloads tracker (downloads.rb) wired in Browser#create_page. On
      # builds < 7545 setDownloadBehavior is a bare success no-op — every
      # download would silently never be written to disk — so the floor MUST
      # include it. Note Lightpanda triggers downloads on Content-Disposition:
      # attachment, NOT by MIME type (a text/csv response without that header
      # is rendered as a normal navigation), which is why Capybara's
      # MIME-triggered :download shared spec stays in capybara_skip.
      # Build 7545 = the #2722 merge (a808386c).
      # PR #2785 (build 7550, improve innerText + outerText) AND PR #2795
      # (build 7571, innerText uses StyleManager visibility) make native
      # Element.innerText implement the HTML rendered-text collection steps —
      # block line breaks + skipping display:none descendants. The
      # _lightpanda.visibleText predicate (predicates.js) now delegates the
      # rendered-text collection to native innerText (keeping only a visibility
      # gate + ShadowRoot fragment walk), so the floor MUST include #2795; on
      # builds < 7571 innerText returns textContent verbatim (no block breaks,
      # leaks display:none text).
      # Build 7571 = the #2795 merge (48ed689c).
      # PR #2719 (css: apply @layer block rules to the cascade, merged
      # 2026-07-17) makes StyleManager rank `@layer` rules correctly. Before it,
      # a rule inside an `@layer` block was dropped from the cascade entirely,
      # so an element hidden by an `@layer` `display: none` — the default shape
      # of Tailwind v4's generated CSS — reported `checkVisibility() === true`.
      # `_lightpanda.isVisible` (predicates.js) terminates in checkVisibility(),
      # so on builds < 8160 Capybara believes such elements are visible and acts
      # on them: clicks land on hidden nodes and `assert_no_selector` passes for
      # visible ones. That is a wrong-answer bug rather than an exception, which
      # is exactly the kind users can't diagnose, so the floor MUST include it.
      # Build 8160 = the #2719 merge (b19b5725).
      # PR #2983 (css: respect @layer priority, merged 2026-07-24) is the second
      # half of that same fix and the reason 8160 is NOT sufficient. #2719 only
      # made rules inside an `@layer` block *participate* in the cascade; it
      # ranked them by specificity + document order alone. #2983 widened
      # VisibilityRule.priority to carry a 12-bit layer rank, so layer order
      # finally beats specificity as the spec requires. On builds 8160–8280 a
      # page whose layers disagree about `display` resolves to the wrong rule —
      # Tailwind v4's `@layer utilities` losing to `@layer base` is the common
      # shape — and `_lightpanda.isVisible` (predicates.js) terminates in
      # checkVisibility(), so Capybara again believes hidden elements are
      # visible. Same undiagnosable wrong-answer class as #2719 itself, so the
      # floor MUST include it.
      # Build 8281 = the #2983 merge (76e2e7e6).
      # PR #3015 (cdp: sanitize non-UTF-8 values, merged 2026-07-24) fixes
      # issue #2992: a legacy-encoded Content-Disposition filename made
      # Browser.downloadWillBegin emit `suggestedFilename` as a JSON array of
      # bytes instead of a string. Downloads#build_will_handler does
      # File.basename(params["suggestedFilename"].to_s), so below this build it
      # records a "[130, 160, ...]" basename and Driver#downloads hands back a
      # path that does not exist.
      # Build 8283 = the #3015 merge (8fbcc7e5).
      # PR #3054 (forms: close the ancestor dialog on method=dialog submission,
      # merged 2026-07-25) makes `<form method="dialog">` close its nearest
      # ancestor <dialog>, set returnValue from the submitter's IDL value, fire
      # close, and perform no navigation. Below it the submission falls through
      # to a GET navigation and the dialog stays open forever — which is the
      # <dialog>+Turbo-confirm idiom Spree 5's admin uses for every destroy
      # confirmation. There is no gem-side workaround to guard this: the only
      # defense is the floor.
      # Build 8311 = the #3054 merge (c917cadc).
      # PR #3058 (forms: include optgroup children in a select's list of
      # options, merged 2026-07-26) makes `<option>`s inside an `<optgroup>`
      # reachable through HTMLSelectElement (options / value / selectedIndex /
      # submission). Below it Capybara's `select` cannot find a grouped option
      # at all and there is no gem-side workaround — a plain ElementNotFound on
      # any grouped <select>. Build 8328 = the #3058 merge (c7182354).
      # PR #3080 (webapi: increase max timer count, merged 2026-07-29) lifts the
      # one-shot setTimeout cap 512 → 2048 (Airbnb-class pages schedule 600+);
      # below it timers past the cap are silently dropped and page JS stalls in
      # ways that read as Capybara timeouts. Build 8412 = the #3080 merge.
      # PR #3081 + #3082/#3085 (script load/error events; dynamic scripts whose
      # `src` is set via setAttribute, merged 2026-07-30) — below them an
      # inline script fired no load event, a throwing script still fired
      # `load`, and a setAttribute('src') script never loaded, which breaks
      # loader idioms (importmap shims, lazy widget bootstraps) that gate the
      # UI Capybara waits for. Builds 8414/8419.
      # PR #3087 (fix: potential UAF when an option's value is programmatically
      # set, merged 2026-07-30) — a use-after-free in exactly the path
      # `Node#select_option`/`Node#set` on a <select> drives, i.e. a browser
      # crash surfacing as DeadBrowserError mid-spec.
      # Build 8448 = the #3087 merge (6d824c88) — the binding floor of the
      # 2026-07-30 bump.
      # Subsumed by 8448, recorded so they are not re-derived: build 8298 made
      # Network.enable idempotent (the gem never hit it — the Notification is
      # per-BrowserContext and Network#enable's @enabled guard means one enable
      # per context), and build 8305 (#3048) derives scrollWidth/scrollHeight
      # from element content.
      # PR #2664 (Emulation.setDeviceMetricsOverride, build 7556) is subsumed:
      # Browser#set_viewport calls it on every create_page to honor the
      # `window_size` option. Note the override only reached
      # Page.getLayoutMetrics later (~build 8300); the gem does not depend on
      # that half, so it is NOT part of the floor.
      #
      # 2026-08-25 bump 8448 -> 8796: #3257 (HTMLElement.draggable IDL, build
      # 8793) and #3259 (MouseEvent coordinate getters floor to integers
      # Chrome-style, build 8796; PointerEvent stays fractional). The floor
      # guarantees native `.draggable`, so the drag scripts in node.rb read it
      # verbatim — the `_lightpanda.isDraggable` polyfill was retired with
      # this bump — and drag events carry integer clientX/Y (the shared spec
      # asserting that runs un-skipped). Build 8796 = the #3259 merge
      # (341a01570), which is also the 2026-08-25 nightly cut.
      #
      # 2026-08-26 bump 8796 -> 8875, four fixes the gem now asserts on:
      #   #3264 (8842) CDP Input.dispatchKeyEvent builds a *trusted*
      #     KeyboardEvent, so frame/user_input.zig fires `keypress` on
      #     printable/Enter keydowns and synthesizes a trusted PointerEvent
      #     click for Enter on <button>/<a href>/input[submit|button|reset|
      #     image] and Space-keyup on those plus checkbox/radio. That click is
      #     a real activation event (PointerEvent.Proto = MouseEvent), so
      #     Node#send_keys(:enter) submits/navigates and send_keys(:space)
      #     toggles a checkbox — both were no-ops below 8842. No gem code
      #     drives it; Keyboard never sends CDP `type: "char"`, so nothing
      #     double-fires. Pinned by test/features/keyboard_activation_test.rb.
      #   #3269 (8868) adds `dialog:not([open]) { display: none }` to the
      #     UA-stylesheet truth checkVisibility() and getComputedStyle().display
      #     share, so a closed <dialog> AND its subtree read as non-visible.
      #     Below 8868 Capybara matched text and controls inside a never-opened
      #     dialog. Pinned by test/features/upstream_bugs_test.rb (Bug #4).
      #   #3270 (8857) inline-style keyword matching in checkVisibility /
      #     getComputedStyle is case-insensitive for display / visibility /
      #     opacity / pointer-events, so `style="display: NONE"` hides.
      #     Feeds _lightpanda.isVisible. Pinned by visibility_keywords_test.rb.
      #   #3256 (8875) the CDP WS handshake accepts the exact lowercase
      #     `Host: localhost:<port>` form (bare `localhost`, `LOCALHOST:<port>`
      #     and `localhost.evil.com:<port>` still 403). Below 8875 only an IP
      #     literal passed, so a user-supplied `ws_url:` had to say 127.0.0.1.
      #     Pinned by test/features/ws_url_host_test.rb.
      # Build 8875 = the #3256 merge (f2169836e).
      #
      # 2026-09-06 bump 8875 -> 9058. The binding constraint is the lockstep
      # with MINIMUM_RELEASE below: 9058 is exactly `git rev-list --count
      # 0.4.0`, the newest tagged release, so this is as high as the nightly
      # floor can go without naming a release that does not exist. Two fixes
      # the gem now asserts on ride along:
      #   #3298 (8937) Backspace/Delete through CDP Input.dispatchKeyEvent
      #     actually edit an <input>/<textarea>: a trusted `beforeinput`
      #     (cancelable) then `input` with inputType deleteContentBackward /
      #     deleteContentForward, via the text_entry.zig mixin. Below 8937 the
      #     keys were dead, so Node#send_keys(:backspace) silently did nothing.
      #     Pinned by test/features/keyboard_editing_test.rb.
      #   #3305 (8946) renamed --enable-external-stylesheets to
      #     `--load-resources stylesheet` and --log-filter-scopes to
      #     --log-filter; build_args now passes the new spelling, which is a
      #     fatal UnknownOption below 8946. (The same PR flipped iframes and
      #     workers off by default — Browser#configure_loading re-enables them
      #     per BrowserContext, and did so before this bump.)
      #
      # 2026-10-03 bump 9058 -> 9994 (= release 1.0.0, the new lockstep cap).
      # Retired or ungated by it:
      #   #3375 (9071) option.selected deselects its siblings — SELECT_OPTION_JS
      #     dropped its `sel.value =` detour, which selected the FIRST option
      #     sharing a value rather than the one Capybara resolved.
      #   #3378 (9207) matchMedia `change` fires on a viewport override —
      #     viewport_test.rb's pin runs un-gated.
      #   #3414 / #3420 / #3422 / #3424 (9217-9234, ours) trusted
      #     `beforeinput` is cancelable; `.value =` moves the caret to the end;
      #     a child-text <textarea> can be selected; arrows/Home/End move the
      #     caret — the `send_keys should send special characters` skip is
      #     gone and keyboard_editing_test.rb pins all four.
      # Behavior changes the floor now guarantees, all compensated or
      # Chrome-parity: #3654 (9883) CORS enforced by default (blocked requests
      # end in Network.loadingFailed, which Network consumes); #3529 (9877)
      # SameSite=None without Secure refused (Cookies#set reports it);
      # #3702 (9968) click no longer focuses (CLICK_JS focuses itself).
      #
      # 2026-10-16 bump 9994 -> 10641 (= release 1.0.1, the new lockstep cap).
      # Retired or ungated by it:
      #   #3958 (10613, ours) Window and Document carry the GlobalEventHandlers
      #     `on*` attributes, so javascripts/event_handlers.js is gone — jQuery
      #     1.x sees `'onchange' in window` natively.
      #   #3940 (10536) a link to a non-fetchable scheme (mailto:, tel:) is a
      #     no-op that keeps the document, so CLICK_JS no longer cancels the
      #     click's default from a window listener.
      #   #3755 / #3849 (10049 / 10310, ours / upstream) exceptions from timers,
      #     rAF, inline handlers and microtasks reach `window.onerror`, so
      #     Browser#page_errors sees them; #3757 (10052) hides a closed
      #     [popover]; #3759 (10057) routes send_keys into an iframe; #3874
      #     (10366) Ctrl+A selects a field — upstream_fixes_test.rb runs them
      #     un-gated.
      #   #3763 (10239, ours) history traverses pushState entries in place;
      #     #3831 (10255) `window` serializes as CyclicObject, not a node;
      #     #3843 (10261) a failed navigation commits an error document — their
      #     tests drop the nightly_build branches.
      #   #3952 (10575) typed text fires `change` when committed by blur/Enter.
      # A `nightly_build` gate is nil on a release binary, so every such test
      # skipped on 1.0.1 although it carried the fix: ungate, don't re-gate.
      #
      # 2026-10-23 bump 10641 -> 10965 (= release 1.0.2, the new lockstep cap;
      # CSS nesting #3962 at 10976 and blank-page timers #4148 at 11012 stay
      # above it). Rides along:
      #   #4096 (10904) Runtime.exceptionThrown for unhandled rejections, and
      #     `unhandledrejection` no longer fires for a rejection handled in
      #     the same tick — errors.js stops reporting those false positives;
      #     page_errors_test.rb drops its nightly_build gate. With #4115
      #     (10910, an iframe's exception carries its context id) this
      #     unblocks the B19 swap off errors.js.
      #   #3997 (10685) the scheduler rework: a MessageChannel task loop no
      #     longer delays a pending fetch tenfold (#4042), which held
      #     wait_for_idle.
      #   #3658 (10657) client rects follow the scroll and
      #     DOM.scrollIntoViewIfNeeded is real — HTML5_DRAG_JS centers the
      #     drop target itself because scrollIntoView ignores `block`.
      #
      # 2026-11-05 bump 10965 -> 11647 (= release 1.0.3, the new lockstep cap;
      # the bad-port block #4430 at 11651, CORS exposed headers #4242 at 11663
      # and the x86_64 macOS CPU baseline #4450 at 11672 stay above it).
      # Retired or ungated by it:
      #   #4124 (11097) native anchor downloads — Node#click no longer asks a
      #     version gate before skipping its own navigation for a download
      #     link; that gate wanted release 1.1.0 although 1.0.3 carries it.
      # Rides along: CSS nesting #3962 (10976), blank-page timers #4148
      # (11012), ShadowRoot hit testing #4184 (11071), same-document
      # navigateToHistoryEntry #3903 (11113), native isContentEditable #4210
      # (11229), contenteditable Backspace/Delete/Ctrl+A #4415 (11610).
      #
      # 2026-11-16 bump 11647 -> 12015 (= release 1.0.4, the new lockstep cap;
      # inert-aware hit testing #4548 at 12019 and xhr.upload events #4529 at
      # 12116 stay above it). The reason: 1.0.3's x86_64-macos binary has no
      # CPU baseline and dies with SIGILL on the first HTTPS request on CPUs
      # without ADX (#4433); the baseline #4450 (11672) first ships in 1.0.4.
      # Rides along: bad-port block #4430 (11651), CORS exposed headers #4242
      # (11663), postMessage targetOrigin #4382 (11676), cross-site SameSite
      # cookies #4442 (11688), multi-target CDP #3945 (11844), apple_m1 CPU pin
      # #4533 (11915), readyState `interactive` before deferred scripts #4554
      # (11988), CSS animation events opt-in #4559 (11991). No version gate
      # sat between the two floors, so nothing is retired. Validated on the
      # 1.0.4 aarch64-macos binary: test:all and spec:shared:parallel green.
      MINIMUM_NIGHTLY_BUILD = Gem::Version.new("12015")

      # Lines of browser output #output keeps (ferrum keeps the same 100).
      OUTPUT_LINES = 100

      # Second, equivalent floor for the *release* channel.
      #
      # Tagged releases are built with `-Dversion=<tag>`, which resolves to a
      # plain semver with no pre-release tag — so `lightpanda version` prints a
      # bare "0.3.6" carrying no commit counter at all, and MINIMUM_NIGHTLY_BUILD
      # has nothing to compare against. Releases are cut from the same trunk, so
      # a release is acceptable exactly when its own commit count clears the
      # nightly floor. 1.0.4 (2026-11-13) is build 12015 — exactly the nightly
      # floor, which is no accident: the floor was raised *to* the release so
      # both channels gate the same commit. (1.0.3 = 11647 predates the
      # x86_64-macos CPU baseline the floor exists for.)
      #
      # INVARIANT: every MINIMUM_NIGHTLY_BUILD bump must also move this to the
      # first release containing that build (`git rev-list --count <tag>` in the
      # browser repo tells you). Leaving it behind would let the release channel
      # silently accept a binary the nightly channel rejects. Move
      # Binary::DEFAULT_VERSION with it: that is the release a fresh install
      # downloads, and it must clear this floor.
      MINIMUM_RELEASE = Gem::Version.new("1.0.4")

      # A release-candidate binary: "<x.y.z>-rc<N>.<git rev-list --count>+<hash>".
      # Captures the commit counter.
      RC_VERSION = /\A\d+\.\d+\.\d+-rc\d+\.(\d+)\+\h+\z/

      class << self
        # `lightpanda version` prints one of three shapes, and the gem supports
        # all of them so a suite can track nightly, try a release candidate or
        # pin a reproducible release:
        #
        #   "1.0.0-nightly.8285+de85a51d"  rolling nightly (also "dev.NNNN" for
        #                                  a locally compiled tree — same
        #                                  `git rev-list --count HEAD` counter,
        #                                  different label). Checked against
        #                                  MINIMUM_NIGHTLY_BUILD.
        #   "1.0.4-rc1.11801+1b60dcc7a"    a release candidate (tag x.y.z-rcN,
        #                                  upstream #4480). build.zig's
        #                                  resolveVersion enriches any
        #                                  pre-release tag with the same commit
        #                                  counter, so it is checked against
        #                                  MINIMUM_NIGHTLY_BUILD like a nightly
        #                                  — its x.y.z is the release it leads
        #                                  up to, not one that exists yet.
        #   "0.3.5"                        a tagged release: bare semver, no
        #                                  build metadata. Checked against
        #                                  MINIMUM_RELEASE.
        #
        # The release and RC forms are matched anchored, so a stray "1.2.3" or
        # "rc1.99999" inside some other string can never be mistaken for one.
        # Anything that matches none of the shapes stays a hard failure: a
        # version we cannot identify is never assumed to be new enough.
        #
        # Lives on the class, not the instance, because there are two ways to
        # learn a version and only one of them involves a Process: the spawn
        # path shells out to the binary, while an externally-managed browser
        # (`ws_url:`) is asked over CDP. `LP.version` returns the identical
        # string the CLI prints, so both channels share this one parser rather
        # than drifting apart — the drift being how `ws_url:` shipped with no
        # floor check at all.
        #
        # Returns [version, nightly_build, release]; exactly one of the latter
        # two is non-nil. The update hint is yielded rather than passed so the
        # caller's hint-building only runs on the failure path.
        def check_version!(raw)
          version = raw.to_s.strip

          if (build = version[/(?:nightly|dev)\.(\d+)/, 1] || version[RC_VERSION, 1])
            nightly_build = Gem::Version.new(build)
            return [version, nightly_build, nil] if nightly_build >= MINIMUM_NIGHTLY_BUILD
          elsif (tag = version[/\A\d+\.\d+\.\d+\z/])
            release = Gem::Version.new(tag)
            return [version, nil, release] if release >= MINIMUM_RELEASE
          end

          raise BinaryError,
                "Lightpanda #{version} is too old. " \
                "This gem requires nightly build >= #{MINIMUM_NIGHTLY_BUILD} " \
                "or release >= #{MINIMUM_RELEASE}. " \
                "Update: #{yield}"
        end
      end

      attr_reader :pid, :ws_url, :version, :nightly_build, :release

      def initialize(options)
        @options = options
        @pid = nil
        @ws_url = nil
        @version = nil
        @nightly_build = nil
        @release = nil
        @stdout_r = nil
        @stdout_w = nil
        @stderr_r = nil
        @stderr_w = nil
        @finalizer_registered = false
        @reaped = false
        @output = []
        @output_partial = {}
        @output_mutex = Mutex.new
      end

      # The last OUTPUT_LINES lines Lightpanda wrote to stdout/stderr, oldest
      # first, across restarts of this Process. Kept for diagnostics: a crash
      # or panic only ever shows up there, and from build 10783 so do page
      # errors (`page_error` scope, WARN). Mirrors ferrum's Process::Output.
      def output
        @output_mutex.synchronize { @output.dup }
      end

      def start
        binary_path = @options.browser_path || Binary.update

        raise BinaryNotFoundError, "Lightpanda binary not found" unless binary_path

        check_minimum_version(binary_path)
        attempt_start(binary_path)
      rescue PortInUseError
        kill_process_on_port(@options.port)
        attempt_start(binary_path)
      end

      # A reaped pid is never signalled: the kernel may already have handed it
      # (and its process group id) to an unrelated process. The finalizer is
      # disarmed for the same reason — left armed, it TERMed whatever owned the
      # stale pid whenever GC got round to this object.
      def stop
        return unless @pid

        begin
          self.class.send(:terminate, @pid) unless @reaped
        ensure
          # terminate reaps the child even when interrupted (see there), so
          # the finalizer can be disarmed: left armed on a reaped pid it would
          # TERM a stranger later.
          disarm_finalizer
          cleanup_pipes
          @pid = nil
        end
      end

      # A crashed Lightpanda is a zombie until someone reaps it, and `kill(0)`
      # succeeds on a zombie, so probing with a signal reported a dead browser
      # as alive and Browser#restart_process_if_dead never restarted it. Reap
      # instead: `waitpid(WNOHANG)` returns the pid once the child has exited.
      # ECHILD means it was already reaped elsewhere — gone either way.
      def alive?
        return false unless @pid
        return false if @reaped

        return true unless ::Process.wait(@pid, ::Process::WNOHANG)

        @reaped = true
        false
      rescue Errno::ECHILD
        @reaped = true
        false
      end

      private

      # Shells the floor check out to the binary. The ws_url path can't — see
      # Browser#check_remote_version, which feeds the same parser from CDP.
      def check_minimum_version(binary_path)
        version = Binary.executable_version!(binary_path)
        @version, @nightly_build, @release =
          self.class.check_version!(version) { Binary.update_hint(binary_path) }
      end

      def attempt_start(binary_path)
        @stdout_r, @stdout_w = IO.pipe
        @stderr_r, @stderr_w = IO.pipe

        @pid = spawn_process(binary_path)
        @reaped = false
        register_finalizer(@pid)

        @stdout_w.close
        @stderr_w.close

        wait_for_ready

        # Drain stderr/stdout to prevent pipe buffer from filling up
        # and blocking the Lightpanda process
        start_drain_thread
      end

      def start_drain_thread
        @drain_thread = Thread.new do
          ios = [@stdout_r, @stderr_r].compact
          loop do
            ready = IO.select(ios, nil, nil, 0.5)
            next unless ready

            ready[0].each do |io|
              record_output(io, io.read_nonblock(4096))
            rescue IO::WaitReadable
              # No data
            rescue EOFError
              ios.delete(io)
            end

            break if ios.empty?
          rescue IOError
            break
          end
        end
      end

      # Split per pipe so a line cut across two reads is kept whole, and a
      # stdout fragment never glues onto a stderr one.
      def record_output(io, chunk)
        text = chunk.dup.force_encoding(Encoding::UTF_8).scrub
        @output_mutex.synchronize do
          *lines, rest = "#{@output_partial[io]}#{text}".split("\n", -1)
          @output_partial[io] = rest
          @output.concat(lines)
          @output.shift(@output.size - OUTPUT_LINES) if @output.size > OUTPUT_LINES
        end
      end

      def spawn_process(binary_path)
        args = build_args

        ::Process.spawn(
          spawn_env,
          binary_path, *args,
          out: @stdout_w,
          err: @stderr_w,
          pgroup: true
        )
      end

      # TZ reaches the browser only: Process.spawn merges this hash into the
      # child's environment, so Ruby's own zone (and the app server's) is
      # untouched. See Options#timezone.
      def spawn_env
        env = { "LIGHTPANDA_DISABLE_TELEMETRY" => "true" }
        env["TZ"] = @options.timezone if @options.timezone
        env
      end

      def build_args
        base = [
          "serve",
          "--host",
          @options.host.to_s,
          "--port",
          @options.port.to_s,
          "--log_level",
          "info",
          # Raise the inbound CDP WebSocket message cap from Lightpanda's 1 MiB
          # default (Config.zig `cdp_max_message_size`) to 100 MiB, matching
          # Chrome's inbound DevTools buffer and our own receive limit
          # (Client::WebSocket::MAX_MESSAGE_SIZE). An inbound message over the cap is
          # dropped with WS close 1009 and NO JSON-RPC error — the whole CDP
          # connection dies (wishlist A44). The 1 MiB default already covers
          # axe-core (~553 KB), but larger injected bundles (jQuery + plugins,
          # instrumentation) via execute_script exceed it (Node#drop used to as
          # well, before files moved to DOM.setFileInputFiles). The reader
          # buffer grows lazily (16 KB at init),
          # so a high cap costs nothing until a big message actually arrives.
          # Flag added in PR #2760 (build 7441) — below the floor, so guaranteed.
          "--cdp-max-message-size",
          Client::WebSocket::MAX_MESSAGE_SIZE.to_s,
        ]
        # Sub-resource loading is one comma-separated `--load-resources` value
        # (Config.LoadResources is a packed struct the CLI parser fills from a
        # comma list — the flag is NOT repeatable). Every kind defaults OFF
        # since #3305 (build 8946).
        #   stylesheet — always on (PR #2487, build >= 6353) so linked CSS
        #     contributes to checkVisibility / getComputedStyle; see
        #     .claude/rules/lightpanda-io.md limitation #5. The spelling
        #     `--load-resources stylesheet` is a fatal UnknownOption below 8946,
        #     which the floor clears.
        #   image — opt-in (upstream #3230, build >= 8834): images never feed
        #     the DOM predicates, so the default spends no bandwidth on them.
        #     See Options#load_images.
        #   iframe / worker — deliberately NOT here. Browser#configure_loading
        #     re-enables both over CDP (LP.configureLoading) per BrowserContext.
        resources = ["stylesheet"]
        resources << "image" if @options.load_images
        base.push("--load-resources", resources.join(","))
        base.push("--cdp-allow-timezone-override") if runtime_timezone_override?
        base.concat(experimental_feature_args)
        extra = ENV.fetch("LIGHTPANDA_EXTRA_ARGS", "").split
        base + extra
      end

      # Upstream #4701 (build 12374) makes Emulation.setTimezoneOverride move
      # the target's Date and Intl zone (the opt-in Cuprite page sends it), but
      # only under this flag, because ICU's zone is process-wide. One process
      # serves one driver here, and disposing the context on reset restores the
      # process zone, so the override stays per test. A binary below 12374
      # exits on the flag ("unknown argument"), so it is gated on the build
      # counter. A release prints no counter, so it is gated on its semver:
      # 1.0.6 (12447) is the first release to carry #4701, 1.0.5 (12297) exits
      # on the flag. Drop both gates once the floor covers them.
      TIMEZONE_OVERRIDE_BUILD = Gem::Version.new("12374")
      TIMEZONE_OVERRIDE_RELEASE = Gem::Version.new("1.0.6")
      private_constant :TIMEZONE_OVERRIDE_BUILD, :TIMEZONE_OVERRIDE_RELEASE

      def runtime_timezone_override?
        return @nightly_build >= TIMEZONE_OVERRIDE_BUILD if @nightly_build
        return @release >= TIMEZONE_OVERRIDE_RELEASE if @release

        false
      end

      WEBGL_BUILD = Gem::Version.new("12541")
      WEBGL_RELEASE = Gem::Version.new("1.0.7")
      COMPUTED_STYLE_BUILD = Gem::Version.new("12854")
      COMPUTED_STYLE_RELEASE = Gem::Version.new("1.0.8")
      private_constant :WEBGL_BUILD, :WEBGL_RELEASE, :COMPUTED_STYLE_BUILD, :COMPUTED_STYLE_RELEASE

      def supports?(build, release)
        return @nightly_build >= build if @nightly_build

        !@release.nil? && @release >= release
      end

      def experimental_feature_args
        # The floor supports service workers and animation events. New flags
        # need a version gate because an unknown feature aborts startup.
        features = %w[animation serviceworker]
        features << "webgl" if supports?(WEBGL_BUILD, WEBGL_RELEASE)
        # #4935 (12854); 1.0.8 is the first release to carry it.
        features << "computedstyle" if supports?(COMPUTED_STYLE_BUILD, COMPUTED_STYLE_RELEASE)
        features.flat_map { |feature| ["--experimental-features", feature] }
      end

      def wait_for_ready
        started_at = Time.now
        output = +""

        catch(:ready) do
          while Time.now - started_at < @options.process_timeout
            ready = IO.select([@stdout_r, @stderr_r], nil, nil, 0.1)

            next unless ready

            ready[0].each do |io|
              chunk = io.read_nonblock(1024)
              output << chunk
              record_output(io, chunk)

              if (match = output.match(READY_PATTERN))
                @ws_url = "ws://#{match[1]}/"
                throw(:ready)
              end

              if output.match?(ADDRESS_IN_USE_PATTERN)
                stop
                raise PortInUseError,
                      "Lightpanda failed to start: port #{@options.port} is already in use"
              end
            rescue IO::WaitReadable
              # No data available yet
            rescue EOFError
              # Pipe closed
            end
          end

          stop

          raise ProcessTimeoutError,
                "Lightpanda failed to start within #{@options.process_timeout} seconds.\nOutput: #{output}"
        end
      end

      # Auto-recover when a previous Lightpanda is still bound to our port.
      # Best-effort: relies on `lsof` to map port → pid (macOS / most Linux
      # distros). Where `lsof` isn't on PATH, we surface a clear error rather
      # than silently failing the retry — the user can free the port manually.
      def kill_process_on_port(port)
        port = port.to_i
        return if port <= 0

        pids = pids_listening_on(port)
        if pids.nil?
          raise BinaryError,
                "Port #{port} is in use and `lsof` is unavailable to identify the holder. " \
                "Free the port manually or install lsof to enable automatic recovery."
        end

        pids.each do |pid|
          ::Process.kill("TERM", pid)
        rescue Errno::ESRCH, Errno::EPERM
          nil
        end

        sleep 0.5
      end

      # Returns an array of PIDs holding the TCP port, [] if none, or nil if
      # `lsof` itself isn't available / usable on this system.
      #
      # `lsof -ti` exits 1 with empty stdout/stderr when nothing matches the
      # filter — that's the common "port not held" case, so we treat
      # (exit != 0, empty stdout, empty stderr) as []. A non-zero exit with
      # stderr content is a real lsof failure (broken install, permission
      # error, etc.); surface that as `nil` so the caller raises a clear
      # BinaryError instead of silently retrying the start.
      def pids_listening_on(port)
        stdout, stderr, status = Open3.capture3("lsof", "-ti", "tcp:#{port}")
        return parse_lsof_pids(stdout) if status.success?
        return [] if stdout.strip.empty? && stderr.strip.empty?

        nil
      rescue Errno::ENOENT
        nil
      end

      def parse_lsof_pids(stdout)
        stdout.split("\n").filter_map do |line|
          pid = line.strip.to_i
          pid.positive? ? pid : nil
        end
      end

      # Class methods so the finalizer proc doesn't capture `self` (which
      # would prevent GC from ever running the finalizer). `terminate` is shared
      # by the instance `#stop` and the finalizer so both escalate TERM -> KILL.
      class << self
        private

        def weak_kill(pid)
          proc { terminate(pid) }
        end

        # SIGTERM the process group, then SIGKILL if it hasn't exited within
        # `grace` seconds; reap the child. Safe on an already-dead pid. The
        # SIGKILL escalation is what keeps teardown from hanging on builds that
        # ignore SIGTERM after serving CDP (see STOP_GRACE_SECONDS). The
        # escalation is in an ensure: an interrupt during the grace wait (an
        # outer Timeout.timeout, Ctrl-C) still kills and reaps the child.
        def terminate(pid, grace: STOP_GRACE_SECONDS)
          reaped = false
          signal(pid, "TERM")
          reaped = reap_within(pid, grace)
        ensure
          unless reaped
            signal(pid, "KILL")
            begin
              ::Process.wait(pid)
            rescue Errno::ECHILD
              nil
            end
          end
        end

        # Signal the process group (-pid), falling back to the bare pid if the
        # group send is rejected (ESRCH/EPERM).
        def signal(pid, name)
          ::Process.kill(name, -pid)
        rescue Errno::ESRCH, Errno::EPERM
          begin
            ::Process.kill(name, pid)
          rescue Errno::ESRCH
            nil
          end
        end

        # True once `pid` is reaped (or already gone); false if still alive
        # after `seconds`.
        def reap_within(pid, seconds)
          deadline = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) + seconds
          loop do
            begin
              return true if ::Process.wait(pid, ::Process::WNOHANG)
            rescue Errno::ECHILD
              return true
            end
            return false if ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) >= deadline

            sleep 0.05
          end
        end
      end

      # `start` may be called more than once on the same Process instance
      # (Browser#restart_process_if_dead runs `stop` then `start` after a
      # crash). Each `attempt_start` calls `register_finalizer`, and
      # ObjectSpace allows multiple finalizers per object — so without
      # this guard the second start would queue a redundant TERM-on-GC
      # whose first invocation no-ops on ESRCH but is still pure noise.
      # We register exactly once; the captured `pid` is overwritten by
      # `undefine_finalizer + define_finalizer` so the finalizer always
      # references the most recently started process.
      def register_finalizer(pid)
        disarm_finalizer
        ObjectSpace.define_finalizer(self, self.class.send(:weak_kill, pid))
        @finalizer_registered = true
      end

      def disarm_finalizer
        ObjectSpace.undefine_finalizer(self) if @finalizer_registered
        @finalizer_registered = false
      end

      def cleanup_pipes
        [@stdout_r, @stdout_w, @stderr_r, @stderr_w].each do |pipe|
          pipe&.close unless pipe&.closed?
        end
      end
    end
  end
end
