# frozen_string_literal: true

module PendingReview
  def self.path(target)
    ".github/real-apps/pending/#{target}.txt"
  end

  def self.instructions(target)
    <<~TEXT.chomp
      1. Check why each example was skipped. If the skip was unexpected, fix the cause and rerun the tests.
      2. Only if the skip is intentional, copy the exact `ID or path # full description` into
         `#{path(target)}`. Use one line per example, omit the `PENDING` label and create the file if needed.
      3. CI reads passes automatically from the report. Remove entries that now pass so a future skip fails CI.
    TEXT
  end
end
