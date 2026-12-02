# frozen_string_literal: true

require_relative "../test_helper"
require "capybara/lightpanda/options"

describe Capybara::Lightpanda::Options do
  describe "defaults" do
    let(:options) { Capybara::Lightpanda::Options.new }

    it "uses default host" do
      assert_equal "127.0.0.1", options.host
    end

    it "uses an OS-assigned ephemeral port by default" do
      assert_equal 0, options.port
    end

    it "uses default timeout" do
      assert_equal 15, options.timeout
    end

    it "uses default handshake_timeout" do
      assert_equal 5, options.handshake_timeout
    end

    it "uses default process_timeout" do
      assert_equal 10, options.process_timeout
    end

    # window_size is applied for real (Browser#set_viewport ->
    # Emulation.setDeviceMetricsOverride), so the default deliberately mirrors
    # Lightpanda's own Viewport.default, not the 1024x768 some drivers use —
    # otherwise wiring the option up would have silently shrunk the viewport of
    # every existing suite and flipped `@media` branches under it.
    it "defaults window_size to Lightpanda's native viewport" do
      assert_equal [1920, 1080], options.window_size
    end

    it "accepts an explicit window_size" do
      assert_equal [375, 667], Capybara::Lightpanda::Options.new(window_size: [375, 667]).window_size
    end

    # Validated at construction, not at apply time: Browser#initialize spawns
    # the process before create_page runs, so raising later would orphan a
    # Lightpanda. Upstream also reads a 0 dimension as "keep the current one",
    # so a silently-forwarded bad value would half-apply a viewport.
    [
      ["a zero dimension", [0, 768]],
      ["a negative dimension", [1024, -1]],
      ["non-integer dimensions", %w[1024 768]],
      ["a single dimension", [1024]],
      ["nil", nil],
    ].each do |label, value|
      it "rejects #{label} for window_size" do
        error = assert_raises(ArgumentError) { Capybara::Lightpanda::Options.new(window_size: value) }
        assert_match(/window_size/, error.message)
      end
    end

    it "accepts headless for drop-in compatibility" do
      assert_equal true, options.headless
    end

    it "defaults browser_path to nil" do
      assert_nil options.browser_path
    end
  end

  describe "overrides" do
    it "accepts options hash" do
      options = Capybara::Lightpanda::Options.new(host: "0.0.0.0", port: 9333, timeout: 30)
      assert_equal "0.0.0.0", options.host
      assert_equal 9333, options.port
      assert_equal 30, options.timeout
    end

    it "accepts browser_path" do
      options = Capybara::Lightpanda::Options.new(browser_path: "/usr/bin/lightpanda")
      assert_equal "/usr/bin/lightpanda", options.browser_path
    end
  end

  describe "#ws_url" do
    it "computes from host and port when not set" do
      options = Capybara::Lightpanda::Options.new(host: "localhost", port: 1234)
      assert_equal "ws://localhost:1234/", options.ws_url
    end

    it "returns explicit value when set" do
      options = Capybara::Lightpanda::Options.new(ws_url: "ws://custom:5555/")
      assert_equal "ws://custom:5555/", options.ws_url
    end
  end

  describe "#ws_url?" do
    it "returns false when ws_url not explicitly set" do
      options = Capybara::Lightpanda::Options.new
      assert_equal false, options.ws_url?
    end

    it "returns true when ws_url explicitly set" do
      options = Capybara::Lightpanda::Options.new(ws_url: "ws://custom:5555/")
      assert_equal true, options.ws_url?
    end
  end

  describe "#to_h" do
    it "includes all standard options" do
      options = Capybara::Lightpanda::Options.new
      hash = options.to_h
      %i[host port timeout handshake_timeout process_timeout window_size browser_path headless].each do |key|
        assert_includes hash.keys, key
      end
    end

    it "defaults raise_on_unhandled_modal to false (warn) and round-trips it" do
      assert_equal false, Capybara::Lightpanda::Options.new.raise_on_unhandled_modal
      strict = Capybara::Lightpanda::Options.new(raise_on_unhandled_modal: true)
      assert_equal true, Capybara::Lightpanda::Options.new(strict.to_h).raise_on_unhandled_modal
    end

    # Off by default so the browser spends no bandwidth on images nothing
    # asserts on; opting in must survive a to_h round-trip because Driver
    # rebuilds Options from the hash.
    it "defaults load_images to false and round-trips it" do
      assert_equal false, Capybara::Lightpanda::Options.new.load_images
      with_images = Capybara::Lightpanda::Options.new(load_images: true)
      assert_equal true, Capybara::Lightpanda::Options.new(with_images.to_h).load_images
    end

    # Driver rebuilds Options from the hash; a zone lost in the round-trip
    # would leave the browser on the host zone with no error.
    it "defaults timezone to nil and round-trips it" do
      assert_nil Capybara::Lightpanda::Options.new.timezone
      zoned = Capybara::Lightpanda::Options.new(timezone: "America/New_York")
      assert_equal "America/New_York", Capybara::Lightpanda::Options.new(zoned.to_h).timezone
    end

    # A Symbol or an empty String would reach the child's TZ as junk, which
    # libc reads as UTC without complaint: fail before anything is spawned.
    it "rejects a timezone that is not a zone name" do
      [:utc, "", 5].each do |bad|
        error = assert_raises(ArgumentError) { Capybara::Lightpanda::Options.new(timezone: bad) }
        assert_includes error.message, "timezone must be an IANA zone name"
      end
    end

    it "excludes ws_url when not explicitly set" do
      options = Capybara::Lightpanda::Options.new
      refute_includes options.to_h.keys, :ws_url
    end

    it "includes ws_url when explicitly set" do
      options = Capybara::Lightpanda::Options.new(ws_url: "ws://custom:5555/")
      assert_equal "ws://custom:5555/", options.to_h[:ws_url]
    end

    it "round-trips through Options.new" do
      original = Capybara::Lightpanda::Options.new(host: "0.0.0.0", port: 1234, timeout: 30)
      restored = Capybara::Lightpanda::Options.new(original.to_h)
      assert_equal "0.0.0.0", restored.host
      assert_equal 1234, restored.port
      assert_equal 30, restored.timeout
      assert_equal false, restored.ws_url?
    end
  end

  # Ferrum/Cuprite 0.22's init_scripts, and the 0.21 `extensions:` name.
  describe "init_scripts" do
    let(:dir) { Dir.mktmpdir }
    let(:path) { File.join(dir, "stub.js").tap { |p| File.write(p, "window.fromFile = 1;") } }

    after { FileUtils.rm_rf(dir) }

    it "defaults to none" do
      options = Capybara::Lightpanda::Options.new
      assert_empty options.init_scripts
      assert_empty options.init_script_sources
    end

    it "reads files and inline sources in order, extensions first" do
      options = Capybara::Lightpanda::Options.new(
        extensions: [{ source: "legacy();" }],
        init_scripts: [path, { source: "inline();" }]
      )
      assert_equal ["legacy();", "window.fromFile = 1;", "inline();"], options.init_script_sources
    end

    # Read in Options#initialize, which runs before Browser spawns Lightpanda:
    # a typo must not leave a browser process behind.
    it "fails on a missing file before anything starts" do
      assert_raises(Errno::ENOENT) do
        Capybara::Lightpanda::Options.new(init_scripts: [File.join(dir, "missing.js")])
      end
    end

    it "accepts a single script without an array" do
      options = Capybara::Lightpanda::Options.new(init_scripts: { source: "one();" })
      assert_equal ["one();"], options.init_script_sources
    end

    it "rejects an entry that is neither a path nor a source" do
      [{ src: "x" }, { source: 1 }, 42].each do |entry|
        error = assert_raises(ArgumentError) { Capybara::Lightpanda::Options.new(init_scripts: [entry]) }
        assert_includes error.message, entry.inspect
      end
    end

    # The :lightpanda registration builds each driver from
    # `Capybara::Lightpanda.options.to_h`, so a configured list must survive it.
    it "round-trips through to_h, and configure's writer reads the files" do
      global = Capybara::Lightpanda::Options.new
      global.init_scripts = [path]
      restored = Capybara::Lightpanda::Options.new(global.to_h)
      assert_equal ["window.fromFile = 1;"], restored.init_script_sources
    end

    it "appends an added script and returns its source" do
      options = Capybara::Lightpanda::Options.new(init_scripts: [path])
      assert_equal "added();", options.add_init_script(source: "added();")
      assert_equal ["window.fromFile = 1;", "added();"], options.init_script_sources
      assert_equal 2, options.init_scripts.size
    end
  end
end
