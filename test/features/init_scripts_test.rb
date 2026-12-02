# frozen_string_literal: true

require_relative "../test_helper"
require "tmpdir"

# Ferrum/Cuprite 0.22's `init_scripts:` (the former `extensions:`): stubs a
# suite installs in every document before the app's own scripts run, such as
# a fixed clock or a disabled analytics client. Registered through
# Page.addScriptToEvaluateOnNewDocument after the `_lightpanda` bundle.
describe "Capybara::Lightpanda init_scripts" do
  script_dir = Dir.mktmpdir("lightpanda-init-scripts")
  stub_path = File.join(script_dir, "stub.js")
  File.write(stub_path, "window.initOrder = (window.initOrder || '') + 'file';")

  Capybara.register_driver(:lightpanda_init_scripts) do |app|
    Capybara::Lightpanda::Driver.new(
      app,
      timeout: 10,
      extensions: [{ source: "window.initOrder = 'legacy,';" }],
      init_scripts: [stub_path, { source: "window.initValue = 'top';" }],
      browser_path: ENV["LIGHTPANDA_BIN"] || Capybara::Lightpanda::Binary.update
    )
  end

  # One Lightpanda for the file: add_init_script changes the session for
  # good, so these examples can't share the suite's session.
  def self.init_session
    @init_session ||= Capybara::Session.new(:lightpanda_init_scripts, TestApp)
  end

  Minitest.after_run do
    @init_session&.driver&.quit
    FileUtils.rm_rf(script_dir)
  end

  let(:session) { self.class.init_session }

  after { session.reset_session! }

  it "runs before the page's own scripts, legacy extensions first" do
    session.visit("/lightpanda/init_script_probe")

    assert_equal "top/legacy,file", session.find("#seen").text
  end

  it "runs in iframes too" do
    session.visit("/lightpanda/with_frame")

    session.within_frame("test-frame") do
      assert_equal "top", session.evaluate_script("window.initValue")
    end
  end

  # reset_session! disposes the context and creates a new page; the scripts
  # live in the options, not on the old target.
  it "runs again on the page a reset creates" do
    session.reset_session!
    session.visit("/lightpanda/init_script_probe")

    assert_equal "top/legacy,file", session.find("#seen").text
  end

  # Chrome doesn't run them in the initial about:blank document, and a stub
  # written for the app's pages may expect elements a blank page lacks.
  it "does not run in the blank page a session starts on" do
    assert_nil session.evaluate_script("window.initValue")
    assert session.evaluate_script("typeof window._lightpanda === 'object'"), "the driver bundle still runs there"
  end

  # Sets its own variable: the script stays for the rest of the file, and the
  # other examples run in any order.
  it "adds a script for the next documents, and keeps it after a reset" do
    browser = session.driver.browser
    session.visit("/lightpanda/init_script_probe")
    browser.add_init_script(source: "window.addedValue = window.initValue + '+added';")

    assert_nil session.evaluate_script("window.addedValue"), "the current document is left alone"
    session.visit("/lightpanda/init_script_probe")
    assert_equal "top+added", session.evaluate_script("window.addedValue")

    session.reset_session!
    session.visit("/lightpanda/init_script_probe")
    assert_equal "top+added", session.evaluate_script("window.addedValue")
    assert_equal "window.addedValue = window.initValue + '+added';", browser.init_scripts.last
  end
end
