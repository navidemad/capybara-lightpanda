# frozen_string_literal: true

require_relative "../test_helper"
require "capybara/lightpanda/network"

# Minimal stand-in for Capybara::Lightpanda::Browser. We only need command
# logging and the on/off pubsub used by Network#subscribe/#unsubscribe.
class FakeBrowser
  attr_reader :commands, :ops

  # The main frame shares the target's id; Network keys navigations on it.
  MAIN_FRAME = "MAIN-FRAME"

  def target_id = MAIN_FRAME

  def initialize
    @commands = []
    @subscriptions = Hash.new { |h, k| h[k] = [] }
    # Records the order of CDP commands and on/off calls so tests can
    # assert that, e.g., Network.disable is sent BEFORE the local
    # unsubscribe.
    @ops = []
  end

  def command(method, **params)
    @commands << [method, params]
    @ops << [:command, method]
    {}
  end

  def page_command(method, **params)
    @commands << [method, params]
    @ops << [:page_command, method]
    {}
  end

  def on(event, &block)
    @subscriptions[event] << block
    @ops << [:on, event]
    block
  end

  def off(event, block)
    @subscriptions[event].delete(block)
    @ops << [:off, event]
  end

  def fire(event, params)
    @subscriptions[event].each { |cb| cb.call(params) }
  end

  def subscriber_count(event)
    @subscriptions[event].size
  end
end

describe Capybara::Lightpanda::Network do
  let(:browser) { FakeBrowser.new }
  let(:network) { Capybara::Lightpanda::Network.new(browser) }

  # Lightpanda answers {} to a "Mozilla" user agent and keeps its own: without
  # a signal the spec runs on the default user agent and fails far from here.
  describe "user agent the browser refuses" do
    it "warns when headers= carries a Mozilla User-Agent, and still sends the headers" do
      headers = { "user-agent" => "Mozilla/5.0 (Macintosh)", "X-A" => "1" }
      _out, err = capture_io { network.headers = headers }

      assert_includes err, "Lightpanda ignores a User-Agent containing \"Mozilla\""
      assert_includes browser.commands, ["Network.setExtraHTTPHeaders", { headers: headers }]
    end

    it "warns on add_headers too" do
      _out, err = capture_io { network.add_headers("User-Agent" => "mozilla/5.0") }

      assert_includes err, "Lightpanda ignores a User-Agent"
    end

    it "stays quiet for a user agent the browser accepts" do
      _out, err = capture_io { network.headers = { "User-Agent" => "Lightpanda/1.0 (iPhone) Mobile" } }

      assert_empty err
    end
  end

  it "keeps the last accepted header set when the browser rejects a replacement" do
    network.headers = { "X-First" => "original" }
    browser.expects(:page_command).with("Network.setExtraHTTPHeaders", headers: { "X-Next" => "bad" })
           .raises(Capybara::Lightpanda::BrowserError)
    assert_raises(Capybara::Lightpanda::BrowserError) { network.headers = { "X-Next" => "bad" } }
    assert_equal({ "X-First" => "original" }, network.extra_headers)
  end

  describe "#user_agent=" do
    it "overrides through Emulation, which also moves navigator.userAgent" do
      network.user_agent = "Lightpanda/1.0 (iPhone) Mobile"

      assert_includes browser.commands,
                      ["Emulation.setUserAgentOverride", { userAgent: "Lightpanda/1.0 (iPhone) Mobile" }]
    end

    # A new API can refuse outright: sending the command would be a silent no-op.
    it "raises on a Mozilla value instead of sending a command the browser drops" do
      error = assert_raises(ArgumentError) { network.user_agent = "Mozilla/5.0 (iPhone)" }

      assert_includes error.message, "drop the prefix"
      refute(browser.commands.any? { |method, _| method == "Emulation.setUserAgentOverride" })
    end
  end

  describe "#enable / #disable" do
    it "is idempotent" do
      network.enable
      network.enable
      enable_calls = browser.commands.count { |m, _| m == "Network.enable" }
      assert_equal 1, enable_calls
    end

    it "removes its event subscriptions on disable" do
      network.enable
      assert_equal 1, browser.subscriber_count("Network.requestWillBeSent")
      assert_equal 1, browser.subscriber_count("Network.responseReceived")

      network.disable
      assert_equal 0, browser.subscriber_count("Network.requestWillBeSent")
      assert_equal 0, browser.subscriber_count("Network.responseReceived")
    end

    it "sends Network.disable to the browser BEFORE unsubscribing locally" do
      network.enable
      browser.ops.clear
      network.disable

      disable_idx = browser.ops.index { |kind, m| kind == :command && m == "Network.disable" }
      first_off_idx = browser.ops.index { |kind, _| kind == :off }

      refute_nil disable_idx
      refute_nil first_off_idx
      # Browser stops emitting first; in-flight responseReceived events still
      # have a chance to land on the live handlers.
      assert_operator disable_idx, :<, first_off_idx
    end

    it "does not duplicate handlers across enable→disable→enable cycles" do
      network.enable
      network.disable
      network.enable

      assert_equal 1, browser.subscriber_count("Network.requestWillBeSent")
      assert_equal 1, browser.subscriber_count("Network.responseReceived")
    end

    it "records each request exactly once after enable→disable→enable" do
      network.enable
      network.disable
      network.enable

      browser.fire("Network.requestWillBeSent", {
                     "requestId" => "r1",
                     "request" => { "url" => "https://example.test/x", "method" => "GET" },
                     "timestamp" => 1.0,
                   })
      assert_equal 1, network.traffic.size
    end
  end

  describe "#pending_connections / #idle?" do
    it "counts requests as pending until their response body finishes" do
      network.enable
      browser.fire("Network.requestWillBeSent", {
                     "requestId" => "r1",
                     "request" => { "url" => "https://example.test/a", "method" => "GET" },
                     "timestamp" => 1.0,
                   })
      assert_equal 1, network.pending_connections
      refute_predicate network, :idle?

      browser.fire("Network.responseReceived", {
                     "requestId" => "r1",
                     "response" => { "status" => 200, "headers" => {}, "mimeType" => "text/html" },
                   })
      assert_equal 1, network.pending_connections, "receiving headers does not finish the body"
      browser.fire("Network.loadingFinished", { "requestId" => "r1" })
      assert_equal 0, network.pending_connections
      assert_predicate network, :idle?
    end

    it "clears recorded traffic without declaring an unfinished response idle" do
      network.enable
      browser.fire("Network.requestWillBeSent", { "requestId" => "stream" })
      exchange = network.traffic.fetch(0)
      network.clear(:traffic)
      assert_empty network.traffic
      refute_predicate network, :idle?
      browser.fire("Network.loadingFinished", { "requestId" => "stream" })
      assert_predicate exchange, :finished?
      assert_predicate network, :idle?
    end

    it "treats up to `connections` pending requests as idle" do
      network.enable
      2.times do |i|
        browser.fire("Network.requestWillBeSent", {
                       "requestId" => "r#{i}",
                       "request" => { "url" => "https://example.test/#{i}", "method" => "GET" },
                       "timestamp" => 1.0,
                     })
      end
      # The whole point of the predicate: callers polling a long-poll
      # connection can mark "≤1 pending" as effectively idle.
      assert network.idle?(2), "two pending with allowance of 2 should be idle"
      refute network.idle?(1), "two pending with allowance of 1 should not be idle"
    end
  end

  # Lightpanda enforces CORS by default since upstream #3654 (build 9883); a
  # blocked request never gets a response, only Network.loadingFailed. If
  # that event isn't consumed the entry stays open and every wait_for_idle
  # after it burns its full timeout — which is what users hit on 1.0.0.
  describe "failed requests (Network.loadingFailed)" do
    def request(id, url = "http://127.0.0.1:9/#{id}")
      browser.fire("Network.requestWillBeSent", {
                     "requestId" => id,
                     "request" => { "url" => url, "method" => "GET" },
                     "timestamp" => 1.0,
                   })
    end

    it "stops counting a failed request as pending" do
      network.enable
      request("r1")
      assert_equal 1, network.pending_connections

      browser.fire("Network.loadingFailed", { "requestId" => "r1", "errorText" => "CorsBlocked" })

      assert_equal 0, network.pending_connections
      assert network.wait_for_idle(timeout: 0.2), "a CORS-blocked request must not hold idle hostage"
    end

    it "records why the request failed and leaves response nil" do
      network.enable
      request("r1")
      browser.fire("Network.loadingFailed", { "requestId" => "r1", "errorText" => "CorsBlocked" })

      entry = network.traffic.first
      assert_equal "CorsBlocked", entry[:error]
      assert_nil entry[:response]
    end

    it "closes only the newest open entry of a reused requestId" do
      network.enable
      request("r1")
      browser.fire("Network.responseReceived", { "requestId" => "r1", "response" => { "status" => 200 } })
      request("r1")
      browser.fire("Network.loadingFailed", { "requestId" => "r1", "errorText" => "net::ERR_FAILED" })

      first, second = network.traffic
      assert_nil first[:error]
      assert_equal 200, first[:response][:status]
      assert_equal "net::ERR_FAILED", second[:error]
    end

    it "unsubscribes the failure handler on disable" do
      network.enable
      assert_equal 1, browser.subscriber_count("Network.loadingFailed")

      network.disable
      assert_equal 0, browser.subscriber_count("Network.loadingFailed")
    end
  end

  describe "#wait_for_idle!" do
    it "raises TimeoutError when traffic never settles" do
      network.enable
      browser.fire("Network.requestWillBeSent", {
                     "requestId" => "stuck",
                     "request" => { "url" => "https://example.test/stuck", "method" => "GET" },
                     "timestamp" => 1.0,
                   })
      # `wait_for_idle` returns false silently — the raising variant gives
      # callers a precondition they can rely on without a manual `or raise`.
      assert_raises(Capybara::Lightpanda::TimeoutError) do
        network.wait_for_idle!(timeout: 0.05)
      end
    end

    it "returns true when traffic is already idle" do
      network.enable
      assert_equal true, network.wait_for_idle!(timeout: 0.05)
    end
  end

  describe "header setters" do
    # Callers expect `network.headers = {…}` to "just
    # work" without remembering to flip `enable` on first. Previously the
    # CDP setExtraHTTPHeaders call landed before Network.enable and could be
    # silently dropped depending on browser state.
    it "auto-enables the Network domain on assignment" do
      network.headers = { "X-Test" => "1" }
      assert_includes browser.commands, ["Network.enable", {}]
    end

    it "auto-enables the Network domain on add_headers" do
      network.add_headers("X-Add" => "1")
      assert_includes browser.commands, ["Network.enable", {}]
    end

    it "auto-enables the Network domain on clear_headers" do
      network.clear_headers
      assert_includes browser.commands, ["Network.enable", {}]
    end
  end

  describe "thread safety" do
    # CDP events arrive on the message thread; main-thread callers read the
    # same @traffic array. A plain Array under concurrent push/find can yield
    # inconsistent counts on MRI and raise ConcurrentModificationError on
    # JRuby/TruffleRuby. The mutex around mutations and reads keeps the
    # collection consistent for callers like wait_for_idle.
    it "survives concurrent pushes and reads without losing entries" do
      network.enable

      writer = Thread.new do
        500.times do |i|
          browser.fire("Network.requestWillBeSent", {
                         "requestId" => "r#{i}",
                         "request" => { "url" => "https://example.test/#{i}", "method" => "GET" },
                         "timestamp" => i.to_f,
                       })
        end
      end

      reader_samples = []
      reader = Thread.new do
        100.times do
          reader_samples << network.pending_connections
        end
      end

      [writer, reader].each(&:join)

      assert_equal 500, network.traffic.size
      assert reader_samples.all? { |n| n.between?(0, 500) },
             "pending_connections returned out-of-range value: #{reader_samples.inspect}"
    end
  end

  describe "#reset" do
    it "wipes traffic, drops handlers, and clears @enabled so the next enable re-arms" do
      network.enable
      browser.fire("Network.requestWillBeSent", {
                     "requestId" => "r1",
                     "request" => { "url" => "https://example.test/x", "method" => "GET" },
                     "timestamp" => 1.0,
                   })
      refute_empty network.traffic

      # Browser#reset disposes the BrowserContext, which destroys the
      # subscriptions and the Network domain. Network#reset mirrors that
      # by dropping local state without sending Network.disable.
      network.reset
      assert_empty network.traffic
      assert_predicate network, :idle?

      # After reset, a fresh enable must re-issue Network.enable AND
      # re-install handlers, otherwise traffic tracking is silently dead.
      browser.commands.clear
      network.enable
      assert_includes browser.commands, ["Network.enable", {}]
      assert_equal 1, browser.subscriber_count("Network.requestWillBeSent")
    end

    it "clears extra_headers — the fresh BrowserContext never received them" do
      network.headers = { "X-Stale" => "1" }

      network.reset

      # Keeping the cache would make Driver#headers report values the browser
      # stopped sending the moment the context was disposed.
      assert_empty network.extra_headers
    end
  end

  # Network owns the navigation-response capture behind Browser#status_code /
  # #response_headers. Lightpanda omits `type` on responseReceived, so the
  # match runs through the remembered document requestId.
  describe "navigation response capture" do
    def fire_request(id, type: nil, frame_id: FakeBrowser::MAIN_FRAME)
      params = {
        "requestId" => id,
        "frameId" => frame_id,
        "request" => { "url" => "https://example.test/", "method" => "GET" },
        "timestamp" => 1.0,
      }
      params["type"] = type if type
      browser.fire("Network.requestWillBeSent", params)
    end

    def fire_response(id, status: 200)
      browser.fire("Network.responseReceived", {
                     "requestId" => id,
                     "response" => { "status" => status, "headers" => { "content-type" => "text/html" } },
                   })
    end

    it "remembers the last document response" do
      network.enable
      fire_request("doc1", type: "Document")
      fire_response("doc1", status: 301)

      assert_equal 301, network.last_navigation_response[:status]
      assert_equal "text/html", network.last_navigation_response[:headers]["content-type"]
    end

    # Ferrum 0.22 replaced clear(:traffic)/clear(:cache) with these names
    # (rubycdp/ferrum#749/#759), and a suite written for it calls them. Its
    # clear_traffic forgets the main frame's response with the traffic, so
    # `status` reads nil until the next navigation: a suite asserting that
    # after clearing must see the same here. clear(:traffic) keeps the 0.21
    # behaviour, which older suites (and cuprite_contract.rb) rely on.
    it "clear_traffic forgets the traffic and the page's response, as Ferrum 0.22 does" do
      network.enable
      fire_request("doc1", type: "Document")
      fire_response("doc1", status: 200)

      assert_nil network.clear_traffic
      assert_empty network.traffic
      assert_nil network.status

      fire_request("doc2", type: "Document")
      fire_response("doc2", status: 404)
      assert_equal 404, network.status, "the next navigation is still recorded"
    end

    it "clear(:traffic) keeps the page's response, as Ferrum 0.21 did" do
      network.enable
      fire_request("doc1", type: "Document")
      fire_response("doc1", status: 200)

      network.clear(:traffic)
      assert_empty network.traffic
      assert_equal 200, network.status
    end

    it "clear_cache clears the browser cache and keeps the traffic" do
      network.enable
      fire_request("doc1", type: "Document")
      browser.commands.clear

      assert_nil network.clear_cache
      assert_equal [["Network.clearBrowserCache", {}]], browser.commands
      refute_empty network.traffic
    end

    it "ignores subresource responses — only the document request counts" do
      network.enable
      fire_request("doc1", type: "Document")
      fire_response("doc1", status: 200)
      fire_request("img1")
      fire_response("img1", status: 404)

      assert_equal 200, network.last_navigation_response[:status]
    end

    # Issue #221. Iframes load by default and their document requests are
    # typed "Document" too. The page's status must not become the iframe's.
    it "ignores an iframe's document request — only the main frame's counts" do
      network.enable
      fire_request("doc1", type: "Document")
      fire_response("doc1", status: 200)
      fire_request("frame1", type: "Document", frame_id: "CHILD-FRAME")
      fire_response("frame1", status: 404)

      assert_equal 200, network.last_navigation_response[:status]
    end

    it "clears on reset so the fresh context starts with no phantom status" do
      network.enable
      fire_request("doc1", type: "Document")
      fire_response("doc1")

      network.reset

      assert_nil network.last_navigation_response
    end
  end

  describe "redirect chains" do
    # Chrome — and Lightpanda since #3175 (build ≥8602, in 0.3.7) — announces
    # every followed hop with a SECOND requestWillBeSent carrying the same
    # requestId plus the 3xx as `redirectResponse`, and never sends a
    # responseReceived for the 3xx itself. If the hop's event doesn't close the
    # previous entry, that entry stays pending forever: one redirect wedges
    # pending_connections at 1 and every wait_for_network_idle burns its full
    # timeout for the rest of the session. This is the Rails post-create /
    # post-login flow, so it must stay cheap.
    def fire_document_request(id, url, redirect_status: nil)
      params = {
        "requestId" => id,
        "type" => "Document",
        "frameId" => FakeBrowser::MAIN_FRAME,
        "request" => { "url" => url, "method" => "GET" },
        "timestamp" => 1.0,
      }
      if redirect_status
        params["redirectResponse"] = { "status" => redirect_status, "headers" => { "location" => url } }
      end
      browser.fire("Network.requestWillBeSent", params)
    end

    def fire_final_response(id, status: 200)
      browser.fire("Network.responseReceived", {
                     "requestId" => id,
                     "response" => { "status" => status, "headers" => {}, "mimeType" => "text/html" },
                   })
      browser.fire("Network.loadingFinished", { "requestId" => id })
    end

    it "closes the previous hop from redirectResponse so a redirect leaves nothing pending" do
      network.enable
      fire_document_request("nav", "https://example.test/things")
      fire_document_request("nav", "https://example.test/things/1", redirect_status: 302)
      fire_final_response("nav")

      assert_equal 0, network.pending_connections
      assert network.idle?
      assert_equal([302, 200], network.traffic.map { |t| t.dig(:response, :status) })
    end

    it "keeps status_code on the final hop, not the 3xx" do
      network.enable
      fire_document_request("nav", "https://example.test/things")
      fire_document_request("nav", "https://example.test/things/1", redirect_status: 302)
      fire_final_response("nav", status: 200)

      assert_equal 200, network.last_navigation_response[:status]
    end

    it "resolves the response onto the newest open entry across a multi-hop chain" do
      network.enable
      fire_document_request("nav", "https://example.test/a")
      fire_document_request("nav", "https://example.test/b", redirect_status: 301)
      fire_document_request("nav", "https://example.test/c", redirect_status: 302)
      fire_final_response("nav", status: 404)

      assert_equal 0, network.pending_connections
      assert_equal(%w[a b c], network.traffic.map { |t| t[:url][-1] })
      assert_equal([301, 302, 404], network.traffic.map { |t| t.dig(:response, :status) })
    end

    it "still works below build 8602, where a chain is a single requestWillSent" do
      network.enable
      fire_document_request("nav", "https://example.test/things")
      fire_final_response("nav")

      assert_equal 0, network.pending_connections
      assert_equal([200], network.traffic.map { |t| t.dig(:response, :status) })
    end
  end

  describe "#enable failure rollback" do
    it "unsubscribes the just-installed handlers when Network.enable fails" do
      browser.expects(:command).with("Network.enable").raises(Capybara::Lightpanda::TimeoutError).once

      assert_raises(Capybara::Lightpanda::TimeoutError) { network.enable }
      # Orphaned handlers would double-count every request after the next
      # successful enable, wedging pending_connections above zero forever.
      assert_equal 0, browser.subscriber_count("Network.requestWillBeSent")

      browser.unstub(:command)
      network.enable
      browser.fire("Network.requestWillBeSent", {
                     "requestId" => "r1",
                     "request" => { "url" => "https://example.test/", "method" => "GET" },
                     "timestamp" => 1.0,
                   })
      assert_equal 1, network.traffic.size
    end
  end

  describe "traffic cap" do
    it "drops oldest entries past TRAFFIC_LIMIT — tracking is always on, the buffer must not grow unbounded" do
      network.enable
      (Capybara::Lightpanda::Network::TRAFFIC_LIMIT + 5).times do |i|
        browser.fire("Network.requestWillBeSent", {
                       "requestId" => "r#{i}",
                       "request" => { "url" => "https://example.test/#{i}", "method" => "GET" },
                       "timestamp" => i.to_f,
                     })
      end

      assert_equal Capybara::Lightpanda::Network::TRAFFIC_LIMIT, network.traffic.size
      assert_equal "r5", network.traffic.first[:request_id] # oldest five dropped
    end
  end
end
