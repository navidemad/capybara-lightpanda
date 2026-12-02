# frozen_string_literal: true

require_relative "../test_helper"

# execute_script discards its result, but Lightpanda still hands back a
# RemoteObject handle when the script's value is an object (the completion
# value of `window.store = {...}`, or `return {...}` with arguments). Kept,
# each handle pins its object in V8 until the page navigates, so a suite that
# seeds state through execute_script grows the page's heap call after call.
# Ferrum releases these since 0.22 (#757).
describe "Capybara::Lightpanda execute_script result handles" do
  let(:session) { TestSessions::Lightpanda }
  let(:browser) { session.driver.browser }

  after { session.reset_session! }

  before { session.visit("/") }

  # Records the objectId of every object a Runtime.evaluate/callFunctionOn
  # returns, at the client so both execute paths are seen, and so the test can
  # ask the browser afterwards whether each handle still resolves. The
  # document handle the arguments path binds to is the call's target, not its
  # result, so it isn't recorded.
  def capture_result_handles
    handles = []
    client = browser.instance_variable_get(:@client)
    client.define_singleton_method(:command) do |method, *rest, **kw|
      response = super(method, *rest, **kw)
      result = response.is_a?(Hash) ? response["result"] : nil
      if %w[Runtime.evaluate Runtime.callFunctionOn].include?(method) &&
         result.is_a?(Hash) && result["objectId"] && result["subtype"] != "node"
        handles << result["objectId"]
      end
      response
    end
    yield
    handles
  ensure
    client.singleton_class.send(:remove_method, :command)
  end

  def handle_alive?(object_id)
    browser.page_command("Runtime.getProperties", objectId: object_id, ownProperties: true)
    true
  rescue Capybara::Lightpanda::Error
    false
  end

  it "releases the object a script without arguments evaluates to" do
    handles = capture_result_handles { session.execute_script("window.seeded = { items: [1, 2, 3] }") }

    refute_empty handles, "the script's completion value should come back as an object handle"
    handles.each { |id| refute handle_alive?(id), "result handle #{id} was not released" }
    assert_equal 3, session.evaluate_script("window.seeded.items.length")
  end

  it "releases the object a script with arguments returns" do
    handles = capture_result_handles { session.execute_script("return { seen: arguments[0] }", 42) }

    refute_empty handles, "the returned object should come back as an object handle"
    handles.each { |id| refute handle_alive?(id), "result handle #{id} was not released" }
  end
end
