const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");

function setup(fetch) {
  const events = {};
  let poll;
  let reloads = 0;
  const window = {
    jQuery: () => ({ on: (event, handler) => { events[event] = handler; } }),
    addEventListener: (event, handler) => { events[event] = handler; },
    setInterval: (handler) => { poll = handler; return 1; },
    clearInterval: () => { poll = null; },
    setTimeout: () => 2,
    clearTimeout: () => {},
    fetch,
    location: {
      href: "https://example.org/climate/",
      reload: () => { reloads++; }
    }
  };
  const document = {
    readyState: "complete",
    visibilityState: "visible",
    addEventListener: (event, handler) => { events[event] = handler; }
  };
  const navigator = { onLine: true };
  vm.runInNewContext(
    fs.readFileSync(path.join(__dirname, "../../www/reconnect.js"), "utf8"),
    { window, document, navigator, AbortController }
  );
  return { events, navigator, poll: () => poll(), reloads: () => reloads, polling: () => !!poll };
}

test("reloads only after disconnect and a successful app response", async () => {
  const app = setup(async (url, options) => {
    assert.equal(url, "https://example.org/climate/");
    assert.equal(options.method, "HEAD");
    assert.equal(options.cache, "no-store");
    return { ok: true };
  });
  await app.events.online();
  assert.equal(app.reloads(), 0);
  app.events["shiny:disconnected"]();
  await app.poll();
  assert.equal(app.reloads(), 1);
  assert.equal(app.polling(), false);
});

test("keeps polling after network errors or unsuccessful responses", async () => {
  let attempts = 0;
  const app = setup(async () => {
    if (++attempts === 1) throw new Error("offline");
    return { ok: false };
  });
  app.events["shiny:disconnected"]();
  await app.poll();
  await app.poll();
  assert.equal(app.reloads(), 0);
  assert.equal(app.polling(), true);
});

test("does not reload if Shiny reconnects during a probe", async () => {
  let resolve;
  const app = setup(() => new Promise((done) => { resolve = done; }));
  app.events["shiny:disconnected"]();
  const pending = app.poll();
  app.events["shiny:connected"]();
  resolve({ ok: true });
  await pending;
  assert.equal(app.reloads(), 0);
  assert.equal(app.polling(), false);
});

test("skips offline probes and checks again when online", async () => {
  let attempts = 0;
  const app = setup(async () => { attempts++; return { ok: true }; });
  app.events["shiny:disconnected"]();
  app.navigator.onLine = false;
  await app.poll();
  assert.equal(attempts, 0);
  app.navigator.onLine = true;
  await app.events.online();
  assert.equal(app.reloads(), 1);
});
