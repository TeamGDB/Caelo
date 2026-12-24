import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
assert.equal(JSON.parse(readFileSync("package.json")).type, "module");

// Имитируем загрузку пакета в игровом режиме без Steam и сетевых вызовов.
const component = (type, props) => ({ type, ...props });
const render = async (s, settings) => {
  const values = [s, settings, false, "", "", "", "", "", "", ""];
  const api = {
    _version: 2,
    callable: (name) => {
      assert.equal(name, "request");
      return async () => {};
    },
  };
  const init = {
    connect: (_, name) => {
      assert.equal(name, "Caelo");
      return api;
    },
  };
  Object.assign(globalThis, {
    window: { __DECKY_SECRET_INTERNALS_DO_NOT_USE_OR_YOU_WILL_BE_FIRED_deckyLoaderAPIInit: init },
    SP_REACT: { useState: () => [values.shift(), () => {}], useRef: () => ({}), useEffect() {} },
    SP_JSX: { jsx: component, jsxs: component, Fragment: "section" },
    DFL: new Proxy({}, { get: (_, name) => name }),
  });
  const pluginModule = await import("./dist/index.js");
  assert.equal(typeof pluginModule.default, "function");
  const plugin = pluginModule.default();
  assert.equal(plugin.name, "Caelo");
  // В списке Decky место под значок определяется кеглем строки.
  assert.equal(plugin.icon.type, "svg");
  assert.equal(plugin.icon.width, "1em");
  assert.equal(plugin.icon.height, "1em");
  assert.equal(plugin.icon.fill, "currentColor");
  assert.equal(plugin.icon.viewBox, "0 0 24 24");
  return JSON.stringify(plugin.content.type());
};
const state = {
  updates: { version: "1.2.3", enabled: true, online: true },
  choices: [{ name: "Test", id: "1", kind: "AmneziaWG" }],
  up: true,
  wanted: true,
  active: "Test",
  ping: 42,
  traffic: { down: 9, up: 3 },
  mask: {},
  profiles: [],
  since: 2,
  mode: "off",
};
assert.match(await render(state, "home"), /42 мс/);
assert.match(await render({ ...state, choices: [], up: false, wanted: false }, "home"), /Добавить подписку/);
assert.match(await render({ ...state, games: [400], runningGames: [500] }, "games"), /AppID 500/);
assert.match(await render({ ...state, selected: "1", mode: "off" }, "checks"), /Скорость загрузки/);
assert.doesNotMatch(await render({ ...state, selected: "1", mode: "only" }, "checks"), /Скорость загрузки/);
assert.match(await render(state, "sources"), /"bIsPassword":true/);
assert.match(await render(state, "routeDetails"), /Сохранить маршруты/);
assert.match(await render(state, "updates"), /Проверить обновления/);
assert.doesNotMatch(await render(state, "home"), /Автообновление/);
for (const tab of ["home", "settings", "servers", "lists", "checks", "mask", "appearance", "config"])
  assert.ok((await render(state, tab)).length > 0);

// Выбор направления должен пережить закрытие панели до очередного опроса.
// Проверяем именно вызов службы и следующий рендер с сохранённым состоянием.
const walk = (child) => {
  if (!child || typeof child !== "object") return [];
  return Array.isArray(child) ? child.flatMap(walk) : [child, ...walk(child.children)];
};
const routed = {
  ...state,
  up: false,
  wanted: false,
  routes: "10.10.0.0/16",
  check: "10.10.1.1:80",
  lists: [{ count: 1354, enabled: true, name: "List" }],
};
const actions = [];
const api = {
  _version: 2,
  callable: () => async (action, value, check) => {
    if (action !== "update-ready") actions.push([action, value, check]);
    return routed;
  },
};
window.__DECKY_SECRET_INTERNALS_DO_NOT_USE_OR_YOU_WILL_BE_FIRED_deckyLoaderAPIInit.connect = () => api;
const entry = await import("./dist/index.js?route-selection");
function routing(current, page = "routes") {
  const values = [current, page, false, "", "", current.routes, current.check, "", "", ""];
  SP_REACT.useState = () => [values.shift(), () => {}];
  const nodes = walk(entry.default().content.type());
  return nodes;
}
for (const mode of ["direct", "only", "off"]) {
  const buttons = routing(routed);
  const option = buttons.find((b) => b["data-mode"] === mode);
  assert.ok(option, "Кнопка режима " + mode);
  const button = walk(option).find((b) => b.type === "DialogButton");
  assert.equal(button.disabled, false);
  await button.onClick();
  assert.deepEqual(actions.pop(), [mode === "off" ? "off-routes" : mode, routed.routes, routed.check]);
  const saved = routing({ ...routed, mode });
  assert.deepEqual(
    saved.filter((b) => b["data-active"] === true).map((b) => b["data-mode"]),
    [mode]
  );
}
assert.equal(
  walk(routing({ ...routed, wanted: true }).find((b) => b["data-mode"] === "direct")).find(
    (n) => n.type === "DialogButton"
  ).disabled,
  true
);

const gameButtons = routing({ ...routed, runningGames: [440] }, "games").filter(
  (b) => b.type === "DialogButton"
);
await gameButtons.find((b) => JSON.stringify(b).includes("AppID 440")).onClick();
assert.deepEqual(actions.pop(), ["game-add", "440", ""]);
