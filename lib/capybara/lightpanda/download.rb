# frozen_string_literal: true

module Capybara
  module Lightpanda
    # A downloaded file, as Ferrum 0.22 returns it (rubycdp/ferrum#751):
    # `downloads.files`, `await_download` and `wait` hand these out, so a 0.22
    # suite can call `download.path` or `download.suggested_filename`.
    #
    # It is also the file's absolute path, as a String: callers written before
    # it existed compare, join and `File.read` the result, and keep working.
    # The path is the one Downloads computed from the destination and the
    # suggested name (or the guid with `:allow_and_name`), because Lightpanda's
    # events carry no `filePath` (verified 2026-12-02 in browser.zig).
    class Download < String
      STATES = { "inProgress" => :in_progress, "completed" => :completed, "canceled" => :canceled }.freeze

      # `params` are the Browser.downloadWillBegin event's.
      def initialize(path, params)
        super(path)
        @params = params
      end

      def path = to_s
      def guid = @params["guid"]
      def url = @params["url"]
      def suggested_filename = @params["suggestedFilename"]
      def frame_id = @params["frameId"]
      def received_bytes = @params["receivedBytes"]
      # `0` when the server sends no length.
      def total_bytes = @params["totalBytes"]

      # nil until the first Browser.downloadProgress.
      def state = STATES[@params["state"]]
      def completed? = state == :completed
      def canceled? = state == :canceled

      # The event params merged so far, plus `filePath` as Chrome reports it.
      def to_h = @params.merge("filePath" => path)

      # Merges a Browser.downloadProgress event.
      def update(params)
        @params = @params.merge(params)
      end
    end
  end
end
