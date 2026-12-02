# frozen_string_literal: true

require_relative "../test_helper"
require "tmpdir"

describe Capybara::Lightpanda::Downloads do
  let(:transport) do
    Class.new(Capybara::Lightpanda::Client::Subscriber) do
      alias_method :on, :subscribe
      alias_method :off, :unsubscribe

      def client = self
    end.new
  end

  it "requires a successful retry before reporting paths after a timed-out destination change" do
    transport.define_singleton_method(:command) do |_, params, on_success:|
      raise Capybara::Lightpanda::TimeoutError if params.fetch(:downloadPath) == "/uncertain"

      on_success.call
      {}
    end
    downloads = Capybara::Lightpanda::Downloads.new(transport)
    downloads.download_path = "/first"
    assert_raises(Capybara::Lightpanda::TimeoutError) { downloads.download_path = "/uncertain" }
    error = assert_raises(Capybara::Lightpanda::Error) { downloads.files }
    assert_includes error.message, "Set the destination again"
    assert_raises(Capybara::Lightpanda::Error) { downloads.wait(0) }

    downloads.download_path = "/confirmed"
    transport.dispatch("Browser.downloadWillBegin", { "guid" => "retried", "suggestedFilename" => "export.csv" })
    transport.dispatch("Browser.downloadProgress", { "guid" => "retried", "state" => "completed" })
    assert_equal ["/confirmed/export.csv"], downloads.files
  end

  it "records a slow export in the directory where it began after a destination change" do
    transport.define_singleton_method(:command) do |_, params, on_success:|
      # A response to the preceding page action can begin an export while the
      # setter is still traveling to the browser. A second export starts after
      # its acknowledgement, before the Ruby caller resumes.
      changing = File.basename(params.fetch(:downloadPath)) == "second"
      event = "Browser.downloadWillBegin"
      dispatch(event, { "guid" => "old", "suggestedFilename" => "report.zip" }) if changing
      on_success.call
      dispatch(event, { "guid" => "new", "suggestedFilename" => "report.zip" }) if changing
      {}
    end
    downloads = Capybara::Lightpanda::Downloads.new(transport)
    Dir.mktmpdir do |root|
      first = File.join(root, "first")
      second = File.join(root, "second")
      downloads.set_behavior(save_path: first)
      downloads.set_behavior(save_path: second)
      %w[new old].each do |guid|
        transport.dispatch("Browser.downloadProgress", { "guid" => guid, "state" => "completed" })
      end
      assert_equal [File.join(second, "report.zip"), File.join(first, "report.zip")], downloads.files
    end
  end

  # Ferrum 0.22 (rubycdp/ferrum#751) returns Download objects. Each is also
  # its path, so suites comparing or reading the paths we returned keep
  # working.
  describe "Download objects" do
    let(:downloads) do
      transport.define_singleton_method(:command) do |_, _params, on_success:|
        on_success.call
        {}
      end
      Capybara::Lightpanda::Downloads.new(transport).tap { |d| d.download_path = "/dl" }
    end

    def begin_download(guid, name = "report.csv")
      transport.dispatch("Browser.downloadWillBegin",
                         { "guid" => guid, "url" => "http://app.test/#{name}", "suggestedFilename" => name,
                           "frameId" => "F1", })
    end

    def progress(guid, state, received = 30)
      transport.dispatch("Browser.downloadProgress",
                         { "guid" => guid, "state" => state, "totalBytes" => 30, "receivedBytes" => received })
    end

    it "describes a completed file and is still its path" do
      downloads
      begin_download("g1")
      progress("g1", "inProgress", 0)
      progress("g1", "completed")

      download = downloads.files.first
      assert_equal "/dl/report.csv", download
      assert_equal "/dl/report.csv", download.path
      assert_instance_of String, download.path
      assert_equal ["g1", "http://app.test/report.csv", "report.csv", "F1"],
                   [download.guid, download.url, download.suggested_filename, download.frame_id]
      assert_equal [:completed, 30, 30], [download.state, download.received_bytes, download.total_bytes]
      assert download.completed?
      refute download.canceled?
      assert_equal "/dl/report.csv", download.to_h["filePath"]
    end

    # Lightpanda reports progress before completion; only a finished file is
    # listed, and a canceled one never is.
    it "lists only completed downloads" do
      downloads
      begin_download("g1", "a.csv")
      begin_download("g2", "b.csv")
      progress("g1", "inProgress", 0)
      assert_empty downloads.files
      assert downloads.in_progress?

      progress("g2", "canceled")
      progress("g1", "completed")
      assert_equal ["/dl/a.csv"], downloads.files
      refute downloads.in_progress?
    end
  end
end
