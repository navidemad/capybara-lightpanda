# frozen_string_literal: true

require_relative "logger"

module Capybara
  module Lightpanda
    class Options
      DEFAULT_TIMEOUT = ENV.fetch("LIGHTPANDA_DEFAULT_TIMEOUT", 15).to_i
      DEFAULT_PROCESS_TIMEOUT = ENV.fetch("LIGHTPANDA_PROCESS_TIMEOUT", 10).to_i
      # Bounded budget for the WebSocket TCP+Upgrade handshake. Distinct from
      # `timeout` (per-CDP-command budget) because a handshake either succeeds
      # in a few hundred ms or won't — bleeding the full command budget into
      # it just delays the eventual failure.
      DEFAULT_HANDSHAKE_TIMEOUT = ENV.fetch("LIGHTPANDA_HANDSHAKE_TIMEOUT", 5).to_i
      DEFAULT_HOST = "127.0.0.1"
      # 0 = OS-assigned ephemeral port. Lightpanda logs the address it
      # actually bound and Process#wait_for_ready parses it back, so every
      # driver instance — including each parallel test worker — gets its own
      # free port with zero configuration. Pin a fixed port via
      # `Capybara::Lightpanda.configure { |c| c.port = 9222 }` when external
      # tooling needs a known address.
      DEFAULT_PORT = 0
      # Mirrors Lightpanda's own `Viewport.default` (1920x1080), not the
      # 1024x768 some drivers default to. window_size is applied for real now
      # (see below), so a 1024x768 default would silently shrink the viewport
      # of every existing suite and flip `@media` branches under them.
      # Matching the browser's
      # native default keeps `window_size` truthful AND leaves default
      # behavior byte-identical to before it was wired up.
      DEFAULT_WINDOW_SIZE = [1920, 1080].freeze

      # window_size drives Emulation.setDeviceMetricsOverride via
      # Browser#set_viewport on every create_page. This is a JS-visible
      # viewport only — it sets window.innerWidth/innerHeight and the viewport
      # that `matchMedia` / `@media` evaluate against, so responsive branches
      # resolve at the size you ask for. It is NOT real layout: Lightpanda has
      # no rendering engine, so getBoundingClientRect stays synthetic and
      # nothing reflows. Sizing down will not make an off-viewport element
      # report as obscured.
      # headless is accepted so suites migrating from other drivers keep
      # working, but is inert —
      # headless is the only mode Lightpanda runs in.
      # save_path: directory for downloaded files. nil falls
      # back to Capybara.save_path at create_page time; downloads stay off when
      # both are nil (Browser#create_page only opts in when a path exists).
      # raise_on_unhandled_modal: a JS dialog that opens with no
      # accept_modal/dismiss_modal pre-arm in flight is resolved by Lightpanda's
      # silent default (confirm → cancel, prompt → null, alert → dismissed), so
      # a runaway confirm cancels the action and the spec can still pass. false
      # (default) warns on stderr; true raises
      # UnhandledModalError from the action that opened it.
      # load_images: adds `image` to the `--load-resources` value so `<img>`
      # elements are fetched over the network (upstream #3230, build >= 8834,
      # in the floor). Off by default, matching Lightpanda's default of
      # skipping image fetches entirely. When on, image requests ride the
      # Network domain like any other — they show in `network.traffic` and
      # count toward `wait_for_network_idle`.
      # timezone: IANA zone ("America/New_York") the browser reports through
      # Date and Intl. Releases accept Emulation.setTimezoneOverride but ignore
      # it (runtime zones need build 12374, see Process#build_args), so the
      # zone is set through the TZ variable of the browser process alone: the
      # test process and the app it boots keep their own. It is per process,
      # not per test, and has no effect with ws_url (the gem spawns nothing).
      # init_scripts: JavaScript run in every document, iframes included,
      # before the page's own scripts (Ferrum/Cuprite 0.22's option, the
      # former `extensions:`, still accepted and run first). Each entry is a
      # file path or `{ source: "..." }`. Files are read here, before a
      # process is spawned, so a wrong path fails fast.
      attr_accessor :host, :port, :timeout, :handshake_timeout, :process_timeout,
                    :window_size, :browser_path, :headless, :logger, :save_path,
                    :raise_on_unhandled_modal, :load_images, :timezone
      attr_reader :init_scripts, :init_script_sources
      attr_writer :ws_url

      def initialize(options = {})
        @host = options.fetch(:host, DEFAULT_HOST)
        @port = options.fetch(:port, DEFAULT_PORT)
        @timeout = options.fetch(:timeout, DEFAULT_TIMEOUT)
        @handshake_timeout = options.fetch(:handshake_timeout, DEFAULT_HANDSHAKE_TIMEOUT)
        @process_timeout = options.fetch(:process_timeout, DEFAULT_PROCESS_TIMEOUT)
        @window_size = validate_window_size(options.fetch(:window_size, DEFAULT_WINDOW_SIZE))
        @browser_path = options[:browser_path]
        @headless = options.fetch(:headless, true)
        @save_path = options[:save_path]
        @raise_on_unhandled_modal = options.fetch(:raise_on_unhandled_modal, false)
        @load_images = options.fetch(:load_images, false)
        @timezone = validate_timezone(options[:timezone])
        self.init_scripts = options.values_at(:extensions, :init_scripts)
        @ws_url = options[:ws_url]
        @logger = parse_logger(options[:logger])
      end

      def ws_url
        @ws_url || "ws://#{host}:#{port}/"
      end

      def ws_url?
        !@ws_url.nil?
      end

      def init_scripts=(scripts)
        scripts = [scripts].flatten.compact
        @init_script_sources = scripts.map { |script| read_init_script(script) }.freeze
        @init_scripts = scripts.freeze
      end

      # Returns the script's source, for the caller to register on a page
      # that already exists.
      def add_init_script(script)
        source = read_init_script(script)
        @init_scripts = [*@init_scripts, script].freeze
        @init_script_sources = [*@init_script_sources, source].freeze
        source
      end

      def to_h
        h = {
          host: host,
          port: port,
          timeout: timeout,
          handshake_timeout: handshake_timeout,
          process_timeout: process_timeout,
          window_size: window_size,
          browser_path: browser_path,
          headless: headless,
          logger: logger,
          save_path: save_path,
          raise_on_unhandled_modal: raise_on_unhandled_modal,
          load_images: load_images,
          timezone: timezone,
          init_scripts: init_scripts,
        }
        h[:ws_url] = @ws_url if @ws_url
        h
      end

      private

      # Validated here rather than at apply time so a bad value fails before
      # Browser#initialize spawns a Lightpanda process — raising later would
      # orphan it. Upstream reads a 0 dimension as "keep the current one", so
      # forwarding junk would half-apply a viewport instead of failing.
      def validate_window_size(size)
        width, height = size
        return size if width.is_a?(Integer) && height.is_a?(Integer) && width.positive? && height.positive?

        raise ArgumentError, "window_size must be [width, height] of positive Integers, got #{size.inspect}"
      end

      # Same reason as window_size: fail before a process is spawned.
      def validate_timezone(zone)
        return zone if zone.nil? || (zone.is_a?(String) && !zone.empty?)

        raise ArgumentError, "timezone must be an IANA zone name such as \"America/New_York\", got #{zone.inspect}"
      end

      def read_init_script(script)
        case script
        when String then File.read(script)
        when Hash
          source = script[:source]
          return source if source.is_a?(String)

          raise ArgumentError, "init script needs a String :source, got #{script.inspect}"
        else
          raise ArgumentError, "init script must be a file path or { source: \"...\" }, got #{script.inspect}"
        end
      end

      def parse_logger(logger)
        return logger if logger.is_a?(Capybara::Lightpanda::Logger)
        return Capybara::Lightpanda::Logger.new(logger) if logger
        return Capybara::Lightpanda::Logger.new($stdout.tap { |s| s.sync = true }) if ENV["LIGHTPANDA_DEBUG"]

        Capybara::Lightpanda::Logger.new
      end
    end
  end
end
