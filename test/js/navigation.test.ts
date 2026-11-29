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

type Listener = (e: { destination?: { sameDocument: boolean } }) => void;

function load(opts: { top?: boolean; navigationApi?: boolean } = {}) {
  const listeners: Listener[] = [];
  const win: Record<string, unknown> = {};
  win.top = opts.top === false ? {} : win;
  if (opts.navigationApi !== false) {
    win.navigation = { addEventListener: (type: string, fn: Listener) => type === "navigate" && listeners.push(fn) };
  }
  const take = new Function("window", `${SRC}\n;return takeNavigationRequests;`)(win) as () => number;
  const navigate = (sameDocument: boolean) => listeners.forEach((fn) => fn({ destination: { sameDocument } }));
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
