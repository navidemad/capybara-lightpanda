# frozen_string_literal: true

require "forwardable"

require_relative "cuprite_page"
require_relative "browser/runtime"
require_relative "browser/finder"
require_relative "browser/navigation"
require_relative "browser/modals"
require_relative "browser/console"
require_relative "browser/selenium_compat"

module Capybara
  module Lightpanda
    class Browser
      extend Forwardable

      include Runtime
      include Finder
      include Navigation
      include Modals
      include Console
      include SeleniumCompat

      attr_reader :options, :process, :client, :target_id, :session_id, :browser_context_id, :frame_stack, :headers

      delegate %i[on off] => :client

      # Sentinel key marking a serialized DOM node in JS-result payloads.
      # Produced by #unwrap_call_result / #serialize_remote_array, consumed by
      # Driver#unwrap_script_result, which wraps the objectId in a Node.
      NODE_MARKER = "__lightpanda_node__"

      # --- Live-browser registry: clean teardown at process exit --------------
      # Capybara's per-test reset (Driver#reset!) disposes only the
      # BrowserContext and keeps the process + CDP connection alive, so a
      # browser outlives the suite. With nothing calling #quit at exit, teardown
      # would fall to the Process GC finalizer, which SIGTERMs the binary WITHOUT
      # first closing the CDP WebSocket. Lightpanda swallows a *single* SIGTERM
      # while a CDP connection is live (graceful shutdown blocks on the
      # connection worker; it takes three signals to force-exit), so that SIGTERM
      # is absorbed and only the STOP_GRACE_SECONDS SIGKILL escalation reaps it —
      # 3s per process, and a hard hang before that escalation existed. #quit
      # closes the WS first, so we track live browsers and #quit them from a
      # single at_exit, guaranteeing the socket is closed before any SIGTERM.
      @live = []
      @live_mutex = Mutex.new
      @at_exit_installed = false

      class << self
        def track(browser)
          @live_mutex.synchronize do
            @live << browser unless @live.include?(browser)
            next if @at_exit_installed

            @at_exit_installed = true
            at_exit { quit_all }
          end
        end

        def untrack(browser)
          @live_mutex.synchronize { @live.delete(browser) }
        end

        # at_exit handler: close every live browser's CDP WebSocket (via #quit)
        # before its Process finalizer can SIGTERM the binary. Per-browser rescue
        # so one wedged browser can't strand the rest.
        def quit_all
          @live_mutex.synchronize { @live.dup }.each do |browser|
            browser.quit
          rescue StandardError
            nil
          end
        end
      end

      # Lightpanda version string (e.g. "1.0.0-nightly.8925+a7bda0ea5") and its
      # parsed build number. Learned from `lightpanda version` at Process
      # startup on the spawn path, and from the CDP `LP.version` command when
      # connecting to an externally-managed browser via ws_url — so these are
      # populated either way, and a caller inspecting them does not have to
      # know which path built the session.
      def version
        @process&.version || @remote_version
      end

      # Set on the nightly/dev channel only; nil for a tagged release, which
      # carries no build counter. `release` is its mirror image — exactly one of
      # the two is non-nil once the session is up.
      def nightly_build
        @process&.nightly_build || @remote_nightly_build
      end

      def release
        @process&.release || @remote_release
      end

      def initialize(options = {}, &cookie_jar)
        @options = Options.new(options)
        @headers = RequestHeaders.new(self)
        @cookies = cookie_jar&.call(self)
        @process = nil
        @client = nil
        @remote_version = nil
        @remote_nightly_build = nil
        @remote_release = nil
        @target_id = nil
        @session_id = nil
        @browser_context_id = nil
        @started = false
        @page_events_enabled = false
        @modal_messages = []
        @modal_messages_mutex = Mutex.new
        @modal_arrived = ConditionVariable.new
        @modal_handler_installed = false
        @modal_armed = false
        @unhandled_modal = nil
        initialize_console_buffers
        @frame_stack = []
        @frame_contexts = Concurrent::Map.new
        @turbo_event = Utils::Event.new
        @turbo_event.set

        start
      end

      # A step that fails after the process or the connection is up (an old
      # ws_url browser, a command timing out on a slow machine) must not leave
      # them behind: Browser.new raises, nobody holds this object to quit it,
      # and the next attempt would compete with the orphan for the port. The
      # `ensure` covers Interrupt too.
      def start
        return if @started

        begin
          connect
          create_browser_context
          create_page
          @started = true
        ensure
          quit unless @started
        end

        self.class.track(self)
      end

      def connect
        if @options.ws_url?
          @client = Client.new(@options.ws_url, @options)
          check_remote_version
        else
          @process = Process.new(@options)
          @process.start
          @client = Client.new(@process.ws_url, @options)
        end
      end

      # Per-session BrowserContext (Chrome's incognito-profile primitive).
      # Cookies, storage, and targets created within the context are wiped
      # when it's disposed — so `reset` is one CDP call instead of an
      # explicit cookies.clear / storage.clear / close-target dance.
      # Mirrors ferrum's Contexts model.
      def create_browser_context
        result = @client.command("Target.createBrowserContext")
        @browser_context_id = result["browserContextId"]
      end

      def create_page
        result = @client.command("Target.createTarget",
                                 { url: "about:blank", browserContextId: @browser_context_id }.compact)
        @target_id = result["targetId"]

        attach_result = @client.command("Target.attachToTarget", { targetId: @target_id, flatten: true })
        @session_id = attach_result["sessionId"]

        # Must precede the first navigation: sub-resource loading is a
        # per-BrowserContext setting read while the document loads.
        configure_loading
        @turbo_event.set
        subscribe_to_console_logs
        subscribe_to_console_capture
        subscribe_to_page_errors
        subscribe_to_execution_context
        subscribe_to_navigation
        subscribe_to_document_ready
        subscribe_to_turbo_signals
        # Network owns the Network.* domain: enabling installs traffic
        # tracking AND the navigation-response capture behind status_code.
        # clear_session_state's network.reset flipped @enabled back, so this
        # re-subscribes on the fresh context.
        network.enable
        # Opt into file downloads when a destination exists (driver :save_path
        # or Capybara.save_path). No-op otherwise. Must run after the context
        # is loaded — Browser.setDownloadBehavior is a no-op without one.
        downloads.enable(configured_download_path)
        register_auto_scripts
        register_init_scripts
        set_viewport
        # Subscribe to dialogs from the first page, not lazily on the first
        # accept_modal — otherwise a dialog nobody pre-armed is invisible and
        # the unhandled-modal check below has nothing to report.
        prepare_modals
      end

      # Download destination: explicit :save_path option wins, else
      # Capybara.save_path. nil => downloads stay off.
      def configured_download_path
        @options.save_path ||
          (defined?(Capybara) && Capybara.respond_to?(:save_path) ? Capybara.save_path : nil)
      end

      # Wipe per-session state — cookies, storage, all targets — and start
      # over with a fresh BrowserContext. Mirrors ferrum's Browser#reset:
      # one CDP call (`Target.disposeBrowserContext`) does the work that
      # would otherwise require explicit cookies.clear / storage.clear /
      # close-target dance, and the browser auto-isolates state for the
      # new context. Driver#reset! delegates here.
      def reset
        dispose_browser_context
        @client.clear_subscriptions
        clear_session_state
        create_browser_context
        create_page
      end

      # Recover after a WebSocket disconnect or process crash during navigation.
      # Restarts the process if it died, then creates a fresh client and page.
      def reconnect
        close_client_silently
        restart_process_if_dead

        ws_url = @options.ws_url? ? @options.ws_url : @process&.ws_url
        raise DeadBrowserError, "Cannot reconnect: no WebSocket URL" unless ws_url

        @client = Client.new(ws_url, @options)
        # Process may have died; the old browserContextId is gone with it.
        @browser_context_id = nil
        clear_session_state
        create_browser_context
        create_page
      end

      # Per-session in-memory state that must be wiped whenever the underlying
      # CDP connection is replaced (#reset disposes the BrowserContext, #reconnect
      # builds a fresh Client). Without this, a mid-test process crash leaves
      # stale frame_stack Nodes (whose objectIds belong to the dead V8 context)
      # and a `@modal_handler_installed = true` flag that makes prepare_modals
      # short-circuit on the new client, so find_modal silently sees no
      # javascriptDialogOpening events.
      def clear_session_state
        @mouse&.reset
        @headers.reset
        @page_events_enabled = false
        @modal_handler_installed = false
        @modal_messages_mutex.synchronize do
          @modal_messages.clear
          @modal_armed = false
          @unhandled_modal = nil
        end
        @console_logs_mutex.synchronize { @console_logs.clear }
        @page_errors_mutex.synchronize { @page_errors.clear }
        clear_frames
        # Network#reset, not #clear: disposing the BrowserContext also
        # destroyed the Network domain and its subscriptions, so we must
        # flip @enabled back to false — otherwise the next #enable
        # short-circuits and traffic tracking is silently dead.
        @network&.reset
        # Same contract for Downloads: the disposed context drops the
        # download config + subscriptions, so reset re-arms create_page's
        # downloads.enable on the fresh context.
        @downloads&.reset
      end

      # Liveness of the CDP transport. Driver#browser checks this to decide
      # whether to respawn a dead browser.
      def alive?
        !client.nil? && !client.closed?
      rescue StandardError
        false
      end

      # The process stop and the state reset run in an ensure. `untrack` runs
      # first, so an interrupt (Timeout.timeout { quit } against a hung
      # browser, Ctrl-C, Thread#raise: none is a StandardError) that skipped
      # them left Lightpanda running until the finalizer at exit, and
      # `@started` true, so a later `start` returned early on a closed client
      # (ferrum #740). The interrupt still reaches the caller afterwards.
      def quit
        self.class.untrack(self)
        begin
          # Flip Network back to disabled so a later #start re-installs its
          # subscriptions — without this, quit→start reuse of the same
          # instance leaves @enabled true and create_page's network.enable
          # no-ops, silently killing status_code/traffic capture. Guarded on
          # @client: with no client the handlers are already moot and
          # unsubscribe would have nothing to detach from. Downloads carries
          # the same subscription contract, so it resets under the same guard.
          if @client
            @network&.reset
            @downloads&.reset
          end
          close_client_silently
        ensure
          # Nested: the interrupt can also land in the SIGTERM grace wait,
          # and an exception raised inside an ensure skips the rest of it.
          begin
            stop_process_silently
          ensure
            clear_quit_state
          end
        end
      end

      def clear_quit_state
        @client = nil
        @process = nil
        @started = false
        @browser_context_id = nil
        @target_id = nil
        @session_id = nil
        @modal_handler_installed = false
        clear_frames
      end

      def command(method, **params)
        @client.command(method, params)
      end

      def page
        CupritePage.new(self)
      end

      def page_command(method, **params)
        @client.command(method, params, session_id: @session_id)
      end

      def enable_page_events
        return if @page_events_enabled

        page_command("Page.enable")
        # Page.domContentEventFired and Page.loadEventFired carry no frameId
        # and Lightpanda sends them for every frame: an iframe's load reads
        # as the page's. Page.lifecycleEvent names its frame, so readiness
        # waits use it instead (see #subscribe_to_document_ready).
        page_command("Page.setLifecycleEventsEnabled", enabled: true)
        @page_events_enabled = true
      end

      # Block up to `timeout` seconds for a default V8 execution context to
      # exist. Returns true if available (immediately or after waiting),
      # false if the timeout elapses with no executionContextCreated event.
      def wait_for_default_context(timeout = 1.0)
        @default_context_event.wait(timeout)
      end

      # Run the block; if it raises NoExecutionContextError (the navigation
      # race window — lightpanda-io/browser#2187), wait for the next default
      # context to be signaled by Runtime.executionContextCreated, then
      # retry. Up to `attempts` total tries; defaults to 3, can be bumped
      # for stubborn flakes. Each retry blocks up to `timeout` seconds for
      # the executionContextCreated signal — no blind sleeps.
      def with_default_context_wait(timeout: 1.0, attempts: 3)
        Utils::Attempt.with_retry(errors: NoExecutionContextError, max: attempts, wait: 0) do
          wait_for_default_context(timeout)
          yield
        end
      end

      def current_url
        evaluate("window.location.href")
      end

      def title
        evaluate("document.title")
      end

      def body
        # Guard against the brief window after a fresh BrowserContext / target
        # is created where the V8 context exists but `document.documentElement`
        # is still null. Hit by Capybara's `#reset_session! resets page body`
        # spec since the 0.2.0 Ferrum-style reset rewrite.
        evaluate("(document.documentElement && document.documentElement.outerHTML) || ''")
      end
      alias html body

      # HTTP status of the last document navigation; nil before the first
      # navigation completes. Captured by Network's subscription (installed
      # via network.enable in create_page).
      def status_code
        network.last_navigation_response&.dig(:status)
      end

      # Response headers of the last document navigation, wrapped in a Headers
      # instance so `["Content-Type"]` works despite CDP lowercasing keys.
      # Returns an empty Headers (not nil) so callers can chain `[]` safely.
      def response_headers
        raw = network.last_navigation_response&.dig(:headers) || {}
        Headers.new.tap { |h| raw.each { |k, v| h[k.to_s.downcase] = v } }
      end

      # objectId of document.activeElement, or nil if none/document detached.
      def active_element
        result = evaluate_with_ref("document.activeElement")
        result&.dig("objectId")
      end

      # Resolve an objectId to its stable per-page backendNodeId.
      # objectIds are transient (re-issued per Runtime call) but backendNodeId is stable,
      # so this is what we compare for cross-query node equality.
      def backend_node_id(remote_object_id)
        page_command("DOM.describeNode", objectId: remote_object_id).dig("node", "backendNodeId")
      end

      # Populate a file <input> from one or more local file paths via
      # DOM.setFileInputFiles (PR #2635, build ≥6625): Lightpanda resolves the
      # objectId, replaces input.files with a real FileList, and fires
      # `input`/`change`. The submitted form then carries the bytes as
      # multipart/form-data (PR #2654, build ≥6672) — both halves are needed,
      # and both are guaranteed by the MINIMUM_NIGHTLY_BUILD floor. Paths are
      # read off the machine running Lightpanda (local for the spawned process).
      def set_file_input_files(remote_object_id, paths)
        page_command("DOM.setFileInputFiles", objectId: remote_object_id, files: paths)
      end

      def screenshot(path: nil, format: :png, quality: nil, full_page: false, encoding: :binary)
        params = { format: format.to_s }
        params[:quality] = quality if quality && format == :jpeg

        if full_page
          metrics = page_command("Page.getLayoutMetrics")
          content_size = metrics["contentSize"]

          params[:clip] = {
            x: 0,
            y: 0,
            width: content_size["width"],
            height: content_size["height"],
            scale: 1,
          }
        end

        result = page_command("Page.captureScreenshot", **params)
        data = result["data"]

        if encoding == :base64
          data
        else
          decoded = Base64.decode64(data)

          if path
            File.binwrite(path, decoded)
            path
          else
            decoded
          end
        end
      end

      # Page initialization can schedule a short timer that starts a fetch, so an
      # idle network at load does not prove an input handler is ready. Give that
      # work a bounded chance before the first input in each new main document.
      def prepare_user_input
        navigation = @navigation_event.iteration
        return if @last_input_navigation == navigation

        @last_input_navigation = navigation
        budget = [0.25, @options.timeout].min
        @client.command("LP.waitUntil", { until: "settled", timeout: (budget * 1000).to_i },
                        session_id: @session_id, timeout: budget)
      rescue TimeoutError
        # A long-running load task must not hold up the user's action.
        nil
      rescue BrowserError => e
        raise unless e.message == "Timeout"
      end

      # Wait for the page to settle after an action that may have kicked off
      # a Turbo fetch OR a full-page navigation. Used by Node#click and
      # Node#implicit_submit so callers can immediately read updated state
      # (title, current_url, …) without racing the navigation lifecycle.
      #
      # Sniff window: the action returns synchronously, but the CDP events
      # signalling its async fallout arrive later on the dispatch thread. We
      # poll briefly for either of them — a main-frame navigation start (see
      # subscribe_to_navigation) or Runtime.executionContextsCleared — and if
      # none fires within the window, assume the action was inert and exit
      # fast. Lightpanda announces a navigation ~5 ms after the click but only
      # swaps the execution context once the response lands, so watching the
      # context alone returned on the old document whenever the server took
      # longer than the window. The turbo sentinel does not end the sniff
      # (it is awaited after): Turbo goes busy then idle within a few ms on a
      # link it hands back to the browser, before the navigation start lands.
      SNIFF_WINDOW = 0.05
      # How long to keep sniffing once the page says the action requested a
      # cross-document navigation. Lightpanda usually starts it within 10 ms
      # but was measured starting it 60-125 ms after the click (1.0.6); a
      # request the page then cancels or intercepts never starts, so this
      # bounds what that costs.
      NAVIGATION_REQUEST_GRACE = 1.0
      private_constant :SNIFF_WINDOW, :NAVIGATION_REQUEST_GRACE

      def wait_for_idle
        navigating = sniff_navigation_start { yield if block_given? }

        # Only a navigation this action started is awaited: one left pending
        # by an earlier load must not make every later click pay the timeout.
        if navigating
          @navigation_event.wait(@options.timeout)
          wait_for_document_ready
        end
        @default_context_event.wait(@options.timeout)
        @turbo_event.wait(@options.timeout)
        check_unhandled_modal!
      end

      # Whether the top page requested a cross-document navigation since the
      # last check (javascripts/navigation.js). Resets the count. False when
      # the page can't answer: a context swap already ends the sniff.
      TAKE_NAVIGATION_REQUESTS_JS =
        "window._lightpanda && _lightpanda.navigation ? _lightpanda.navigation.takeRequests() : 0"
      private_constant :TAKE_NAVIGATION_REQUESTS_JS

      def navigation_requested?
        evaluate(TAKE_NAVIGATION_REQUESTS_JS).to_i.positive?
      rescue Error
        false
      end

      # Whether the action started a main-frame navigation: true as soon as
      # its start arrives, false when the context swaps first or the sniff
      # window ends without one. Past the window, the page is asked once
      # whether the action requested a navigation; if it did, the window is
      # extended by NAVIGATION_REQUEST_GRACE. The answer can come from the new
      # document when the navigation starts during the read (count 0), so the
      # loop checks the start once more either way before leaving.
      def sniff_navigation_start
        prior_context_iteration = @default_context_event.iteration
        prior_navigation_iteration = @navigation_event.iteration
        # Multi-step actions can see navigation start before their final event.
        yield
        deadline = monotonic_time + SNIFF_WINDOW
        asked = false
        loop do
          return true if @navigation_event.iteration > prior_navigation_iteration
          return false if @default_context_event.iteration > prior_context_iteration

          if monotonic_time > deadline
            return false if asked

            asked = true
            deadline = monotonic_time + (navigation_requested? ? NAVIGATION_REQUEST_GRACE : 0)
            next
          end
          sleep 0.001
        end
      end
      private :navigation_requested?, :sniff_navigation_start

      def mouse
        @mouse ||= Mouse.new(self)
      end

      def keyboard
        @keyboard ||= Keyboard.new(self)
      end

      def network
        @network ||= Network.new(self)
      end

      def downloads
        @downloads ||= Downloads.new(self)
      end

      def cookies
        @cookies ||= Cookies.new(self)
      end

      # Sources of the `init_scripts` option, in the order they run.
      def init_scripts
        @options.init_script_sources
      end

      # Ferrum 0.22's `browser.add_init_script`: a file path or
      # `{ source: "..." }`, run in every document the browser loads from now
      # on, before the page's own scripts. It is kept in the options, so it
      # also runs on the page reset_session! creates; the current document
      # doesn't run it.
      def add_init_script(script)
        source = @options.add_init_script(script)
        page_command("Page.addScriptToEvaluateOnNewDocument", source: source)
        nil
      end

      # -- Frame Support --
      # `frame_stack` (Array<Node>) is the Capybara `switch_to_frame` stack;
      # it drives where `find` resolves selectors. Stored as Nodes so
      # callFunctionOn can scope to the iframe's contentDocument.

      def push_frame(node)
        @frame_stack.push(node)
      end

      def pop_frame
        @frame_stack.pop
      end

      def clear_frames
        @frame_stack.clear
      end

      # Capybara::Driver::Base resolves frame_url/frame_title via the top
      # execution context, which always reports the parent document. Resolve
      # them through the active frame's document instead.
      def frame_url
        frame = frame_stack.last
        return current_url unless frame

        in_frame_scope(frame) { |scope| call_function_on(scope, FRAME_URL_JS) }
      end

      def frame_title
        frame = frame_stack.last
        return title unless frame

        in_frame_scope(frame) { |scope| call_function_on(scope, FRAME_TITLE_JS) }
      end

      FRAME_DOCUMENT_JS = <<~JS.freeze
        var doc = this.nodeType === 9 ? this : this.contentDocument;
        if (!doc) throw new Error('#{CROSS_ORIGIN_FRAME_MARKER}');
      JS
      FRAME_URL_JS = "function() { #{FRAME_DOCUMENT_JS} return doc.location.href }".freeze
      FRAME_TITLE_JS = "function() { #{FRAME_DOCUMENT_JS} return doc.title }".freeze
      CROSS_WORLD_ARGUMENT = /Argument should belong to the same JavaScript world/i
      private_constant :FRAME_DOCUMENT_JS, :FRAME_URL_JS, :FRAME_TITLE_JS, :CROSS_WORLD_ARGUMENT

      # Trusted keys follow the chain of focused <iframe> elements. Code inside a
      # cross-origin frame can't reach its own <iframe> (SEND_KEYS_FOCUS_JS
      # focuses the same-origin ones), so focus those from the parent side,
      # with the frame-stack handles, which belong to the parent's context.
      def focus_unreachable_frames
        frame_stack.each { |frame| call_function_on(frame.remote_object_id, FOCUS_IF_UNREACHABLE_JS) }
      end

      FOCUS_IF_UNREACHABLE_JS = <<~JS
        function() { if (!this.contentDocument && this.ownerDocument.activeElement !== this) this.focus(); }
      JS
      private_constant :FOCUS_IF_UNREACHABLE_JS

      # Runs the block on a handle that scopes frame-level JS (find, scripts,
      # url/title) to `frame`. First the <iframe> element itself, which reaches a
      # same-origin document through contentDocument / contentWindow at no extra
      # cost. A cross-origin frame's JS throws CROSS_ORIGIN_FRAME_MARKER before
      # doing anything (so a script never runs twice), and the block runs again
      # on a handle to the frame's own `document`, taken from the frame's own
      # execution context: Lightpanda runs callFunctionOn in the context the
      # handle belongs to, so the function's globals and every node it returns
      # are the frame's (verified 2026-11-28 on 1.0.5). Yields nil for a frame
      # with no browsing context at all.
      #
      # A node found in a cross-origin frame belongs to the frame's context, so
      # passed as an argument from the <iframe> element (top context) it fails
      # before any JS runs, with Lightpanda's cross-world error: that is the
      # same signal. A genuinely stale node fails the same way on the retry, and
      # still surfaces as NodeNotFoundError for Capybara to reload.
      def in_frame_scope(frame)
        yield frame.remote_object_id
      rescue JavaScriptError, NodeNotFoundError => e
        raise unless e.message.include?(CROSS_ORIGIN_FRAME_MARKER) || e.message.match?(CROSS_WORLD_ARGUMENT)

        document_id = cross_origin_frame_document(frame)
        begin
          yield document_id
        ensure
          release_object(document_id) if document_id
        end
      end

      # Internal lifecycle steps defined above near their topical groups —
      # calling them out of order corrupts session state, so they are not API.
      private :connect, :create_browser_context, :create_page, :clear_session_state,
              :enable_page_events, :clear_quit_state

      private

      # `frame`'s document as a handle in the frame's own execution context,
      # for a frame the page can't reach. DOM.describeNode names the frame the
      # <iframe> hosts; @frame_contexts maps it to that frame's default context.
      # nil when the element hosts no frame; NoExecutionContextError while the
      # frame's document isn't there yet, or when its context went away between
      # the lookup and the evaluate (Client#handle_error maps "Cannot find
      # context"): the frame is navigating, retried like a navigating page.
      def cross_origin_frame_document(frame)
        frame_id = page_command("DOM.describeNode", objectId: frame.remote_object_id).dig("node", "frameId")
        return nil unless frame_id

        context_id = @frame_contexts[frame_id]
        raise NoExecutionContextError, "The frame's document is not ready yet" unless context_id

        response = page_command("Runtime.evaluate", expression: "document", contextId: context_id)
        raise_on_js_error!("cross_origin_frame_document", "document", response)
        response.dig("result", "objectId")
      end

      def initialize_console_buffers
        @console_logs = []
        @console_logs_mutex = Mutex.new
        @page_errors = []
        @page_errors_mutex = Mutex.new
      end

      # Keep iframes and workers loading.
      #
      # Upstream #3305 (build 8946) turned `Config.LoadResources` into a
      # four-field struct defaulting every sub-resource to false, so
      # `Frame.iframeAddedCallback` now returns early unless `iframe` is set:
      # the parser still registers the `<iframe>` in the DOM, but no child
      # frame is ever created. That silently breaks `switch_to_frame` and
      # Capybara's `within_frame` — core driver API, not an optional extra —
      # and there is no CLI opt-in the gem can use below 8946, because the
      # `--load-resources` *value* `iframe` only parses from that build.
      #
      # The `subFrame`/`worker` params predate #3305 and simply write a
      # different field after it, which makes this the one form that spans the
      # whole supported range: a no-op below 8946 where both already defaulted
      # on, load-bearing above it, and no MINIMUM_NIGHTLY_BUILD bump either way.
      #
      # Workers are included to hold the gem's behavior still across the flip
      # rather than to satisfy a feature we ship: a worker that silently never
      # runs is the same debugging trap as an iframe that silently never loads.
      #
      # Not rescued on purpose. LP.configureLoading predates the floor by a
      # wide margin, so a failure here means the endpoint is not a Lightpanda
      # we understand, and swallowing it would restore the exact silence this
      # call exists to prevent.
      def configure_loading
        page_command("LP.configureLoading", subFrame: true, worker: true)
      end

      # Registration only covers documents created *after* it, and the target
      # already holds its about:blank document. Evaluate the bundle there too,
      # or a session that runs `find`/`click` before its first `visit` (DOM built
      # by execute_script, or right after reset_session!) hits
      # `ReferenceError: _lightpanda is not defined`. The bundle's own
      # `if (window._lightpanda) return;` guard makes the second run a no-op.
      def register_auto_scripts
        page_command("Page.addScriptToEvaluateOnNewDocument", source: AutoScripts::JS)
        page_command("Runtime.evaluate", expression: AutoScripts::JS)
      end

      # The `init_scripts` option, registered after the bundle so `_lightpanda`
      # exists when they run. Unlike the bundle they are not evaluated into the
      # about:blank page: Chrome doesn't run them there either, and a script
      # written for the app's pages may throw on a blank document.
      def register_init_scripts
        @options.init_script_sources.each do |source|
          page_command("Page.addScriptToEvaluateOnNewDocument", source: source)
        end
      end

      # Apply the `window_size` option as a JS-visible viewport: it drives
      # window.innerWidth/innerHeight and the viewport `matchMedia` / `@media`
      # evaluate against, so responsive branches resolve at the requested size.
      # It is NOT layout — Lightpanda has no rendering engine, so nothing
      # reflows and getBoundingClientRect stays synthetic.
      #
      # Re-applied on every create_page rather than once at connect. The
      # override lives on the CDP-connection-scoped Browser upstream, so it
      # already survives Driver#reset!'s disposeBrowserContext; re-sending is
      # one idempotent call that also covers the reconnect path, where the
      # connection (and therefore the override) is genuinely new.
      #
      # window_size is validated in Options#initialize, which runs before the
      # process is spawned — a bad value must not leave an orphaned browser
      # behind, and raising from here would (Browser#initialize starts the
      # process before create_page ever runs).
      #
      # Public (declared below the private section via `public :set_viewport`)
      # because Driver#resize_window_to drives it mid-test: with no arguments
      # it re-applies the configured size, which is what create_page wants.
      # SHARP EDGE, verified 2026-07-25 on nightly 8285: this updates
      # window.innerWidth/innerHeight and what `matchMedia` reports
      # immediately, but it does NOT re-resolve `@media` rules for the document
      # already loaded. Lightpanda fixes the cascade when a document is parsed
      # and nothing invalidates it on a metrics change, so a page loaded at
      # 1920 keeps rendering its desktop branch even while `matchMedia`
      # ("(max-width: 500px)") reports true. Navigating (Driver#visit) parses
      # under the new metrics and resolves correctly.
      #
      # No workaround shipped on purpose. DOM/CSSOM mutations look like they
      # force a re-cascade but don't survive scrutiny (the probe that suggested
      # otherwise had been contaminated by the previous iteration's viewport),
      # so anything here would be a guess dressed up as a fix. Driver's window
      # methods document the resize-then-visit shape instead.
      def set_viewport(width = nil, height = nil)
        width, height = @options.window_size if width.nil? || height.nil?
        page_command("Emulation.setDeviceMetricsOverride", width: width, height: height)
        [width, height]
      end

      # The viewport as the page currently sees it. Read back from JS rather
      # than echoing what we last set, so it stays truthful if a page (or a
      # direct Emulation call through #execute_cdp) moved it behind our back.
      def viewport_size
        evaluate("[window.innerWidth, window.innerHeight]")
      end

      # Track default-execution-context availability via Runtime events.
      # Lightpanda destroys the V8 default context at navigation start (long
      # before frameNavigated fires), then re-creates it once the new page
      # commits. During the gap, Runtime.evaluate / callFunctionOn rejects
      # with "Cannot find default execution context"
      # (lightpanda-io/browser#2187). We watch executionContextsCleared /
      # executionContextCreated and use the resulting Concurrent::Event to
      # gate retries deterministically instead of blind sleeping.
      def subscribe_to_execution_context
        @default_context_event = Utils::Event.new
        @default_context_event.set

        # frameId → that frame's default execution context, for frames the page
        # can't reach (cross_origin_frame_document). Written on the message
        # thread, read on the caller's.
        @frame_contexts = Concurrent::Map.new
        on("Runtime.executionContextsCleared") do
          @default_context_event.reset
          @frame_contexts.clear
        end
        on("Runtime.executionContextCreated") do |params|
          context = params["context"] || {}
          aux = context["auxData"] || {}
          next unless aux["isDefault"]

          @default_context_event.set
          @frame_contexts[aux["frameId"]] = context["id"] if aux["frameId"]
        end
        on("Runtime.executionContextDestroyed") do |params|
          gone = params["executionContextId"]
          @frame_contexts.each_pair { |frame_id, id| @frame_contexts.delete_pair(frame_id, id) if id == gone }
        end

        page_command("Runtime.enable")
      end

      # Track cross-document navigations of the main frame, from the moment
      # they start until the frame stops loading. Same-document ones
      # (pushState, fragment) emit Page.navigatedWithinDocument instead and
      # never reset the event, so they don't make wait_for_idle block; nor do
      # iframe navigations (other frameId). The main frame shares the
      # target's id.
      #
      # It ends at whichever comes first: the main frame's new default
      # execution context (the new document committed — enough even when
      # the load event never comes, lightpanda-io/browser#1801) or
      # Page.frameStoppedLoading. A navigation whose request fails
      # (connection refused, DNS) emits neither — only Network.loadingFailed for the
      # document request — so that ends it too, keyed by the requestId the
      # main-frame Document request was sent with. Needs Page.enable, which
      # the first go_to turns on; a page that was never visited has no
      # navigation to click into.
      def subscribe_to_navigation
        @last_input_navigation = 0
        @navigation_event = Utils::Event.new
        @navigation_event.set
        @navigation_request_id = nil

        on("Page.frameStartedNavigating") do |params|
          @navigation_event.reset if main_frame_navigation_start?(params)
        end
        on("Network.requestWillBeSent") do |params|
          @navigation_request_id = params["requestId"] if main_frame_document_request?(params)
        end
        on("Page.frameStoppedLoading") do |params|
          @navigation_event.set if params["frameId"] == @target_id
        end
        on("Runtime.executionContextCreated") do |params|
          aux = params.dig("context", "auxData") || {}
          @navigation_event.set if aux["isDefault"] && aux["frameId"] == @target_id
        end
        on("Network.loadingFailed") do |params|
          @navigation_event.set if params["requestId"] == @navigation_request_id
        end
      end

      # The new document's context exists before its deferred and module
      # scripts have run: this event marks the end of that phase, at the main
      # frame's DOMContentLoaded or anything later that proves it is over
      # (load, the frame stopping, the document request failing). Only the
      # main frame counts: Page.domContentEventFired/loadEventFired carry no
      # frameId and Lightpanda also sends them for iframes, so an iframe that
      # finished first ended this wait while the page's deferred scripts were
      # still pending (visit_readiness_test.rb). Page.lifecycleEvent names its
      # frame; enable_page_events turns it on.
      MAIN_FRAME_READY_EVENTS = %w[DOMContentLoaded load].freeze
      private_constant :MAIN_FRAME_READY_EVENTS

      def subscribe_to_document_ready
        @document_ready_event = Utils::Event.new
        @document_ready_event.set

        on("Page.frameStartedNavigating") do |params|
          @document_ready_event.reset if main_frame_navigation_start?(params)
        end
        on("Page.lifecycleEvent") do |params|
          next unless params["frameId"] == @target_id

          @document_ready_event.set if MAIN_FRAME_READY_EVENTS.include?(params["name"])
        end
        on("Page.frameStoppedLoading") do |params|
          @document_ready_event.set if params["frameId"] == @target_id
        end
        on("Network.loadingFailed") do |params|
          @document_ready_event.set if params["requestId"] == @navigation_request_id
        end
      end

      # After a click that navigated, the next action must not run before the
      # new page's JS has wired its handlers: Stimulus, Bootstrap's data-api
      # and Turbo load as module scripts, which run after the document commits
      # and before DOMContentLoaded. Chrome-based drivers wait for the load
      # event. The event is awaited briefly, then document.readyState is
      # polled for the rest of the budget, as #go_to does
      # (lightpanda-io/browser#1801: page
      # events may never come). Never raises: a page that never settles costs
      # the timeout once, then the action returns as it did before.
      DOCUMENT_READY_EVENT_WAIT = 2
      private_constant :DOCUMENT_READY_EVENT_WAIT

      def wait_for_document_ready
        deadline = monotonic_time + @options.timeout
        return if @document_ready_event.wait([DOCUMENT_READY_EVENT_WAIT, @options.timeout].min)

        remaining = deadline - monotonic_time
        return unless remaining.positive?

        Utils::Wait.until(timeout: remaining, interval: 0.1) do
          @document_ready_event.set? || @client.closed? || document_complete?
        end
      rescue TimeoutError
        nil
      end

      def document_complete?
        response = @client.command(
          "Runtime.evaluate",
          { expression: "document.readyState", returnByValue: true },
          session_id: @session_id,
          timeout: 2
        )
        response.dig("result", "value") == "complete"
      rescue Error
        false
      end

      def main_frame_navigation_start?(params)
        params["frameId"] == @target_id && !params["navigationType"].to_s.match?(/same/i)
      end

      def main_frame_document_request?(params)
        params["type"] == "Document" && params["frameId"] == @target_id
      end

      def close_client_silently
        @client&.close
      rescue StandardError
        nil
      end

      def stop_process_silently
        @process&.stop
      rescue StandardError
        nil
      end

      def dispose_browser_context
        return unless @browser_context_id

        begin
          @client.command("Target.disposeBrowserContext", { browserContextId: @browser_context_id })
        rescue StandardError
          # Context may already be disposed or the WS may be down; we
          # recreate either way.
        ensure
          @browser_context_id = nil
          @target_id = nil
          @session_id = nil
        end
      end

      # Binary.update_hint would be a lie here: it prints a curl into a path the
      # gem controls, and under ws_url the browser is somebody else's process on
      # possibly another host.
      REMOTE_UPDATE_HINT = "the gem does not manage that browser — " \
                           "update the Lightpanda serving ws_url yourself."
      private_constant :REMOTE_UPDATE_HINT

      # The spawn path runs `lightpanda version` before the browser is even up
      # (Process#check_minimum_version). An externally-managed browser has no
      # binary to shell out to, so the same floor is enforced over CDP instead:
      # `LP.version` returns the identical string the CLI prints, and
      # Process.check_version! is the one parser both channels share.
      #
      # Without this, `ws_url:` was the one way into the driver that skipped the
      # floor entirely — an old browser connected happily and then failed later
      # as an unrelated-looking CDP error, with nothing naming the real cause.
      #
      # A browser that cannot answer `LP.version` is refused rather than assumed
      # new enough, matching the spawn path's rule that an unidentifiable binary
      # never passes. Two things land here: a Lightpanda predating the LP domain,
      # and a Chrome someone pointed ws_url at by mistake — the second being easy
      # to do and previously diagnosable only by watching later commands fail.
      #
      # Only #start calls this. #reconnect deliberately does not: it re-dials the
      # same endpoint, whose version cannot have changed, and the crash-recovery
      # path should not spend a round-trip re-asking.
      def check_remote_version
        result = @client.command("LP.version")
        @remote_version, @remote_nightly_build, @remote_release =
          Process.check_version!(result["version"]) { REMOTE_UPDATE_HINT }
      rescue BrowserError, TimeoutError => e
        raise BinaryError,
              "Could not read the Lightpanda version at #{@options.ws_url} " \
              "(LP.version failed: #{e.message}). ws_url: must point at a " \
              "Lightpanda CDP endpoint new enough to answer LP.version; the gem " \
              "cannot verify a browser it does not manage."
      end

      def restart_process_if_dead
        return unless @process && !@process.alive?

        begin
          @process.stop
        rescue StandardError
          nil
        end
        @process.start
      end

      def monotonic_time
        ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
      end

      # Viewport control is API, not lifecycle: Driver#resize_window_to and
      # #window_size call it mid-test. It lives up in the private section
      # beside register_auto_scripts because create_page is its other caller
      # and the two read together.
      public :set_viewport, :viewport_size
    end
  end
end
