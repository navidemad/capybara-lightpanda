# frozen_string_literal: true

module Capybara
  module Lightpanda
    class Node < ::Capybara::Driver::Node
      # Longer than one animation frame: Lightpanda runs a page's
      # requestAnimationFrame loop at 60 Hz (17 ms, upstream #5347, build
      # 13654), and two reads inside the same frame look like a node at rest.
      MOVING_WAIT_DELAY = ENV.fetch("LIGHTPANDA_NODE_MOVING_WAIT", 0.05).to_f
      MOVING_WAIT_ATTEMPTS = ENV.fetch("LIGHTPANDA_NODE_MOVING_ATTEMPTS", 50).to_i

      attr_reader :remote_object_id

      # `frame_scoped`: the node lives in an iframe's document — it was found
      # while a frame was switched to, or from another frame-scoped node. See
      # #wrap_with_attached_guard for what that changes.
      def initialize(driver, remote_object_id, initial_cache = {}, frame_scoped: false)
        super(driver, remote_object_id, initial_cache)
        @remote_object_id = remote_object_id
        @frame_scoped = frame_scoped
        @tag_name = initial_cache[:tag_name]
      end

      # Capybara's finder hints → the spec `_lightpanda.findHints` answers.
      # Only tag_name is cached (when the bounded helper runs); Capybara reads
      # initial_cache[:tag_name] before asking the node.
      def self.hint_spec(texts: nil, **)
        texts&.any? ? { texts: texts.map(&:to_s) } : {}
      end

      # Capybara::Driver::Node#native returns the constructor's second argument,
      # which here is the raw CDP objectId — a String. So the Selenium
      # idiom `element.native.send_keys(...)` (solidus's
      # return_authorizations_spec.rb does exactly that) died with
      # "undefined method 'send_keys' for an instance of String". This driver
      # has no lower-level node object behind the Capybara one — the CDP handle
      # IS this Node (see #remote_object_id) — so `native` is self.
      #
      # Safe against Capybara::Driver::Node#==, which compares `native ==
      # other.native` and would recurse forever on a self-returning `native`:
      # #== and #eql? below are full overrides that never call super and never
      # read #native.
      def native
        self
      end

      def text
        call("function() { return this.textContent }")
      end

      def accessible_name
        call("function() {}") # Apply the same detached-node guard as text.
        tree = driver.browser.page_command("Accessibility.getPartialAXTree", objectId: remote_object_id,
                                                                             fetchRelatives: false)
        tree.dig("nodes", 0, "name", "value").to_s
      end

      def all_text
        filter_text(call("function() { return this.textContent }"))
      end

      # Delegates to _lightpanda.visibleText, which gates on visibility (a
      # not-visible element reads as "" — WebDriver semantics) and otherwise
      # hands the rendered-text collection (block line breaks + display:none
      # descendant skipping) to native innerText (#2785/#2795). We normalize the
      # whitespace here to match Capybara's expected Chrome semantics.
      #
      # innerText puts a tab between table cells. The two Chrome drivers
      # disagree on it (verified 2026-11-19, Chrome for Testing 158): Cuprite
      # returns the tab ("Total due\t$0.00"), Selenium's WebDriver text a
      # space ("Total due $0.00"). The stock driver keeps the space, which is
      # what every released version returned and what `driven_by :selenium`
      # suites assert (Solidus "Tracking Number FOOBAR"); the opt-in Cuprite
      # registration keeps the tab (Driver#keep_cell_tabs?).
      def visible_text
        blanks, line_break = driver.keep_cell_tabs? ? TAB_KEEPING_BLANKS : BLANKS
        text = call(VISIBLE_TEXT_JS, driver.webdriver_text?)
        return call(WEBDRIVER_TEXT_JS) if text == false

        text.to_s
            .gsub(/\A[[:space:]&&[^\u00A0]]+/, "")
            .gsub(/[[:space:]&&[^\u00A0]]+\z/, "")
            .gsub(blanks, " ")
            .gsub(line_break, "\n")
            .tr("\u00A0", " ")
      end

      # [run of blanks, line break with the blanks around it]
      BLANKS = [/[ \t\f\v]+/, /[ \t\f\v]*\n[ \t\f\v\n]*/].freeze
      TAB_KEEPING_BLANKS = [/[ \f\v]+/, /[ \f\v]*\n[ \f\v\n]*/].freeze
      private_constant :BLANKS, :TAB_KEEPING_BLANKS

      def rect
        call(GET_RECT_JS)
      end

      def obscured?
        call(OBSCURED_JS)
      end

      # Returns true when the element's bounding rect has changed between two
      # samples taken `delay` seconds apart. Movement here is JS-driven (style
      # mutations), and getBoundingClientRect reflects it.
      def moving?(delay: MOVING_WAIT_DELAY)
        previous = rect
        sleep(delay)
        previous != rect
      end

      # Block until the element's rect stabilises across two consecutive
      # samples or `attempts` polls have elapsed (whichever first). Returns
      # the last rect read; never raises. Mirrors ferrum's wait_for_stop_moving
      # but no NodeMovingError because Lightpanda has no rendering loop, so a
      # caller silently proceeding with the last rect is the right default.
      def wait_for_stop_moving(delay: MOVING_WAIT_DELAY, attempts: MOVING_WAIT_ATTEMPTS)
        previous = rect
        attempts.times do
          sleep(delay)
          current = rect
          return current if current == previous

          previous = current
        end
        previous
      end

      # Quiet form of the `isConnected` guard every other operation carries:
      # true while the node is still attached to a live document, false once
      # it has been detached or its document navigated away (mirrors Ferrum's
      # `Node#exists?`, whose probe is `DOM.resolveNode`). Anything else that
      # goes wrong still raises — only "gone" is turned into false.
      def exists?
        call("function() { return true; }")
      rescue ObsoleteNode, NodeNotFoundError, NoExecutionContextError
        false
      end

      # Routed through #call (not a bare call_function_on) so a detached
      # host raises ObsoleteNode like every other node operation — Capybara's
      # automatic_reload then re-finds the host instead of silently reading
      # a stale shadowRoot.
      def shadow_root
        result = call(SHADOW_ROOT_JS, return_by_value: false)
        return nil unless result.is_a?(Hash) && result["objectId"]

        self.class.new(driver, result["objectId"])
      end

      # Smart property/attribute getter.
      # Returns resolved URLs for src/href, raw attributes otherwise.
      def [](name)
        call(PROPERTY_OR_ATTRIBUTE_JS, name.to_s)
      end

      # Selenium's native element reads live properties such as validationMessage
      # and returns strings. Capybara's [] has its own boolean and URL contract.
      def attribute(name)
        call(WEBDRIVER_ATTRIBUTE_JS, name.to_s)
      end

      def value
        call(GET_VALUE_JS)
      end

      def style(styles)
        styles.to_h { |style| [style, call(GET_STYLE_JS, style)] }
      end

      def click(keys = [], **options)
        dispatch_click(mouse_event_options(keys), options)
      end

      def right_click(keys = [], **options)
        dispatch_click(mouse_event_options(keys, button: 2), options)
      end

      def double_click(keys = [], **options)
        dispatch_click(mouse_event_options(keys, detail: 2), options)
      end

      def hover
        browser = driver.browser
        browser.prepare_user_input
        visible = call(<<~JS)
          function() {
            if (!this.checkVisibility({visibilityProperty: true})) return false;
            this.scrollIntoViewIfNeeded();
            return true;
          }
        JS
        raise MouseEventFailed.new(self, "Cannot hover a hidden element") unless visible

        quad = hover_quad(browser)
        raise MouseEventFailed.new(self, "Cannot find coordinates for hover") unless quad

        browser.mouse.move(x: (quad[0] + quad[4]) / 2.0, y: (quad[1] + quad[5]) / 2.0)
        nil
      end

      # Element targets use the browser's own scroll range and alignment.
      # Coordinate, position and offset scrolling retain their legacy behavior.
      def scroll_to(element, location, _position = nil)
        return unless element

        alignment = { top: "start", bottom: "end", center: "center" }.fetch(location)
        element.scroll_into_view(alignment)
      end

      def scroll_by(*); end

      # Dispatch an arbitrary DOM event by name. Picks the right Event
      # constructor for known mouse/focus/form names and falls back to a
      # generic Event for everything else (so callers can fire custom events
      # like `node.trigger('lp:custom')`).
      def trigger(event)
        driver.browser.prepare_user_input
        name = event.to_s
        if name == "click"
          driver.browser.wait_for_idle { call(TRIGGER_JS, name) }
        else
          call(TRIGGER_JS, name)
        end
      end

      # An Array for a field without `multiple` is a mistake in the spec:
      # typing its inspect string (`["a", "b"]`) hid it. Selenium raises with
      # this message (rack_test a TypeError), and Cuprite does since #389.
      # `multiple?` is read only for an Array, so plain sets cost no extra call.
      #
      # Options are Capybara's `fill_options` (defaults from
      # `Capybara.default_set_options`). `clear:` is Selenium's, see
      # #write_text. `rapid:` only tunes how fast Selenium and Cuprite type;
      # the value is written from JS here, so it changes nothing. Anything else
      # warns, as rack_test and Cuprite do, instead of being dropped silently.
      def set(value, **options)
        driver.browser.prepare_user_input
        warn_unsupported_set_options(options)
        if value.is_a?(Array) && !multiple?
          raise ArgumentError, "Value cannot be an Array when 'multiple' attribute is not present. Not a #{value.class}"
        end

        case tag_name
        when "input"
          fill_input(value, options[:clear])
        when "textarea"
          write_text(value.to_s, options[:clear])
        else
          # `contenteditable` cascades through descendants. Check
          # `isContentEditable`, then fall back to walking ancestors for
          # `contenteditable` since Lightpanda doesn't expose the property on
          # every element. EDITABLE_HOST_JS encapsulates that check.
          call("function(v) { this.innerHTML = v }", value.to_s) if call(EDITABLE_HOST_JS)
        end
      end

      # Capybara's drag-and-drop API (`Element#drop`). String/Pathname arguments
      # are file paths; Hash arguments are `{ mime_type => data }` string drops.
      # We assemble a `DataTransfer` and fire `dragenter` -> `dragover` -> `drop`
      # on this element, so HTML5 dropzones see the payload via
      # `event.dataTransfer`.
      #
      # Files reach the page through a hidden `<input type=file>`: it is
      # attached to this element's document, `DOM.setFileInputFiles` points it
      # at the paths (the browser reads the bytes off disk itself), and the
      # drop JS moves `input.files` into the
      # DataTransfer and removes the input. Previously the bytes were base64'd
      # into the `Runtime.callFunctionOn` message, which capped a drop at
      # ~70 MB under `--cdp-max-message-size` and pinned every byte in Ruby;
      # now the size ceiling is Lightpanda's own file handling. Paths are read
      # on the machine running Lightpanda (local for the spawned process),
      # exactly like `attach_file`.
      #
      # DataTransfer/DataTransferItem/DragEvent landed upstream in PR #2671
      # (build ≥6699) and are guaranteed by the MINIMUM_NIGHTLY_BUILD floor;
      # without them the drop JS raises "DataTransfer is not defined".
      def drop(*args)
        driver.browser.prepare_user_input
        paths, strings = partition_drop_args(args)
        input = paths.empty? ? nil : attach_drop_input(paths)
        call(DROP_JS, input, strings.to_json)
        nil
      end

      # Maps Capybara's documented drop_modifiers aliases onto the DragEvent
      # init keys (`ctrlKey`, `metaKey`, ...).
      DRAG_MODIFIER_ALIASES = { control: :ctrl, command: :meta, cmd: :meta }.freeze

      # Capybara's `Element#drag_to`. HTML5_DRAG_JS replays
      # Capybara's own Selenium HTML5_DRAG_DROP_SCRIPT: dragstart on the
      # draggable ancestor, then dragenter -> 2x dragover -> drop (accepted)
      # or dragleave (refused) -> dragend, setTimeout-paced, sharing one
      # DataTransfer so `setData` in the page's dragstart handler is readable
      # at drop. Runs through `evaluate_async` (the script signals
      # completion via the appended callback), so the drag has fully played out
      # before this method returns.
      #
      # The legacy path uses coordinate-based CDP mouse events. Auto-detection
      # only probes when an HTML5-draggable ancestor exists, since a plain
      # source already needs the legacy path.
      #
      # `steps:`/`scroll:` (legacy mouse-path knobs of other CDP drivers) are
      # accepted and ignored so suites migrating from them don't ArgumentError.
      def drag_to(other, html5: nil, delay: 0.05, drop_modifiers: [], **)
        driver.browser.prepare_user_input
        keys = Array(drop_modifiers).map { |m| DRAG_MODIFIER_ALIASES.fetch(m.to_sym, m.to_sym).to_s }
        html5 = !call(LEGACY_DRAG_CHECK_JS) if html5.nil?
        return pointer_drag_to(other, delay, keys) unless html5

        driver.browser.evaluate_async(HTML5_DRAG_JS, self, other, (delay * 1000).to_i, keys)
        nil
      end

      def select_option
        driver.browser.prepare_user_input
        call(SELECT_OPTION_JS)
      end

      def unselect_option
        driver.browser.prepare_user_input
        return unless call(UNSELECT_OPTION_JS) == "not_multiple"

        raise Capybara::UnselectNotAllowed, "Cannot unselect option from single select box."
      end

      # The trailing `wait_for_idle` mirrors #click, and for the same reason.
      # Since upstream #3264 (build >= 8842) `Input.dispatchKeyEvent` builds a
      # *trusted* KeyboardEvent, so Enter on a submit input / <a href> and
      # Space on a button or checkbox synthesize a real activation click —
      # which means a keystroke can now start a navigation. Before #3264 it
      # could not, which is why this settle step was historically absent; its
      # absence then showed up as `current_url` being read against the
      # outgoing document (test/features/keyboard_activation_test.rb).
      #
      # `wait_for_idle` sniffs for ~50 ms (Browser::SNIFF_WINDOW) for the
      # main frame to *start* navigating, then waits for the new document —
      # so a slow server round-trip is awaited, as after a click.
      def send_keys(*)
        driver.browser.prepare_user_input
        focus_for_typing
        driver.browser.keyboard.type(*)
        driver.browser.wait_for_idle
      end

      def tag_name
        # ShadowRoot/DocumentFragment have no tagName; report a stable label so
        # Capybara's failure messages can render `tag="ShadowRoot"`.
        # Memoized: an objectId points to a single DOM node whose tagName is
        # immutable for that node's lifetime.
        @tag_name ||= call("function() {
          if (this.nodeType === 11) return 'ShadowRoot';
          return this.tagName ? this.tagName.toLowerCase() : '';
        }")
      end

      def visible?
        call(VISIBLE_JS)
      end

      def checked?
        call("function() { return this.checked }")
      end

      def selected?
        call("function() { return !!this.selected }")
      end

      def disabled?
        call(DISABLED_JS)
      end

      def readonly?
        call("function() { return this.readOnly }")
      end

      def multiple?
        call("function() { return this.multiple }")
      end

      def path
        call(GET_PATH_JS)
      end

      # Ancestor chain from `parentNode` up to (but not including) `document`,
      # returned as Lightpanda::Node wrappers.
      def parents
        oids = driver.browser.parents_of(@remote_object_id)
        oids.map { |oid| self.class.new(driver, oid, frame_scoped: @frame_scoped) }
      end

      def find_xpath(selector, **hints)
        find_hinted("xpath", selector, hints)
      end

      def find_css(selector, **hints)
        find_hinted("css", selector, hints)
      end

      # Equality compares the underlying DOM node via backendNodeId, the only
      # identity that's stable across CDP calls. NO fast path on remote_object_id:
      # two wrappers with the same remote_object_id can resolve to different
      # backendNodeIds (one cached at 42, the other still nil from a transient
      # describeNode failure), and a remote-id fast path there would return `true`
      # while `#hash` returned different values, violating the hash contract.
      # When either side fails to resolve, the nodes are treated as not equal so
      # stale wrappers don't collapse onto each other.
      def ==(other)
        return false unless other.is_a?(self.class)

        left = backend_node_id
        right = other.backend_node_id
        !left.nil? && left == right
      end

      alias eql? ==

      # Hash on backendNodeId so equal nodes always hash the same. When
      # describeNode fails (returns nil) the bucket collapses to `nil.hash`;
      # combined with `==` returning false for nil-resolved nodes, Set/Hash
      # membership stays consistent (collisions are allowed for unequal objects).
      def hash
        backend_node_id.hash
      end

      def backend_node_id
        @backend_node_id ||= driver.browser.backend_node_id(@remote_object_id)
      rescue BrowserError
        nil
      end

      def move_pointer_by_offset(right, down)
        browser = driver.browser
        browser.prepare_user_input
        call("function() { this.scrollIntoViewIfNeeded(); }")
        quad = hover_quad(browser)
        raise MouseEventFailed.new(self, "Cannot find coordinates for pointer move") unless quad

        width, height = browser.viewport_size
        x = visible_center(quad[0], quad[4], width) + right
        y = visible_center(quad[1], quad[5], height) + down
        unless x.between?(0, width) && y.between?(0, height)
          raise MouseEventFailed.new(self, "Pointer target outside viewport")
        end

        browser.mouse.move(x: x, y: y)
      end

      protected

      def scroll_into_view(alignment)
        call("function(block) { this.scrollIntoView({block, behavior: 'instant'}); }", alignment)
      end

      # The element's center in the top page's viewport: CDP mouse input
      # takes top-level coordinates, so a frame's offset is added (same-origin
      # frames; a cross-origin frameElement is unreachable and adds nothing).
      def viewport_center
        call(VIEWPORT_CENTER_JS)
      end

      private

      def visible_center(start, finish, limit)
        ([start, 0].max + [finish, limit].min).fdiv(2).floor
      end

      # CDP quads include iframe offsets. The floor can return a zero-size
      # quad when the element lost its box between the visibility check and CDP.
      def hover_quad(browser)
        quads = browser.page_command("DOM.getContentQuads", objectId: @remote_object_id).fetch("quads")
        quads.find { |quad| quad[0] != quad[4] || quad[1] != quad[5] }
      rescue BrowserError => e
        raise unless e.code == -32_000 && e.message == "Could not compute content quads."

        nil
      end

      POINTER_DRAG_STEPS = 5
      CDP_MODIFIER_BITS = { "alt" => 1, "ctrl" => 2, "meta" => 4, "shift" => 8 }.freeze
      private_constant :POINTER_DRAG_STEPS, :CDP_MODIFIER_BITS

      # A drag that isn't HTML5 (Dragula, jsTree, SortableJS in fallback mode,
      # jQuery UI) follows the pointer: trusted mousedown on the source,
      # mousemoves with the button held, mouseup over the target. Lightpanda
      # hit-tests each CDP mouse event against its layout, so libraries see the element
      # under the pointer as in Chrome. Several moves, each after `delay`,
      # get past the libraries' drag thresholds and animation frames.
      def pointer_drag_to(other, delay, keys)
        from = viewport_center
        to = other.viewport_center
        modifiers = keys.uniq.sum { |k| CDP_MODIFIER_BITS.fetch(k, 0) }
        pointer(:mouseMoved, from)
        pointer(:mousePressed, from, button: "left", buttons: 1, clickCount: 1)
        1.upto(POINTER_DRAG_STEPS) do |step|
          sleep(delay)
          point = from.zip(to).map { |a, b| a + ((b - a) * step / POINTER_DRAG_STEPS) }
          pointer(:mouseMoved, point, button: "left", buttons: 1, modifiers: modifiers)
        end
        pointer(:mouseReleased, to, button: "left", buttons: 0, clickCount: 1, modifiers: modifiers)
        driver.browser.wait_for_idle
        nil
      end

      def pointer(type, (x, y), **params)
        driver.browser.page_command("Input.dispatchMouseEvent", type: type.to_s, x: x, y: y, **params)
      end

      def mouse_event_options(keys, button: 0, detail: 1)
        names = Array(keys).map(&:to_s)
        {
          bubbles: true, cancelable: true, button: button, detail: detail,
          shiftKey: names.include?("shift"), ctrlKey: names.intersect?(%w[control ctrl]),
          altKey: names.include?("alt"), metaKey: names.intersect?(%w[meta command]),
        }
      end

      # Keep the target and coordinates from the press across a delayed
      # release. A mousedown handler can rearrange the DOM during the delay.
      def dispatch_click(mouse, options)
        browser = driver.browser
        browser.prepare_user_input
        offset = click_offset(options)
        delay = options[:delay].to_f
        browser.wait_for_idle do
          if delay.positive?
            run_delayed_click(browser, mouse, offset, delay)
          else
            call(CLICK_JS, mouse, offset, false)
          end
        end
      end

      def run_delayed_click(browser, mouse, offset, delay)
        release_id = call(CLICK_JS, mouse, offset, true, return_by_value: false).fetch("objectId")
        sleep(delay)
        release_click(browser, release_id)
      ensure
        browser.release_object(release_id) if release_id
      end

      def release_click(browser, object_id)
        browser.call_function_on(object_id, "function() { this(); }")
      rescue NoExecutionContextError
        # The press navigated away. The old document has nothing to release.
      end

      # Capybara passes x:/y: together (it raises on one alone). They are
      # measured from the element's center when Capybara.w3c_click_offset is
      # on, from its top-left corner when off; without them the pointer is at
      # the center. CLICK_JS turns this into clientX/clientY from the
      # element's rect, so a handler reading the pointer position sees where
      # Chrome would have clicked.
      def click_offset(options)
        return nil if options[:x].nil? || options[:y].nil?

        { x: options[:x], y: options[:y], w3c: driver.session_options.w3c_click_offset }
      end

      def find_hinted(method, selector, hints)
        driver.browser.find_within_hinted(@remote_object_id, method, selector, self.class.hint_spec(**hints))
              .map { |oid, cache| self.class.new(driver, oid, cache, frame_scoped: @frame_scoped) }
      end

      def implicit_submit
        call(IMPLICIT_SUBMIT_JS)
        driver.browser.wait_for_idle
      end

      TEXT_LIKE_INPUT_TYPES = %w[text email password url tel search number].freeze
      private_constant :TEXT_LIKE_INPUT_TYPES

      def fill_input(value, clear = nil)
        type = self["type"]
        case type
        when "checkbox", "radio"
          call(SET_CHECKBOX_JS, value ? true : false)
        when "file"
          # DOM.setFileInputFiles (PR #2635, build ≥6625) sets input.files +
          # fires change; multipart form submission carries the bytes upstream
          # (PR #2654, build ≥6672, webapi/net/FormData.zig). Both halves are in
          # the floor, so attach_file uploads end-to-end. `value` is a path
          # String or Array<String> (multiple: true); cast each element so a
          # Pathname / non-string locator still serializes over CDP.
          driver.browser.set_file_input_files(@remote_object_id, Array(value).map(&:to_s))
        when "date"
          call(SET_VALUE_JS, format_date_value(value))
        when "time"
          call(SET_VALUE_JS, format_time_value(value))
        when "datetime-local"
          call(SET_VALUE_JS, format_datetime_value(value))
        when "month"
          call(SET_VALUE_JS, format_month_value(value))
        when "week"
          call(SET_VALUE_JS, format_week_value(value))
        else
          fill_text_input(type, value.to_s, clear)
        end
      end

      # HTML implicit-submission: a trailing \n in a text-like input is like the
      # user pressing Enter — submits the form when there's a default submit
      # button OR exactly one text control. Strip the \n, set the value, then
      # trigger submission via IMPLICIT_SUBMIT_JS. With `clear:` as an Array
      # the value is typed, and a typed "\n" is already the Enter key.
      def fill_text_input(type, str, clear = nil)
        submit = str.end_with?("\n") && TEXT_LIKE_INPUT_TYPES.include?(type) && !clear.is_a?(Array)
        write_text(submit ? str.chomp : str, clear)
        implicit_submit if submit
      end

      SET_OPTIONS = %i[clear rapid].freeze
      CLEAR_ERROR = "clear: takes nil, :none, :backspace or an Array of keys"
      private_constant :SET_OPTIONS, :CLEAR_ERROR

      # Selenium's `clear:` for text fields (Capybara::Selenium::Node#set_text,
      # Cuprite since 0.21):
      # - nil replaces the value.
      # - :none appends to it: a suite building a value across steps relies on
      #   that, and replacing it loses the earlier text.
      # - :backspace deletes the value key by key before typing. It ends with
      #   the new value, so it is written like nil.
      # - An Array of keys is pressed before the value is typed at the caret,
      #   as Selenium does (`[[:control, "a"], :backspace]` clears the field).
      # Anything else raises before the field changes, as Cuprite does.
      def write_text(str, clear)
        case clear
        when nil, :backspace then write_value(truncate_to_maxlength(str))
        when :none then write_value(truncate_to_maxlength(value.to_s + str))
        when Array then send_keys(*clear, str)
        else raise ArgumentError, CLEAR_ERROR
        end
      end

      # A value written by script never counts as a user edit, so it can't be
      # tooShort or tooLong: `minlength` and `maxlength` only judge a value the
      # user typed, in Chrome as in Lightpanda. Filling "abc" into a
      # minlength=4 field left it valid, and a form's "too short" message never
      # showed. For a field with either attribute, write all but the last
      # character, then type that one as a real key so the browser marks the
      # value as edited. A user edit also leaves a `change` pending until the
      # field loses focus, so COMMIT_EDIT_JS blurs and refocuses it: the
      # browser fires that one trusted `change` now, as SET_VALUE_JS does for
      # other fields, and not a second one when the next field takes focus.
      def write_value(str)
        return call(SET_VALUE_JS, str) if str.empty?

        last_char = call(SET_PREFIX_JS, str)
        return call(SET_VALUE_JS, str) if last_char.nil?
        return if last_char == false

        focus_for_typing(move_caret_to_end: true)
        driver.browser.keyboard.type_character(last_char)
        call(COMMIT_EDIT_JS)
        driver.browser.wait_for_idle
      end

      # Takes focus for the keys that follow, once no Turbo focus restoration
      # is pending: one landing between this call and a key would send the key
      # to another field. The check and the focus share one JS call, and a
      # stream rendered later restores focus to this node, so nothing is left
      # to race. Focus is not checked again while typing: a page that moves it
      # on purpose (one-digit code fields) looks the same as Turbo.
      #
      # The JS answers nil once focused, else whether the node already had
      # focus: its caret must then survive losing focus during the wait.
      def focus_for_typing(move_caret_to_end: false)
        deadline = Utils::Wait.deadline(Browser::FOCUS_RESTORATION_WAIT)
        keep_caret = false
        loop do
          driver.browser.focus_unreachable_frames if @frame_scoped
          expired = Utils::Wait.monotonic_time > deadline
          had_focus = call(SEND_KEYS_FOCUS_JS, move_caret_to_end, keep_caret, expired)
          return if had_focus.nil?

          keep_caret ||= had_focus
          sleep Browser::FOCUS_RESTORATION_INTERVAL
        end
      end

      def warn_unsupported_set_options(options)
        unsupported = options.keys - SET_OPTIONS
        return if unsupported.empty?

        warn "Options passed to Node#set but capybara-lightpanda doesn't support " \
             "#{unsupported.map(&:inspect).join(', ')} - ignoring"
      end

      # Format helpers for Date/Time/DateTime values passed to date/time/datetime-local
      # inputs. Mirror Capybara::Selenium's SettableValue so a Ruby Time fills the
      # field with the same string the user would type.
      def format_date_value(value)
        return value.to_s if value.is_a?(String) || !value.respond_to?(:to_date)

        value.to_date.iso8601
      end

      def format_time_value(value)
        return value.to_s if value.is_a?(String) || !value.respond_to?(:to_time)

        value.to_time.strftime("%H:%M")
      end

      def format_datetime_value(value)
        return value.to_s if value.is_a?(String) || !value.respond_to?(:to_time)

        value.to_time.strftime("%Y-%m-%dT%H:%M")
      end

      def format_month_value(value)
        return value.to_s if value.is_a?(String) || !value.respond_to?(:to_date)

        value.to_date.strftime("%Y-%m")
      end

      # ISO 8601 week-of-year, "%G" giving the ISO week-numbering year so that
      # the last days of December that belong to week 1 of the next year are
      # rendered with the correct year. Matches what the user would type into
      # a `<input type=week>` field.
      def format_week_value(value)
        return value.to_s if value.is_a?(String) || !value.respond_to?(:to_date)

        value.to_date.strftime("%G-W%V")
      end

      # `maxlength` only constrains user typing, not direct value assignment, but
      # Selenium-style drivers truncate to match what a user would have ended up
      # with. Honor it explicitly so Capybara-shared specs behave the same.
      def truncate_to_maxlength(str)
        max = self["maxlength"]
        return str unless max

        n = max.to_i
        n.positive? ? str[0, n] : str
      end

      # Split `drop` arguments into file descriptors and string-data descriptors.
      # Strings/Pathnames (Capybara normalizes `#to_path`) are file paths, read
      # here and base64-encoded so binary content survives the JSON hop; Hashes
      # are `{ type => data }` string drops. Returns `[files, strings]`.
      def partition_drop_args(args)
        paths = []
        strings = []
        args.each do |arg|
          if arg.is_a?(Hash)
            arg.each { |type, data| strings << { type: type.to_s, data: data.to_s } }
          else
            paths << File.expand_path(arg.to_s)
          end
        end
        [paths, strings]
      end

      # Hidden `<input type=file multiple>` in this element's own document (so
      # drops inside an iframe stay in that frame's DOM), pre-loaded via
      # DOM.setFileInputFiles. Returned as a Node so it can be bound as a
      # callFunctionOn argument; DROP_JS removes it once the files are moved.
      def attach_drop_input(paths)
        oid = call(CREATE_DROP_INPUT_JS, return_by_value: false)["objectId"]
        driver.browser.set_file_input_files(oid, paths)
        self.class.new(driver, oid)
      end

      # Whitespace-normalized text. Capybara's text matchers compare
      # against this, and Lightpanda's textContent preserves source-template whitespace
      # differently than Chrome — without normalization, multi-line fixtures fail
      # `text: "Line\nLine"` matchers.
      def filter_text(text)
        text.to_s
            .gsub(/[\u200B\u200E\u200F]/, "")
            .gsub(/[ \n\f\t\v\u2028\u2029]+/, " ")
            .gsub(/\A[[:space:]&&[^\u00A0]]+/, "")
            .gsub(/[[:space:]&&[^\u00A0]]+\z/, "")
            .tr("\u00A0", " ")
      end

      # Centralized command dispatch via Runtime.callFunctionOn.
      # The function runs with `this` bound to the DOM element by CDP.
      # JS bodies may reference `_lightpanda.*` helpers — they're registered via
      # Page.addScriptToEvaluateOnNewDocument in every document (top frame and
      # iframes alike), so the namespace is available wherever `this` lives.
      #
      # The supplied declaration is wrapped with an `isConnected` guard so a
      # detached node raises ObsoleteNode (in Driver#invalid_element_errors)
      # instead of returning stale data from V8's still-live reference. After
      # a DOM mutation like `replaceWith`, the cached objectId still resolves
      # to the detached node, so reads succeed quietly and Capybara's
      # automatic_reload never re-runs the original query. A frame-scoped node
      # whose document has lost its window is obsolete too (see
      # DISCARDED_DOCUMENT_CHECK).
      def call(function_declaration, *args, return_by_value: true)
        guarded = wrap_with_attached_guard(function_declaration)
        driver.browser.with_default_context_wait do
          driver.browser.call_function_on(@remote_object_id, guarded, *args,
                                          return_by_value: return_by_value)
        end
      rescue JavaScriptError => e
        if e.message.include?(OBSOLETE_NODE_MARKER)
          raise ObsoleteNode.new(self, "Node is no longer attached to the document")
        end

        raise
      end

      OBSOLETE_NODE_MARKER = "LIGHTPANDA_OBSOLETE_NODE"

      # When an iframe navigates, Chrome destroys the old document's context,
      # so calls on its nodes fail and Capybara re-finds them. Lightpanda keeps
      # the context alive: the node stays `isConnected` and answers from the
      # discarded document, whose `defaultView` is null. Only for frame-scoped
      # nodes: a script-built document (DOMParser, createHTMLDocument) has no
      # window either, and its nodes stay usable. `|| this` covers a Document
      # node, whose ownerDocument is null.
      DISCARDED_DOCUMENT_CHECK = " || (this.ownerDocument || this).defaultView === null"
      private_constant :OBSOLETE_NODE_MARKER, :DISCARDED_DOCUMENT_CHECK

      def wrap_with_attached_guard(function_declaration)
        <<~JS
          function() {
            if (!this.isConnected#{DISCARDED_DOCUMENT_CHECK if @frame_scoped}) throw new Error(#{OBSOLETE_NODE_MARKER.inspect});
            return (#{function_declaration}).apply(this, arguments);
          }
        JS
      end

      # We dispatch a `MouseEvent` (not a generic `Event`) because Turbo's link
      # and form interceptors guard with `event instanceof MouseEvent` before
      # they consider intercepting — a synthetic `Event('click')` is silently
      # ignored by Turbo Frame / Drive, and CLICK_JS would then fall through to
      # the manual default action below, which does a full-page navigation
      # instead of a frame swap.
      #
      # Submit buttons (`<input type=submit>`, `<input type=image>`,
      # `<button type=submit>`): native click on the dispatched MouseEvent
      # already runs the form-submission default action via Frame.submitForm
      # in Lightpanda (extension of PR #2312 for image to all submit
      # variants). A manual `form.requestSubmit(this)` here would fire a
      # second SubmitEvent and double-submit the form — observed on nightly
      # 6167 as duplicate `turbo:submit-start` events; the first request
      # gets aborted by the second and Turbo never renders the response.
      CLICK_JS = <<~JS
        function(mouseOptions, offset, delayed) {
          var EventCtor = (typeof MouseEvent !== 'undefined') ? MouseEvent : Event;
          // Pointer position, from the clicked element's own rect (in its own
          // document's viewport, so a frame's element gets frame coordinates).
          // The center by default, as a real pointer click; with an offset,
          // from the center (W3C) or the top-left corner. The target is not
          // re-hit-tested: an offset outside the element still targets it.
          var rect = this.getBoundingClientRect();
          var px, py;
          if (offset && !offset.w3c) {
            px = rect.left + offset.x;
            py = rect.top + offset.y;
          } else {
            px = rect.left + rect.width / 2 + (offset ? offset.x : 0);
            py = rect.top + rect.height / 2 + (offset ? offset.y : 0);
          }
          mouseOptions = { ...mouseOptions, clientX: px, clientY: py, screenX: px, screenY: py };
          // Emulate coordinate hit-testing without trusting layout. In a real
          // browser a pointer click on a container lands on its frontmost
          // descendant: THAT element is the event target, and the sequence
          // bubbles UP from there (so the container's own handlers still fire).
          // Lightpanda's approximate geometry makes elementFromPoint(center)
          // unreliable. For a plain non-interactive wrapper we walk DOWN to the
          // first visible child, repeatedly, stopping at the first element that
          // is itself interactive or carries a click handler (onclick /
          // role=button). That lands on the element a centered pointer would
          // hit, so widgets that bind their handlers on an inner node fire:
          // select2 v3 binds its open handler on the inner .select2-choice
          // (single, mousedown) / .select2-choices (multi, click), the FIRST
          // child of the .select2-container that Capybara helpers click. We
          // can't use "single visible child" as a guard — select2 keeps an
          // offscreen .select2-focusser <input> sibling that has no geometry to
          // distinguish, so it reads as a second visible child. That's why the
          // first step always descends, but below `this` the walk stops at an
          // element with several visible children: a centred pointer lands on
          // that element, not inside its first child. A multi select2 holding
          // a choice is the case: descending into the choice is a click
          // select2 deliberately ignores, while the choices list opens it.
          // The walk also stops at an element holding text of its own: the
          // centred pointer lands on that text, not on a small child beside
          // it. A select2 v4 with allowClear renders `<span>×</span>Alpha`,
          // and descending pressed the "×", which cleared the selection.
          // The descent never starts from an interactive element, so a normal
          // button/link/input click still lands exactly on `this`.
          var INTERACTIVE = { A: 1, BUTTON: 1, INPUT: 1, SELECT: 1, TEXTAREA: 1,
                              OPTION: 1, LABEL: 1, SUMMARY: 1 };
          var hit = this;
          while (!INTERACTIVE[hit.tagName] &&
                 !hit.hasAttribute('onclick') &&
                 hit.getAttribute('role') !== 'button') {
            var next = null, visible = 0, ch = hit.children;
            for (var i = 0; i < ch.length; i++) {
              if (!window._lightpanda || _lightpanda.isVisible(ch[i])) {
                visible++;
                if (!next) next = ch[i];
              }
            }
            if (!next || (hit !== this && visible > 1)) break;
            var ownText = false;
            for (var n = hit.firstChild; n && !ownText; n = n.nextSibling) {
              ownText = n.nodeType === 3 && n.nodeValue.trim() !== '';
            }
            if (ownText) break;
            hit = next;
          }
          // Real pointer clicks are a mousedown -> mouseup -> click sequence,
          // and widgets like select2 open on `mousedown`, not `click`.
          // Cancelling mousedown suppresses focus/text-selection in a real
          // browser but never the click, so the click below is dispatched
          // unconditionally.
          var held = { ...mouseOptions, buttons: mouseOptions.button === 2 ? 2 : 1 };
          var pressed = hit.dispatchEvent(new EventCtor('mousedown', held));
          // mousedown's default action moves focus. Ours is untrusted, so the
          // browser won't do it (and since upstream #3702 its click handling
          // doesn't either): focus what the press landed on, or blur the
          // current field when it landed on nothing focusable — Chrome's
          // behavior, and what `click` then `page.send_keys` relies on.
          if (pressed && window._lightpanda) {
            var doc = hit.ownerDocument;
            var focusTarget = _lightpanda.pointerFocusTarget(hit);
            if (focusTarget) {
              if (doc.activeElement !== focusTarget) focusTarget.focus();
            } else if (doc.activeElement && doc.activeElement !== doc.body && doc.activeElement.blur) {
              doc.activeElement.blur();
            }
          }
          // Chrome opens the context menu on press, before the release.
          if (mouseOptions.button === 2) hit.dispatchEvent(new EventCtor('contextmenu', { ...held, detail: 0 }));
          if (delayed) return release;
          release();

          function release() {
            if (!hit.isConnected || !hit.ownerDocument.defaultView) return;
            if (mouseOptions.button === 2) {
              hit.dispatchEvent(new EventCtor('mouseup', mouseOptions));
              return;
            }
            hit.dispatchEvent(new EventCtor('mouseup', mouseOptions));
            var clickEvt = new EventCtor('click', mouseOptions);
            // A link to a scheme the browser can't fetch (mailto:, tel:, sms:…)
            // goes to an external app in Chrome and the page stays. The link's
            // own activation is a no-op for it since upstream #3940 (10536, in
            // the floor); don't navigate to it ourselves either.
            var link = hit.closest ? hit.closest('a[href]') : null;
            var scheme = link && /^\\s*([a-z][a-z0-9+.-]*):/i.exec(link.getAttribute('href'));
            var external = !!scheme && !/^(https?|about|blob|data|file|javascript)$/i.test(scheme[1]);
            var notCancelled = hit.dispatchEvent(clickEvt);
            if (mouseOptions.detail === 2) hit.dispatchEvent(new EventCtor('dblclick', mouseOptions));
            if (external || !notCancelled || clickEvt.defaultPrevented) return;
            // Native activation has already started the download (upstream
            // #4124, 11097, in the floor). Navigating again cancels it and
            // replaces the document. Keep the complete synthetic event sequence
            // and its cancellation, but stop here.
            if (link && link.hasAttribute('download')) return;
            var tag = hit.tagName;
            // A `javascript:` link never navigates: the click's own activation
            // behavior has already run its code. Assigning it to location.href
            // makes Lightpanda request `http://javascript:…`, and since upstream
            // #3843 (build 10261) that failed navigation leaves the page with no
            // execution context — `href="javascript:void(0)"` toggles (select2,
            // Bootstrap) killed the page (lightpanda-io/browser#3898).
            if (tag === 'A' && /^\\s*javascript:/i.test(hit.getAttribute('href') || '')) return;
            if (tag === 'A' && hit.href && hit.target !== '_blank') {
              // Navigate the link's own window, never the bare `window`:
              // Lightpanda runs callFunctionOn in the top document's context
              // even for a node inside an iframe, so `window` would be the top
              // window and a link clicked in a frame replaced the whole page.
              var own = hit.ownerDocument.defaultView || window;
              var target = (hit.target || '').toLowerCase();
              var win = (target === '_top' && own.top) || (target === '_parent' && own.parent) || own;
              // Same-document fragment-only navigation: just update hash (or do
              // nothing if identical). Mirrors Chrome — assigning location.href
              // to a same-document URL on Lightpanda triggers a real navigation
              // tick that cancels pending setTimeout callbacks and clears form
              // values, which breaks any test driving DOM updates from a click
              // handler on `<a href="#...">`.
              var dest = new URL(hit.href, hit.ownerDocument.baseURI);
              var here = new URL(win.location.href);
              if (dest.origin === here.origin && dest.pathname === here.pathname &&
                  dest.search === here.search) {
                if (dest.hash !== here.hash) {
                  win.location.hash = dest.hash;
                }
              } else {
                win.location.href = hit.href;
              }
            }
          }
        }
      JS

      # Picks the right Event constructor based on the event name so listeners
      # that key on `event instanceof MouseEvent` / `instanceof SubmitEvent`
      # see what they expect; everything else goes
      # through a generic Event so custom names ("turbo:load", "lp:custom")
      # still dispatch. Each constructor is feature-detected (`typeof X !==
      # 'undefined'`) before use so a missing IDL on Lightpanda falls back
      # to plain Event rather than throwing.
      TRIGGER_JS = <<~JS
        function(name) {
          var MOUSE = ['click','dblclick','mousedown','mouseenter','mouseleave',
                       'mousemove','mouseover','mouseout','mouseup','contextmenu'];
          var FOCUS = ['blur','focus','focusin','focusout'];
          var init = { bubbles: true, cancelable: true };
          var event;
          if (MOUSE.indexOf(name) !== -1 && typeof MouseEvent !== 'undefined') {
            event = new MouseEvent(name, init);
          } else if (FOCUS.indexOf(name) !== -1 && typeof FocusEvent !== 'undefined') {
            event = new FocusEvent(name, init);
          } else if (name === 'submit' && typeof SubmitEvent !== 'undefined') {
            event = new SubmitEvent(name, init);
          } else if (name === 'input' && typeof InputEvent !== 'undefined') {
            // inputType is what typing sends; a plain Event leaves it undefined.
            event = new InputEvent(name, { bubbles: true, cancelable: false, inputType: 'insertText' });
          } else {
            event = new Event(name, init);
          }
          this.dispatchEvent(event);
        }
      JS

      CREATE_DROP_INPUT_JS = <<~JS
        function() {
          var doc = this.ownerDocument || document;
          var input = doc.createElement('input');
          input.type = 'file';
          input.multiple = true;
          input.style.display = 'none';
          input.setAttribute('data-lightpanda-drop-input', '');
          (doc.body || doc.documentElement).appendChild(input);
          return input;
        }
      JS

      # Build a DataTransfer from the pre-loaded hidden input (files) and the
      # JSON string payloads (typed items), then replay the HTML5 drop sequence
      # on this element. The input is removed once its files are moved.
      DROP_JS = <<~JS
        function(input, stringsJson) {
          var el = this;
          var dt = new DataTransfer();
          if (input) {
            for (var i = 0; i < input.files.length; i++) dt.items.add(input.files[i]);
            input.remove();
          }
          JSON.parse(stringsJson).forEach(function(s) {
            dt.items.add(s.data, s.type);
          });
          ['dragenter', 'dragover', 'drop'].forEach(function(name) {
            el.dispatchEvent(new DragEvent(name, { bubbles: true, cancelable: true, dataTransfer: dt }));
          });
        }
      JS

      VIEWPORT_CENTER_JS = <<~JS
        function() {
          var r = this.getBoundingClientRect();
          var x = r.left + r.width / 2, y = r.top + r.height / 2;
          var win = this.ownerDocument.defaultView, frame;
          while (win && (frame = (function() { try { return win.frameElement; } catch (e) { return null; } })())) {
            var fr = frame.getBoundingClientRect();
            x += fr.left; y += fr.top;
            win = frame.ownerDocument.defaultView;
          }
          return [x, y];
        }
      JS

      # Probe only a potential HTML5 drag: a canceling or propagation-stopping
      # mousedown handler can indicate that a draggable item uses a pointer
      # library instead. Release the probe so its listeners can stop tracking.
      LEGACY_DRAG_CHECK_JS = <<~JS
        function() {
          var el = this;
          while (el && !el.draggable) el = el.parentElement;
          if (!el) return true;

          var doc = this.ownerDocument;
          var event = new MouseEvent('mousedown', { bubbles: true, cancelable: true });
          var reachedDocument = false;
          var observe = function(ev) { if (ev === event) reachedDocument = true; };
          doc.addEventListener('mousedown', observe);
          try {
            var uncanceled = this.dispatchEvent(event);
          } finally {
            doc.removeEventListener('mousedown', observe);
            this.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true }));
          }
          return !reachedDocument || !uncanceled;
        }
      JS

      # Ported from Capybara's Selenium driver
      # (capybara/selenium/extensions/html5_drag.rb, HTML5_DRAG_DROP_SCRIPT) —
      # kept close to ease future syncs. Unlike the original, a drag ends the
      # way it does in a browser: `drop` if the target accepted it (cancelled
      # the last dragover), otherwise `dragleave`, never both. Selenium's
      # script fired `dragleave` before `drop`, and Pragmatic drag and drop
      # reads a relatedTarget-less `dragleave` as the drag leaving the window,
      # so the drop landed on nothing. Two port bugs are fixed too:
      # pointOnRect read `rectPt.top` (a DOMPoint has none, so a target
      # entered from above or below got the source's center as its entry
      # point), and `key` leaked as a global. Cuprite made the same changes
      # (rubycdp/cuprite#343). The
      # `source.draggable` reads are native — the HTMLElement.draggable IDL
      # shipped upstream in #3257 (build 8793, guaranteed by the floor; the
      # `_lightpanda.isDraggable` polyfill was retired with that bump).
      # Coordinates come from getBoundingClientRect, which Lightpanda
      # synthesizes without layout — dropzones reading clientX/Y get
      # plausible-but-synthetic (integer since #3259) numbers.
      #
      # One deliberate deviation: the target is centered by
      # `scrollCenterIntoView`, not `scrollIntoView({block: 'center'})`.
      # Lightpanda's scrollIntoView ignores its options and aligns the
      # element's top with the viewport's, and since upstream #3658 (nightly
      # 10661) rects follow the scroll, so a source just above the target
      # left the viewport and the first dragover carried a negative clientY.
      # The helper does what Chrome does (element center at viewport center,
      # clamped to the scrollable range), measuring against the root's rect
      # so it holds whether or not the build's rects follow the scroll.
      # Pinned by `drag_test.rb`.
      HTML5_DRAG_JS = <<~JS
        function scrollCenterIntoView(el) {
          var doc = el.ownerDocument, win = doc.defaultView;
          var rect = el.getBoundingClientRect();
          var root = doc.documentElement.getBoundingClientRect();
          var x = rect.left - root.left + rect.width / 2 - win.innerWidth / 2;
          var y = rect.top - root.top + rect.height / 2 - win.innerHeight / 2;
          win.scrollTo(Math.max(0, x), Math.max(0, y));
        }

        function rectCenter(rect){
          return new DOMPoint(
            (rect.left + rect.right)/2,
            (rect.top + rect.bottom)/2
          );
        }

        function pointOnRect(pt, rect) {
          var rectPt = rectCenter(rect);
          var slope = (rectPt.y - pt.y) / (rectPt.x - pt.x);

          if (pt.x <= rectPt.x) { // left side
            var minXy = slope * (rect.left - pt.x) + pt.y;
            if (rect.top <= minXy && minXy <= rect.bottom)
              return new DOMPoint(rect.left, minXy);
          }

          if (pt.x >= rectPt.x) { // right side
            var maxXy = slope * (rect.right - pt.x) + pt.y;
            if (rect.top <= maxXy && maxXy <= rect.bottom)
              return new DOMPoint(rect.right, maxXy);
          }

          if (pt.y <= rectPt.y) { // top side
            var minYx = (rect.top - pt.y) / slope + pt.x;
            if (rect.left <= minYx && minYx <= rect.right)
              return new DOMPoint(minYx, rect.top);
          }

          if (pt.y >= rectPt.y) { // bottom side
            var maxYx = (rect.bottom - pt.y) / slope + pt.x;
            if (rect.left <= maxYx && maxYx <= rect.right)
              return new DOMPoint(maxYx, rect.bottom);
          }

          return new DOMPoint(pt.x,pt.y);
        }

        function dragEnterTarget() {
          scrollCenterIntoView(target);
          var targetRect = target.getBoundingClientRect();
          var sourceCenter = rectCenter(source.getBoundingClientRect());

          for (var i = 0; i < drop_modifier_keys.length; i++) {
            var key = drop_modifier_keys[i];
            if (key == "control"){
              key = "ctrl"
            }
            opts[key + 'Key'] = true;
          }

          var dragEnterEvent = new DragEvent('dragenter', opts);
          target.dispatchEvent(dragEnterEvent);

          // fire 2 dragover events to simulate dragging with a direction
          var entryPoint = pointOnRect(sourceCenter, targetRect)
          var dragOverOpts = Object.assign({clientX: entryPoint.x, clientY: entryPoint.y}, opts);
          var dragOverEvent = new DragEvent('dragover', dragOverOpts);
          target.dispatchEvent(dragOverEvent);
          window.setTimeout(dragOnTarget, step_delay);
        }

        function dragOnTarget() {
          var targetCenter = rectCenter(target.getBoundingClientRect());
          var dragOverOpts = Object.assign({clientX: targetCenter.x, clientY: targetCenter.y}, opts);
          var dragOverEvent = new DragEvent('dragover', dragOverOpts);
          target.dispatchEvent(dragOverEvent);
          window.setTimeout(dragEnd, step_delay, dragOverEvent.defaultPrevented, dragOverOpts);
        }

        function dragEnd(drop, dragOverOpts) {
          var dragEndOptions = Object.assign({}, opts, dragOverOpts);
          var dropOrLeaveEvent = new DragEvent(drop ? 'drop' : 'dragleave', dragEndOptions);
          target.dispatchEvent(dropOrLeaveEvent);
          var dragEndEvent = new DragEvent('dragend', dragEndOptions);
          source.dispatchEvent(dragEndEvent);
          callback.call(true);
        }

        var source = arguments[0],
            target = arguments[1],
            step_delay = arguments[2],
            drop_modifier_keys = arguments[3],
            callback = arguments[4];

        var dt = new DataTransfer();
        var opts = { cancelable: true, bubbles: true, dataTransfer: dt };

        while (source && !source.draggable) {
          source = source.parentElement;
        }

        if (source.tagName == 'A'){
          dt.setData('text/uri-list', source.href);
          dt.setData('text', source.href);
        }
        if (source.tagName == 'IMG'){
          dt.setData('text/uri-list', source.src);
          dt.setData('text', source.src);
        }

        var dragEvent = new DragEvent('dragstart', opts);
        source.dispatchEvent(dragEvent);

        window.setTimeout(dragEnterTarget, step_delay);
      JS

      VISIBLE_JS = "function() { return _lightpanda.isVisible(this); }"

      VISIBLE_TEXT_JS = <<~JS
        function(webdriver) {
          if (webdriver && _lightpanda.hasTextareaText(this)) return false;
          return _lightpanda.visibleText(this);
        }
      JS
      # Send the atom only when a visible textarea contributes its child text.
      # Resolve the atom's global references in the element's document.
      WEBDRIVER_TEXT_JS = <<~JS.freeze
        function() {
          const document = this.ownerDocument, window = document.defaultView;
          // Some builds expose an empty computed white-space value. Use the
          // inherited value or the HTML default before the atom folds text.
          function defaultWhiteSpace(element) {
            for (let el = element; el; el = el.parentElement) {
              const value = window.getComputedStyle(el).getPropertyValue("white-space");
              if (value) return value;
              if (el.localName === "textarea") return "pre-wrap";
              if (el.localName === "pre" || el.localName === "listing" || el.localName === "xmp") return "pre";
            }
            return "normal";
          }
          return (#{File.read(File.expand_path('vendor/selenium-atoms/get_text.js', __dir__))})(this);
        }
      JS

      # Capybara supplies its own getAttribute atom to the Selenium bridge.
      WEBDRIVER_ATTRIBUTE_JS = <<~JS
        function(name) {
          const key = name.toLowerCase();
          const tag = this.localName;
          const markup = attr => this.getAttributeNode(attr)?.value ?? null;
          if (key === 'style') return this.style?.cssText ?? null;
          if ((tag === 'a' && key === 'href') || (tag === 'img' && key === 'src')) {
            const raw = markup(key);
            if (!raw) return raw;
            const url = this[key];
            if (url && typeof url === 'object') return { baseVal: url.baseVal, animVal: url.animVal };
            return url;
          }
          if (key === 'selected' || key === 'checked') {
            if (tag === 'option') return this.selected ? 'true' : null;
            if (tag === 'input' && (this.type === 'checkbox' || this.type === 'radio')) {
              return this.checked ? 'true' : null;
            }
          }
          if (key === 'spellcheck') {
            const raw = markup(key);
            return /^(true|false)$/i.test(raw) ? raw.toLowerCase() : String(this.spellcheck);
          }
          const prop = name === 'class' ? 'className' : name === 'readonly' ? 'readOnly' : name;
          let value;
          try { value = this[prop]; } catch (_) { return markup(name); }
          if (value == null || typeof value === 'object' || typeof value === 'function') return markup(name);
          return String(value);
        }
      JS

      PROPERTY_OR_ATTRIBUTE_JS = <<~JS
        function(name) {
          var tag = this.tagName.toLowerCase();
          if ((tag === 'img' && name === 'src') ||
              (tag === 'a' && name === 'href') ||
              (tag === 'link' && name === 'href') ||
              (tag === 'script' && name === 'src') ||
              (tag === 'form' && name === 'action')) {
            if (this.hasAttribute(name)) return this[name];
            return null;
          }
          // Boolean attributes: the static `checked`/`selected`/etc.
          // attribute reflects only the default (form-reset) state.
          // The live property tracks the current state, which is what
          // Capybara's `node['checked']` etc. semantics need.
          var BOOL_PROP = { checked: 'checked', selected: 'selected',
                            disabled: 'disabled', multiple: 'multiple',
                            readonly: 'readOnly', hidden: 'hidden',
                            autofocus: 'autofocus', required: 'required' };
          var prop = BOOL_PROP[name.toLowerCase()];
          if (prop && this[prop] !== undefined) return this[prop];
          if (this.hasAttribute(name)) return this.getAttribute(name);
          // Property-only fallback: things like `validationMessage` have no
          // backing HTML attribute. Return primitives only — DOM-node properties
          // (form, options, etc.) shouldn't leak through.
          var live = this[name];
          if (live === null || live === undefined) return null;
          var t = typeof live;
          return (t === 'string' || t === 'number' || t === 'boolean') ? live : null;
        }
      JS

      GET_VALUE_JS = <<~JS
        function() {
          if (this.tagName === 'SELECT' && this.multiple) {
            return Array.from(this.selectedOptions).map(function(o) { return o.value });
          }
          return this.value;
        }
      JS

      # The typed key supplies the final character and marks the field as user
      # edited. Sanitize on a detached copy first: e.g. single-line inputs strip
      # line breaks, and the keyboard would interpret one as Enter.
      SET_PREFIX_JS = <<~JS
        function(value) {
          if (this.readOnly || this.hasAttribute('readonly')) return false;
          if (this.tagName !== 'TEXTAREA' && !/^(text|search|url|tel|email|password)$/.test(this.type)) return null;
          if (!this.hasAttribute('minlength') && !this.hasAttribute('maxlength')) return null;

          var copy = this.cloneNode(false);
          copy.value = value;
          var chars = Array.from(copy.value);
          var last = chars.pop();
          var prefix = chars.join('');
          copy.value = prefix;
          // Prefix assignment can itself sanitize (e.g. trim an email).
          if (!last || copy.value !== prefix) return null;

          this.value = prefix;
          return last;
        }
      JS

      COMMIT_EDIT_JS = <<~JS
        function() {
          var doc = this.ownerDocument;
          if (doc.activeElement !== this) return;
          this.blur();
          if (this.isConnected && (!doc.activeElement || doc.activeElement === doc.body)) this.focus();
        }
      JS

      # The value is written in one step, not typed, but the field still
      # reports a key press around it: Selenium and Cuprite type `fill_in`, so
      # suites rely on a `keyup` (or `keydown`) listener running: a table
      # filter, an autocomplete, a character counter. One keydown/keyup pair
      # naming the last character stands in for the keystrokes; a listener that
      # needs one event per character wants `send_keys`.
      SET_VALUE_JS = <<~JS
        function(value) {
          if (this.readOnly || this.hasAttribute('readonly')) return;
          var chars = Array.from(String(value));
          var key = chars.length ? chars[chars.length - 1] : 'Backspace';
          var el = this;
          var press = function(type) {
            el.dispatchEvent(new KeyboardEvent(type, {key: key, bubbles: true, cancelable: true}));
          };
          this.focus();
          press('keydown');
          this.value = value;
          this.dispatchEvent(new Event('input', {bubbles: true}));
          press('keyup');
          this.dispatchEvent(new Event('change', {bubbles: true}));
        }
      JS

      # HTML implicit-submission: a trailing \n in a text-like input acts like
      # pressing Enter — submits the form if it has a default submit button OR
      # exactly one submittable text control. Click the default button (so
      # click handlers fire) or fall back to `form.requestSubmit()` so the
      # `submit` event still dispatches.
      IMPLICIT_SUBMIT_JS = <<~JS
        function() {
          var form = this.form;
          if (!form) return;
          var btn = form.querySelector(
            'button[type=submit], button:not([type]), input[type=submit], input[type=image]'
          );
          if (btn) { btn.click(); return; }
          var textInputs = form.querySelectorAll(
            'input[type=text], input[type=email], input[type=password], ' +
            'input[type=url], input[type=tel], input[type=search], ' +
            'input[type=number], input:not([type])'
          );
          if (textInputs.length === 1) form.requestSubmit();
        }
      JS

      # Focuses the element keys are about to be typed into, WebDriver's
      # "Element Send Keys" way (what chromedriver's focus script does): an
      # element that did NOT already have focus gets its caret after its
      # content. Since upstream #3424 (build 9234) `Input.insertText` inserts
      # at the caret, and a value seeded by the `value=` attribute leaves the
      # caret at 0 — without this, `send_keys("x")` on a pre-filled field
      # typed "xfoo" where Chrome types "foox". An element that already has
      # focus keeps its caret, so `page.send_keys` mid-edit continues in place.
      # A non-focusable target (focus() is a no-op on those since upstream
      # #3592, build 9646) must not leave the previous field focused, or its
      # keys land there: blur it so they go to the body, as in Chrome.
      #
      # An editing host gets the same treatment: Lightpanda's focus() collapses
      # the caret at the host's first position (upstream #4538), so a draft
      # already in the editor took the keys in front of it. The caret goes
      # after the last non-blank text, inside its <p>, the position Chrome
      # normalizes WebDriver's collapsed end-of-contents range to; a host with
      # no text gets the end of its children.
      #
      # Inside an iframe, Lightpanda sends keys down the chain of focused
      # <iframe> elements (upstream `focusedFrame`), so every owning <iframe>
      # must be its document's active element. `focus()` on a field does that;
      # on a <body> that is the editing host (TinyMCE, CKEditor 4) it does not,
      # and the keys went to whatever the top page had focused. A <body> is
      # also `activeElement` whenever nothing is focused, so it never proves
      # it has focus: it keeps its caret only when the selection is already in
      # it. A node inside an editing host that can't take focus itself (the
      # <p> of a rich-text editor) focuses its host, as in Chrome.
      #
      # While Turbo is about to give focus back in this document or one that
      # holds it, does nothing unless `force`: see Node#focus_for_typing.
      SEND_KEYS_FOCUS_JS = <<~JS
        function(moveCaretToEnd, keepCaret, force) {
          var doc = this.ownerDocument;
          var restoring = false;
          // A cross-origin frame's frameElement is null in Chrome; Lightpanda
          // throws ("no access"). Its <iframe> is focused from the page side
          // instead (Browser#focus_unreachable_frames).
          var frameOf = function(w) { try { return w.frameElement; } catch (e) { return null; } };
          var unfocusedFrames = [];
          for (var w = doc.defaultView, frame; w; w = frame && frame.ownerDocument.defaultView) {
            if (w._lightpanda && w._lightpanda.turbo.restoringFocus()) restoring = true;
            frame = frameOf(w);
            if (frame && frame.ownerDocument.activeElement !== frame) unfocusedFrames.push(frame);
          }
          var frameFocused = !unfocusedFrames.length;
          var selection = doc.defaultView && doc.defaultView.getSelection();
          var caretInside = this !== doc.body ||
            !!(selection && selection.rangeCount && this.contains(selection.anchorNode));
          var hasFocus = doc.activeElement === this && frameFocused && caretInside;
          if (restoring && !force) return hasFocus;
          unfocusedFrames.forEach(function(frame) { frame.focus(); });
          if (!moveCaretToEnd && hasFocus) return;
          this.focus();
          if (doc.activeElement !== this) {
            var host = this.isContentEditable ? this.parentElement : null;
            while (host && host.parentElement && host.parentElement.isContentEditable) host = host.parentElement;
            if (host && host.isContentEditable) host.focus();
            if (!host || doc.activeElement !== host) {
              if (doc.activeElement && doc.activeElement !== doc.body && doc.activeElement.blur) doc.activeElement.blur();
              return;
            }
          }
          if (keepCaret && !moveCaretToEnd) return;
          if (typeof this.setSelectionRange === 'function') {
            // Throws on types without a selection (email, number, …) — those
            // have no caret to place.
            try {
              var end = String(this.value || '').length;
              this.setSelectionRange(end, end);
            } catch (e) {}
          } else if (this.isContentEditable) {
            var sel = doc.defaultView && doc.defaultView.getSelection();
            if (!sel) return;
            var last = null;
            var walker = doc.createTreeWalker(this, 4 /* NodeFilter.SHOW_TEXT */);
            while (walker.nextNode()) {
              if (/\\S/.test(walker.currentNode.data)) last = walker.currentNode;
            }
            if (last) sel.collapse(last, last.data.length);
            else sel.collapse(this, this.childNodes.length);
          }
        }
      JS

      # A disabled option (or one in a disabled <optgroup>/<select>) is not
      # selectable by a user, and Capybara's shared spec expects selecting one
      # to be a no-op (rack_test: `return if disabled?`). Both IDL routes —
      # `sel.value =` and `option.selected = true` — select it per spec;
      # Lightpanda's `value` getter used to skip disabled options and hide that,
      # until upstream #3502 (build 9424).
      SELECT_OPTION_JS = <<~JS
        function() {
          if (this.selected || _lightpanda.isDisabled(this)) return;
          var sel = this.parentElement;
          while (sel && (sel.tagName || '').toUpperCase() !== 'SELECT') sel = sel.parentElement;
          if (!sel) {
            // Datalist options don't live inside a <select>; toggling
            // `selected` is meaningless. The matching <input list=...>
            // is what should receive the value, but Capybara handles
            // that path itself; just no-op here.
            return;
          }
          // Selects exactly this option — not the first one sharing its
          // value — and, in a single <select>, deselects the rest (upstream
          // #3375, guaranteed by the floor).
          sel.focus();
          this.selected = true;
          sel.dispatchEvent(new Event('input', {bubbles: true}));
          sel.dispatchEvent(new Event('change', {bubbles: true}));
        }
      JS

      # Returns 'not_multiple' (without mutating) when the owning <select>
      # isn't multiple — Ruby raises Capybara::UnselectNotAllowed. One CDP
      # round-trip instead of a separate ancestor-walk precheck.
      UNSELECT_OPTION_JS = <<~JS
        function() {
          var sel = this.parentElement;
          while (sel && (sel.tagName || '').toUpperCase() !== 'SELECT') sel = sel.parentElement;
          if (!sel || !sel.multiple) return 'not_multiple';
          if (!this.selected) return;
          sel.focus();
          this.selected = false;
          sel.dispatchEvent(new Event('input', {bubbles: true}));
          sel.dispatchEvent(new Event('change', {bubbles: true}));
        }
      JS

      SET_CHECKBOX_JS = <<~JS
        function(value) {
          if (this.checked !== value) this.click();
        }
      JS

      SHADOW_ROOT_JS = "function() { return this.shadowRoot }"

      EDITABLE_HOST_JS = "function() { return _lightpanda.isContentEditable(this); }"

      DISABLED_JS = "function() { return _lightpanda.isDisabled(this); }"

      GET_STYLE_JS = <<~JS
        function(prop) {
          var win = this.ownerDocument.defaultView || window;
          return win.getComputedStyle(this)[prop];
        }
      JS

      GET_RECT_JS = <<~JS
        function() {
          var r = this.getBoundingClientRect();
          return {
            x: r.x, y: r.y,
            top: r.top, bottom: r.bottom, left: r.left, right: r.right,
            width: r.width, height: r.height
          };
        }
      JS

      OBSCURED_JS = "function() { return _lightpanda.isObscured(this); }"

      # Capybara's contract for Element#path is an XPath that re-finds the very
      # same node (`node #path returns xpath which points to itself`), so this
      # emits `/HTML/BODY/DIV[2]/P[1]` rather than the CSS-ish
      # `html > body > div:nth-of-type(2) > p` it used to. Chrome exposes no
      # native equivalent either.
      #
      # Every step is indexed, including single children: `P[1]` and `P` select
      # the same node, but the explicit index keeps the output stable if a
      # sibling appears later, and it is what Chrome DevTools' "Copy XPath"
      # produces. Positions count same-tag preceding siblings, which is exactly
      # XPath's own positional semantics.
      #
      # No `id`-based shortcut: an `//*[@id="x"]` prefix is shorter but stops
      # pointing at *this* node the moment the document has a duplicate id,
      # which malformed real-world pages routinely do.
      #
      # An element inside a shadow root has no document-level XPath at all
      # (XPath doesn't cross shadow boundaries, and a `/SPAN[1]` computed from
      # the shadow tree would re-find some unrelated light-DOM node). Selenium's
      # driver returns the sentinel string below in that case and Capybara's
      # shared `node #path` spec pins it, so mirror it rather than emit a path
      # that lies.
      GET_PATH_JS = <<~JS
        function() {
          var el = this;
          if (el.getRootNode && typeof ShadowRoot !== 'undefined' && el.getRootNode() instanceof ShadowRoot) {
            return '(: Shadow DOM element - no XPath :)';
          }
          var steps = [];
          while (el && el.nodeType === Node.ELEMENT_NODE) {
            var name = el.nodeName.toUpperCase();
            var index = 1;
            var sibling = el;
            while (sibling = sibling.previousElementSibling) {
              if (sibling.nodeName.toUpperCase() === name) index++;
            }
            steps.unshift(name + '[' + index + ']');
            el = el.parentElement;
          }
          return '/' + steps.join('/');
        }
      JS

      # Internal wire format, not API — aligned with browser.rb's convention
      # of private_constant for its JS snippets.
      private_constant :CLICK_JS, :TRIGGER_JS, :DROP_JS, :CREATE_DROP_INPUT_JS, :SHADOW_ROOT_JS, :VISIBLE_JS,
                       :VISIBLE_TEXT_JS, :WEBDRIVER_TEXT_JS,
                       :WEBDRIVER_ATTRIBUTE_JS, :PROPERTY_OR_ATTRIBUTE_JS, :GET_VALUE_JS, :SET_VALUE_JS,
                       :IMPLICIT_SUBMIT_JS, :SELECT_OPTION_JS, :UNSELECT_OPTION_JS,
                       :SET_CHECKBOX_JS, :EDITABLE_HOST_JS, :DISABLED_JS, :GET_STYLE_JS,
                       :GET_RECT_JS, :OBSCURED_JS, :GET_PATH_JS
    end
  end
end
