// The navigation-request counter (navigation.js) behind Browser#wait_for_idle.
// Lightpanda can start a navigation 60-125 ms after the click that requested
// it, past the 50 ms sniff; this count is what tells wait_for_idle to keep
// waiting. It must count only the top page's cross-document requests: a
// same-document one never starts a navigation, so counting it would make
// every pushState or anchor click wait out the 1 s grace.

import { test, expect } from "bun:test";
import { readFileSync } from "node:fs";

const SRC = readFileSync(
  new URL("../../lib/capybara/lightpanda/javascripts/navigation.js", import.meta.url),
  "utf8",
);

type NavEvent = {
  destination?: { sameDocument: boolean };
  cancelable: boolean;
  canIntercept: boolean;
  defaultPrevented: boolean;
  preventDefault: () => void;
  intercept: (opts?: unknown) => void;
};
type Listener = (e: NavEvent) => void;

// A NavigateEvent as the browser hands it out: preventDefault does nothing
// on a non-cancelable event, intercept throws when it isn't allowed.
function navEvent(sameDocument: boolean, opts: { cancelable?: boolean; canIntercept?: boolean } = {}): NavEvent {
  const e: NavEvent = {
    destination: { sameDocument },
    cancelable: opts.cancelable !== false,
    canIntercept: opts.canIntercept !== false,
    defaultPrevented: false,
    preventDefault() {
      if (e.cancelable) e.defaultPrevented = true;
    },
    intercept() {
      if (!e.canIntercept) throw new Error("SecurityError");
    },
  };
  return e;
}

function load(opts: { top?: boolean; navigationApi?: boolean } = {}) {
  const listeners: Listener[] = [];
  const win: Record<string, unknown> = {};
  win.top = opts.top === false ? {} : win;
  if (opts.navigationApi !== false) {
    win.navigation = { addEventListener: (type: string, fn: Listener) => type === "navigate" && listeners.push(fn) };
  }
  const take = new Function("window", `${SRC}\n;return takeNavigationRequests;`)(win) as () => number;
  // Dispatches to the bundle's listener first, then to the page's handler,
  // in registration order, as the browser does.
  const navigate = (sameDocument: boolean, page?: (e: NavEvent) => void, opts = {}) => {
    const e = navEvent(sameDocument, opts);
    listeners.forEach((fn) => fn(e));
    page?.(e);
    return e;
  };
  return { take, navigate, listeners };
}

test("counts the top page's cross-document requests, and take resets", () => {
  const { take, navigate } = load();
  navigate(false);
  navigate(false);
  expect(take()).toBe(2);
  expect(take()).toBe(0);
});

test("ignores same-document requests", () => {
  const { take, navigate } = load();
  navigate(true);
  expect(take()).toBe(0);
});

test("a frame doesn't listen: wait_for_idle follows the main frame only", () => {
  const { listeners } = load({ top: false });
  expect(listeners.length).toBe(0);
});

test("without the Navigation API it reports nothing and doesn't throw", () => {
  const { take } = load({ navigationApi: false });
  expect(take()).toBe(0);
});

// A cancelled or intercepted request never starts a navigation. Left in the
// count, each such click waited the whole 1 s grace (measured: 1 054 ms
// against 52 ms), on every link of an app routing through the Navigation API.
test("a request the page cancels is not counted", () => {
  const { take, navigate } = load();
  const e = navigate(false, (ev) => ev.preventDefault());
  expect(e.defaultPrevented).toBe(true);
  expect(take()).toBe(0);
});

test("a request the page intercepts is not counted", () => {
  const { take, navigate } = load();
  navigate(false, (ev) => ev.intercept({}));
  expect(take()).toBe(0);
});

test("cancelling and intercepting one request takes it out once", () => {
  const { take, navigate } = load();
  navigate(false);
  navigate(false, (ev) => {
    ev.intercept({});
    ev.preventDefault();
  });
  expect(take()).toBe(1);
});

// These two go on to navigate, so the wait must still cover them.
test("preventDefault on a non-cancelable request still counts", () => {
  const { take, navigate } = load();
  navigate(false, (ev) => ev.preventDefault(), { cancelable: false });
  expect(take()).toBe(1);
});

test("an intercept the browser refuses still counts", () => {
  const { take, navigate } = load();
  navigate(false, (ev) => {
    try {
      ev.intercept({});
    } catch {
      // the page's own problem
    }
  }, { canIntercept: false });
  expect(take()).toBe(1);
});
