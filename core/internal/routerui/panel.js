"use strict";
const el = (id) => document.getElementById(id);
const paths = {
  home: "M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z",
  globe: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2c6 5 6 15 0 20-6-5-6-15 0-20",
  settings:
    "M12 8a4 4 0 1 1 0 8 4 4 0 0 1 0-8M10 2h4l.6 2.4 2 .9 2.4-1.1 2.4 3.2-1.7 2 .4 2.6 2 1.5-1.3 4-2.7-.1-1.7 1.6-.4 2.5h-8L7.5 19l-1.7-1.6-2.7.1-1.3-4L4 12l.4-2.6-1.7-2 2.4-3.2 2.4 1.1 2-.9z",
  file: "M5 3h9l5 5v13H5z M14 3v6h5 M9 13h6 M9 17h4",
  devices: "M3 4h13v13H3z M9 17v3 M6 20h6 M15 9h6v12h-6z M17.5 18h1",
  routes: "M12 2 2 7l10 5 10-5z M2 12l10 5 10-5 M2 17l10 5 10-5",
  mask: "M12 2 3 6v6q0 6 9 10 9-4 9-10V6z M8 12l3 3 5-6",
  diag: "M2 12h5l3-9 4 18 3-9h5",
  exit: "M10 4H4v16h6 M10 12h12l-5-5m0 10 5-5",
  down: "M19 5 5 19V8m0 11h11",
  up: "M5 19 19 5H8m11 0v11",
  speed: "M3 19a10 10 0 1 1 18 0H3z M12 14l4-6 M5 13h1 M12 5v1 M18 13h1 M7 8l1 1",
  signal: "M4 20v-3m5 3v-8m5 8V8m5 12V4",
  power: "M12 2v10M6 5a9.3 9.3 0 1 0 12 0",
  router: "M3 13h18v7H3zM6 16.5h.2M10 16.5h.2M16 16.5h2 M5 13V5m14 8V5 M9 6q3-3 6 0 M11 9q1-1 2 0",
  next: "M9 5l7 7-7 7",
  check: "M4 12l5 5L20 6",
  bolt: "M14 2 4 14h6l-1 8 11-13h-7z",
  trash: "M4 6h16M9 6V3h6v3m-9 0 1 15h10l1-15M10 10v7m4-7v7",
  refresh: "M4 11a8 8 0 0 1 15-3l1 2V4m0 6h-6m6 3a8 8 0 0 1-15 3l-1-2v6m0-6h6",
  clock: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2",
};
const icon = (k) =>
  '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="' +
  paths[k] +
  '"/></svg>';
const esc = (s) =>
  String(s ?? "").replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c])
  );
const nav = [
  ["home", "home", "Обзор", "Overview"],
  ["servers", "globe", "Серверы", "Servers"],
  ["profiles", "file", "Профили", "Profiles"],
  ["routes", "routes", "Маршруты", "Routing"],
  ["mask", "mask", "Маскировка", "Masking"],
  ["diagnostics", "diag", "Диагностика", "Diagnostics"],
  ["settings", "settings", "Настройки", "Settings"],
];
const lan = location.protocol === "https:";
const showDevices = lan;
if (showDevices) nav.splice(4, 0, ["devices", "devices", "Устройства", "Devices"]);
let code = "",
  busy = false,
  last,
  current = "home",
  english = false,
  noticeTimer,
  force = false,
  samples = [];
const t = (ru, en) => (english ? en : ru);
const text = (id, value) => (el(id).textContent = value);
const click = (id, fn) => (el(id).onclick = fn);
const notice = (s) => {
  text("notice", s);
  el("notice").hidden = !s;
  clearTimeout(noticeTimer);
  noticeTimer = setTimeout(() => (el("notice").hidden = true), 6000);
};
function page(id) {
  current = id;
  for (const n of document.querySelectorAll(".page")) n.hidden = n.id !== id;
  for (const btn of el("nav").children) btn.classList.toggle("current", btn.dataset.page === id);
  text("pageTitle", nav.find((n) => n[0] === id)[english ? 3 : 2]);
  el("locked").hidden = !last?.wanted || !["routes", "mask", "profiles", "servers"].includes(current);
  if (id === "devices") void devices();
  window.scrollTo(0, 0);
}
function language(s) {
  english = s.language === "en" || (s.language === "system" && !navigator.language.startsWith("ru"));
  document.documentElement.lang = english ? "en" : "ru";
  for (const n of document.querySelectorAll("[data-en]")) {
    if (!n.dataset.ru) n.dataset.ru = n.textContent;
    n.textContent = english ? n.dataset.en : n.dataset.ru;
  }
  el("nav").innerHTML = nav
    .map(
      ([key, i, ru, en]) =>
        '<button data-page="' + key + '" title="' + t(ru, en) + '">' + icon(i) + t(ru, en) + "</button>"
    )
    .join("");
  el("search").placeholder = t("Поиск сервера", "Search servers");
  el("leave").title = t("Выйти", "Sign out");
  page(current);
}
const fmt = (n, rate = false) => {
  const base = rate ? 1024 : 1048576;
  const unit = rate ? t(["КБ/с", "МБ/с"], ["KB/s", "MB/s"]) : t(["МБ", "ГБ"], ["MB", "GB"]);
  return (
    (n >= base * 1024 ? (n / base / 1024).toFixed(1) : Math.round(n / base)) +
    " <em>" +
    unit[Number(n >= base * 1024)] +
    "</em>"
  );
};
function clock(seconds) {
  return [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, Math.floor(seconds) % 60]
    .map((x) => String(x).padStart(2, "0"))
    .join(":");
}
function graph(s) {
  if (!s.up || (last && s.since !== last.since)) samples = [];
  if (s.up) samples.push([s.traffic.down, s.traffic.up]);
  samples = samples.slice(-31);
  const max = Math.max(1024, ...samples.flat()) * 1.1;
  for (const [i, id] of ["rx", "tx"].entries()) {
    const line = samples
      .map((v, k) => (k ? "L" : "M") + (31 - samples.length + k) * 18 + " " + (87 - (80 * v[i]) / max))
      .join(" ");
    el(id).setAttribute("d", line);
    if (!i) el("fill").setAttribute("d", line ? line + "L540 87H" + (31 - samples.length) * 18 + "Z" : "");
  }
}
const flag = (c) =>
  c && /^[A-Z]{2}$/.test(c)
    ? '<span class="flag">' + String.fromCodePoint(...[...c].map((x) => 127397 + x.charCodeAt(0))) + "</span>"
    : '<span class="symbol">' + icon("globe") + "</span>";
function item(i, name, sub, end, attr = "") {
  return (
    '<button class="item" ' +
    attr +
    ">" +
    i +
    '<span class="copy">' +
    esc(name) +
    "<small>" +
    esc(sub) +
    '</small></span><span class="side">' +
    end +
    "</span></button>"
  );
}
function serverItem(n, s, detail = false) {
  const chosen = n.id === (s.activeId || s.selected);
  const latency = n.probe || (s.activeId === n.id && s.up ? s.ping : 0);
  const speed =
    detail && n.mbps > 0
      ? " · " +
        n.mbps.toFixed(1) +
        t(" Мбит/с", " Mbps") +
        " · " +
        new Date(n.speedAt * 1000).toLocaleString(english ? "en" : "ru", {
          dateStyle: "short",
          timeStyle: "short",
        })
      : "";
  const row = item(
    flag(n.country),
    n.name,
    n.kind + (detail && n.description ? " · " + n.description : "") + speed,
    (latency > 0 ? Number(latency) + t(" мс", " ms") : latency < 0 ? "—" : "") +
      (chosen ? '<span class="checked">' + icon("check") + "</span>" : icon("next")),
    'data-node="' + esc(n.id) + '"'
  );
  if (!detail) return row;
  const canTest = !n.pending && (!s.wanted || (s.up && n.id === s.activeId && s.mode === "off"));
  const label = esc(t("Замерить скорость", "Test speed") + " · " + n.name);
  return (
    '<div class="serverRow">' +
    row +
    (canTest
      ? '<button class="speedBtn" aria-label="' +
        label +
        '" title="' +
        label +
        '" data-speed="' +
        esc(n.id) +
        '"' +
        (s.running ? " disabled" : "") +
        ">" +
        icon("speed") +
        "</button>"
      : "") +
    "</div>"
  );
}
function renderServers(s) {
  text(
    "speedHint",
    s.wanted && s.mode !== "off"
      ? t(
          "Замер скорости доступен при отключённом VPN или в режиме «Весь трафик».",
          "To test speed, disconnect or use All traffic mode."
        )
      : t(
          "Спидометр запускает загрузку 10 МиБ через выбранный сервер. При подключении доступен только активный сервер.",
          "The speedometer downloads 10 MiB through that server. While connected, only the active server can be tested."
        )
  );
  const q = el("search").value.toLowerCase();
  const byActive = [...s.choices].sort(
    (a, b) => Number(b.id === (s.activeId || s.selected)) - Number(a.id === (s.activeId || s.selected))
  );
  el("quickList").innerHTML =
    byActive
      .slice(0, 3)
      .map((n) => serverItem(n, s))
      .join("") ||
    item(icon("file"), t("Добавить подписку", "Add subscription"), "", icon("next"), 'data-page="profiles"');
  el("serverList").innerHTML =
    item(
      icon("bolt"),
      t("Автоматически", "Automatic"),
      "",
      icon(s.selected ? "next" : "check"),
      'data-node=""'
    ) +
    s.choices
      .filter((n) => (n.name + " " + n.kind).toLowerCase().includes(q))
      .map((n) => serverItem(n, s, true))
      .join("");
}
function choices(s) {
  const old = last;
  if (!old || force || old.language !== s.language) {
    language(s);
    for (const key of ["udp", "tcp"]) {
      const select = el(key);
      select.replaceChildren(new Option(t("Без маскировки", "Unmodified"), "baseline"));
      for (const p of s.profiles) if (p.tcp === (key === "tcp")) select.add(new Option(t(p.ru, p.en), p.id));
    }
  }
  document.documentElement.classList.toggle(
    "light",
    s.theme === "light" || (s.theme === "system" && matchMedia("(prefers-color-scheme:light)").matches)
  );
  if (!old || force) {
    el("mode").value = s.mode;
    el("ranges").value = s.routes;
    el("target").value = s.check;
  }
  for (const key of ["udp", "tcp"]) el(key).value = s.mask[key];
  for (const key of ["auto", "enabled", "stable"]) el(key).checked = s.mask[key];
  el("theme").value = s.theme || "dark";
  el("language").value = s.language || "ru";
  el("daily").checked = s.daily;
  el("logging").checked = s.logging;
  el("startup").checked = s.autoStart;
  el("engine").value = s.engine || "go";
  el("gwmtu").value = String(s.gatewayMTU || 0);
  if (
    !old ||
    force ||
    JSON.stringify([old.sources, old.lists, old.choices]) !== JSON.stringify([s.sources, s.lists, s.choices])
  ) {
    el("feeds").innerHTML = (s.sources || [])
      .map((host, i) => item(icon("file"), host, "", icon("trash"), 'data-remove-source="' + i + '"'))
      .join("");
    el("locals").innerHTML = s.choices
      .filter((n) => n.local)
      .map(
        (n) =>
          '<div class="flex">' +
          item(icon("file"), n.name, n.kind, icon("next"), 'data-rename="' + esc(n.id) + '"') +
          '<button data-delete="' +
          esc(n.id) +
          '">' +
          icon("trash") +
          "</button></div>"
      )
      .join("");
    el("lists").innerHTML = (s.lists || [])
      .map(
        (l, i) =>
          '<div class="item wrap"><button class="text" data-open="' +
          i +
          '">' +
          esc(l.name) +
          " · " +
          l.count +
          '</button><input type="checkbox" data-toggle="' +
          i +
          '" ' +
          (l.enabled ? "checked" : "") +
          ">" +
          (l.remote ? '<button data-reload="' + i + '">' + icon("refresh") + "</button>" : "") +
          '<button data-drop="' +
          i +
          '">' +
          icon("trash") +
          "</button></div>"
      )
      .join("");
  }
  el("previewBox").hidden = !s.previewCount;
  text("prefixes", (s.preview || []).join(", ") + " · " + s.previewCount);
  const u = s.updates;
  text("build", "Caelo " + u.version + " · " + t("Стабильная", "Stable"));
  el("automatic").checked = u.enabled;
  text("result", u.note || t("Установка при отключённом VPN.", "Updates wait for VPN to stop."));
  el("automatic").disabled = el("poll").disabled = u.busy || !u.online;
  el("upgrade").disabled = u.busy || s.wanted;
  el("upgrade").hidden = !u.available;
  text("upgrade", t("Установить ", "Install ") + u.available);
  el("refresh").disabled = !s.sources?.length;
  for (const btn of document.querySelectorAll(
    ".edit,[data-toggle],[data-reload],[data-drop],[data-rename],[data-delete],[data-remove-source]"
  ))
    btn.disabled = s.wanted || s.running;
  for (const k of ["probe", "discover"]) el(k).disabled = s.wanted || s.running || !s.selected;
  el("all").disabled = s.running || s.wanted || !s.choices.length;
  el("health").disabled = el("verify").disabled = !s.choices.length || s.running;
  el("power").disabled = s.running && !s.wanted;
  el("task").hidden = !s.running;
  text("progress", s.trial);
  el("locked").hidden = !s.wanted || !["routes", "mask", "profiles", "servers"].includes(current);
}
function draw(s) {
  el("offline").hidden = true;
  el("login").hidden = true;
  el("app").hidden = false;
  choices(s);
  const active = s.choices.find((n) => n.id === (s.activeId || s.selected));
  const now = Date.now() / 1000;
  const mode = {
    only: t("Только список", "Only listed"),
    off: t("Весь трафик", "All traffic"),
    direct: t("Кроме списка", "Bypass listed"),
  }[s.mode];
  text("version", "Caelo " + s.core);
  text(
    "server",
    s.active ||
      active?.name ||
      (s.choices.length ? t("Автовыбор", "Automatic") : t("Добавьте подписку", "Add a subscription"))
  );
  text(
    "picked",
    (active?.name || t("Выберите сервер", "Choose a server")) +
      (active?.profile ? " · " + active.profile : "")
  );
  text(
    "state",
    s.up
      ? t("Подключено", "Connected")
      : s.wanted
      ? t("Проверка связи", "Checking")
      : t("Отключено", "Disconnected")
  );
  el("hero").classList.toggle("up", s.up);
  const engine = { go: "Go+", standard: "Go", kernel: "Linux" }[s.activeEngine];
  text("subline", s.message || [active?.kind || s.protocol, engine, mode].filter(Boolean).join("   ·   "));
  text(
    "act",
    !s.choices.length
      ? t("Добавить", "Add")
      : s.wanted
      ? t("Отключить", "Disconnect")
      : t("Подключить", "Connect")
  );
  for (const k of ["down", "up"]) el(k).innerHTML = s.up ? fmt(s.traffic[k], true) : "—";
  el("ping").innerHTML = s.up && s.ping ? Number(s.ping) + " <em>" + t("мс", "ms") + "</em>" : "—";
  el("total").innerHTML =
    t("За сеанс  ", "Session  ") + "↓ " + fmt(s.traffic.rx) + "  ↑ " + fmt(s.traffic.tx);
  text("duration", s.since ? clock(Math.max(0, now - s.since)) : "00:00:00");
  graph(s);
  const live = s.wg > 0 && now - s.wg < 180;
  text(
    "wg",
    live
      ? t("Связь есть", "Online") + " · MTU 1420"
      : s.wg === 0
      ? t("Интерфейс недоступен", "Unavailable")
      : t("Нет свежего ответа", "No recent reply")
  );
  text(
    "external",
    s.up
      ? s.protocol +
          (s.activeMTU ? " · MTU " + s.activeMTU : "") +
          " · " +
          t("Трафик проверен", "Traffic verified")
      : s.message || el("state").textContent
  );
  el("wgDot").classList.toggle("live", live);
  el("vpnDot").classList.toggle("live", s.up);
  el("shortcuts").innerHTML = [
    ["routes", "routes", t("Маршруты", "Routing"), mode],
    [
      "mask",
      "mask",
      t("Маскировка", "Masking"),
      s.mask.enabled
        ? s.mask.auto
          ? t("Автоподбор", "Automatic")
          : t("Включена", "On")
        : t("Выключена", "Off"),
    ],
    [
      "settings",
      "clock",
      t("Автозапуск", "Autostart"),
      s.autoStart ? t("Включён", "On") : t("Выключен", "Off"),
    ],
  ]
    .map(([p, i, n, d]) =>
      item('<span class="symbol">' + icon(i) + "</span>", n, d, icon("next"), 'data-page="' + p + '"')
    )
    .join("");
  renderServers(s);
  const time = (n) => (n > 0 ? new Date(n * 1000).toLocaleTimeString() : "—");
  el("facts").innerHTML = [
    ["WireGuard", time(s.wg)],
    [t("Последний ответ", "Last reply"), time(s.handshake)],
    [t("Проверка трафика", "Traffic verified"), time(s.verified)],
    ["Caelo", s.core + " · GPL-3.0"],
  ]
    .map(([n, v]) => '<p class="flex">' + esc(n) + "<b>" + esc(v) + "</b></p>")
    .join("");
  text("log", (s.events || []).join("\n"));
  el("clear").hidden = !s.logging;
  if (s.trial && !s.running && s.trial !== last?.trial) notice(s.trial);
  if (s.error) notice(s.error);
  force = false;
  last = s;
}
let policy,
  editing = false;
async function devices(change = {}) {
  if (editing || !showDevices) return;
  editing = el("reloadDevices").disabled = true;
  text(
    "deviceHint",
    change.mac ? t("Сохраняем выбор…", "Saving selection…") : t("Получаем список…", "Loading devices…")
  );
  el("deviceList").inert = true;
  try {
    const res = await fetch("/devices", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      cache: "no-store",
      body: JSON.stringify(change),
    });
    if (res.status === 401) {
      location.reload();
      return;
    }
    if (!res.ok) {
      text(
        "deviceHint",
        res.status === 409
          ? t(
              "Правила изменились. Обновите список и повторите выбор.",
              "Rules changed. Refresh the list and try again."
            )
          : t(
              "Проверьте в GL.iNet, что включён один туннель с профилем Caelo Local и выбраны конкретные устройства.",
              "Enable one Caelo Local tunnel in GL.iNet and select individual devices."
            )
      );
      el("deviceList").replaceChildren();
      return;
    }
    policy = await res.json();
    const count = policy.clients.filter((c) => c.selected).length;
    text(
      "deviceHint",
      t("Через Caelo", "Using Caelo") +
        " · " +
        count +
        "  /  " +
        (policy.kill
          ? t("Kill Switch включён", "Kill Switch on")
          : t("Kill Switch выключен", "Kill Switch off"))
    );
    el("deviceList").innerHTML = policy.clients
      .map((c) => {
        const label = c.name || c.ip || c.mac;
        const info = [
          c.current ? t("Это устройство", "This device") : "",
          c.online ? c.ip : t("Не в сети", "Offline"),
          c.mac,
          c.conflict ? t("Другой туннель", "Other tunnel") : "",
        ]
          .filter(Boolean)
          .join(" · ");
        return (
          '<div class="client"><div><b>' +
          esc(label) +
          "</b><small>" +
          esc(info) +
          '</small></div><button role="switch" aria-label="' +
          esc(label) +
          '" aria-checked="' +
          c.selected +
          '" data-device="' +
          esc(c.mac) +
          '"' +
          (c.conflict || (c.selected && count === 1) ? " disabled" : "") +
          ">" +
          (c.selected ? icon("check") + "Caelo" : t("Добавить", "Add")) +
          "</button></div>"
        );
      })
      .join("");
    if (change.mac) notice(t("Выбор сохранён", "Selection saved"));
  } catch {
    el("deviceList").replaceChildren();
    text(
      "deviceHint",
      t("Проверьте связь с роутером и обновите список.", "Check the connection and refresh the list.")
    );
  } finally {
    editing = el("reloadDevices").disabled = el("deviceList").inert = false;
  }
}
function changeDevice(mac) {
  const c = policy?.clients.find((x) => x.mac === mac);
  if (!c || editing) return;
  const question = c.selected
    ? t(
        "Убрать из Caelo? Устройство вернётся к обычным правилам роутера.",
        "Remove from Caelo? The router’s usual rules will apply."
      )
    : t("Направить через Caelo?", "Route through Caelo?");
  const warning =
    !c.selected && (policy.kill || !last?.up)
      ? t(
          "Без подключения к VPN доступ в интернет может пропасть.",
          "Internet access may stop while the VPN is down."
        )
      : "";
  if (confirm([c.name || c.mac, question, warning].filter(Boolean).join("\n")))
    void devices({ mac, selected: !c.selected, revision: policy.revision });
}
click("reloadDevices", () => void devices());
async function send(action, value = "", check = "") {
  if (busy) return;
  busy = true;
  try {
    const res = await fetch("/api", {
      method: "POST",
      headers: lan
        ? { "Content-Type": "application/json" }
        : { Authorization: "Bearer " + code, "Content-Type": "application/json" },
      body: JSON.stringify({ action, value, check }),
    });
    if (!res.ok) {
      if (lan && (res.status === 503 || res.status === 502)) {
        last = null;
        el("login").hidden = true;
        el("app").hidden = true;
        el("offline").hidden = false;
        return;
      }
      if (res.status === 403 || res.status === 401) {
        last = null;
        code = "";
        el("app").hidden = true;
        el("offline").hidden = true;
        el("login").hidden = false;
        el("auth").hidden = false;
      }
      if (lan && (res.status === 401 || res.status === 403)) {
        authError(t("Сессия истекла. Войдите снова.", "Session expired. Sign in again."));
        return;
      }
      throw Error(
        res.status === 403
          ? t("Проверьте код панели", "Invalid panel code")
          : t("Панель недоступна", "Unavailable")
      );
    }
    const s = await res.json();
    force = ["forget", "language", "only", "direct", "off-routes"].includes(action) && !s.error;
    if (!s.error && ["add", "qr", "local", "forget"].includes(action))
      for (const id of ["url", "custom", "customName"]) el(id).value = "";
    if (!s.error && action === "select") page("home");
    if (!s.error && action === "refresh") notice(t("Список обновлён", "List updated"));
    if (!s.error && ["add", "qr", "local", "only", "direct", "off-routes", "list-save"].includes(action))
      notice(t("Сохранено", "Saved"));
    draw(s);
  } catch (e) {
    notice(e.message);
  } finally {
    busy = false;
  }
}
for (const n of document.querySelectorAll("[data-icon]")) n.innerHTML = icon(n.dataset.icon);
document.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b) return;
  const d = b.dataset;
  if (d.page) page(d.page);
  if (d.node !== undefined) {
    if (last.wanted) {
      notice(t("Сначала отключите VPN", "Disconnect first"));
      return;
    }
    send("select", d.node);
  }
  if (
    d.speed &&
    confirm(
      t(
        "Загрузить 10 МиБ через этот сервер для замера скорости?",
        "Download 10 MiB through this server for a speed test?"
      )
    )
  )
    send("speed", d.speed);
  if (d.device) changeDevice(d.device);
  if (d.rename) {
    const v = prompt(t("Название", "Name"));
    if (v) send("rename", d.rename, v);
  }
  for (const [key, action] of [
    ["delete", "delete"],
    ["drop", "list-delete"],
    ["removeSource", "remove-source"],
  ]) {
    if (d[key] !== undefined && confirm(t("Удалить?", "Remove?"))) send(action, d[key]);
  }
  if (d.reload !== undefined) send("list-refresh", d.reload);
  if (d.open !== undefined) send("list-open", d.open);
});
const authError = (msg) => {
  text("authError", msg);
  el("authError").hidden = !msg;
};
function reveal(show) {
  el("token").type = show ? "text" : "password";
  el("eyeLine").toggleAttribute("hidden", !show);
  el("reveal").setAttribute("aria-pressed", String(show));
  el("reveal").setAttribute(
    "aria-label",
    show ? t("Скрыть пароль", "Hide password") : t("Показать пароль", "Show password")
  );
}
click("reveal", () => reveal(el("token").type === "password"));
const authRequest = (method, data = {}) =>
  fetch("/auth/" + method, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    cache: "no-store",
    body: JSON.stringify(data),
  });
async function login(method, automatic = false) {
  if (el("enter").disabled) return;
  authError("");
  el("enter").disabled = el("sso").disabled = true;
  try {
    let res;
    if (automatic) {
      res = await authRequest("session");
      if (res.status === 401) res = await authRequest("sso", { automatic: true });
    } else if (method === "password") {
      const pending = authRequest("password", {
        password: el("token").value,
        remember: el("remember").checked,
      });
      el("token").value = "";
      reveal(false);
      res = await pending;
    } else res = await authRequest("sso");
    if (res.ok) {
      el("remember").checked = false;
      await send("status");
    } else if (res.status === 429)
      authError(
        t("Слишком много попыток. Попробуйте через 5 минут.", "Too many attempts. Try again in 5 minutes.")
      );
    else if (res.status === 401) {
      if (!automatic)
        authError(
          method === "password"
            ? t("Неверный пароль администратора.", "Incorrect admin password.")
            : t(
                "Сначала войдите в GL.iNet в этом браузере по тому же адресу роутера.",
                "Sign in to GL.iNet first in this browser on the same host."
              )
        );
    } else authError(t("Служба входа недоступна.", "Sign-in service unavailable."));
  } catch {
    authError(t("Нет связи с роутером.", "Cannot reach router."));
  } finally {
    el("auth").hidden = false;
    el("enter").disabled = el("sso").disabled = false;
  }
}
async function logout(all) {
  if (all && !confirm(t("Завершить все сеансы Caelo на роутере?", "Sign out of Caelo on every device?")))
    return;
  if (lan) {
    try {
      const res = await authRequest(all ? "logout-all" : "logout");
      if (!res.ok && res.status !== 401) throw Error();
    } catch {
      notice(t("Не удалось выйти. Проверьте соединение.", "Could not sign out. Check your connection."));
      return;
    }
  }
  location.reload();
}
el("auth").onsubmit = (e) => {
  e.preventDefault();
  if (lan) {
    void login("password");
    return;
  }
  code = el("token").value.trim();
  el("token").value = "";
  send("status");
};
click("leave", () => logout(false));
click("leaveOffline", () => logout(false));
click("retryGateway", () => send("status"));
click("startGateway", async () => {
  el("startGateway").disabled = true;
  try {
    const res = await authRequest("start");
    if (res.status === 401) {
      location.reload();
      return;
    }
    if (!res.ok && res.status !== 409) throw Error();
    await new Promise((resolve) => setTimeout(resolve, 1500));
    await send("status");
  } catch {
    notice("Не удалось запустить шлюз");
  } finally {
    el("startGateway").disabled = false;
  }
});
click("signoutAll", () => logout(true));
click("sso", () => login("sso"));
if (lan) {
  el("signoutAll").hidden = false;
  void login("session", true);
} else {
  el("auth").hidden = false;
  el("rememberLabel").hidden = el("sso").hidden = true;
  el("credentialLabel").dataset.en = "Panel code";
  text("credentialLabel", "Код панели");
  el("token").autocomplete = "off";
}
click("power", () => (last.choices.length ? send(last.wanted ? "off" : "on") : page("profiles")));
el("search").oninput = () => renderServers(last);
for (const id of ["health", "verify"]) click(id, () => send(last.wanted ? "health" : "probe", last.selected));
for (const [id, action] of [
  ["all", "probe-all"],
  ["stop", "cancel"],
  ["refresh", "refresh"],
  ["clear", "clear"],
  ["discard", "discard"],
  ["saveList", "list-save"],
  ["poll", "update-check"],
  ["upgrade", "update-install"],
])
  click(id, () => send(action));
for (const id of ["probe", "discover"]) click(id, () => send(id, last.selected));
click("forget", () => {
  if (confirm(t("Удалить все профили и настройки?", "Forget all profiles and settings?"))) send("forget");
});
click("add", () => send("add", el("url").value));
click("import", () => send("local", el("custom").value, el("customName").value));
click("save", () =>
  send(el("mode").value === "off" ? "off-routes" : el("mode").value, el("ranges").value, el("target").value)
);
for (const k of ["preview", "resolve"]) click(k, () => send(k, el("rule").value));
click("find", () => send("list-find", el("lookup").value));
for (const [btn, id] of [
  ["pick", "listFile"],
  ["choose", "localFile"],
  ["qrButton", "qr"],
]) {
  click(btn, () => el(id).click());
  el(id).onchange = async (e) => {
    const f = e.target.files[0];
    if (!f) return;
    e.target.value = "";
    if (f.size > 4194304) {
      notice(t("Файл больше 4 МиБ", "File over 4 MiB"));
      return;
    }
    if (id === "qr") {
      const reader = new FileReader();
      reader.onload = () => send("qr", String(reader.result).split(",")[1]);
      reader.readAsDataURL(f);
    } else if (id === "localFile") el("custom").value = await f.text();
    else send("preview", await f.text(), f.name.slice(0, 48));
  };
}
el("lists").onchange = (e) => {
  if (e.target.dataset.toggle !== undefined) send("list-toggle", e.target.dataset.toggle);
};
for (const k of ["enabled", "auto", "stable", "udp", "tcp"])
  el(k).onchange = () =>
    send(
      "mask",
      JSON.stringify({ ...last.mask, [k]: el(k).type === "checkbox" ? el(k).checked : el(k).value })
    );
for (const k of ["theme", "language"]) el(k).onchange = () => send(k, el(k).value);
for (const k of ["startup", "daily", "logging"])
  el(k).onchange = () => send(k === "logging" ? "log" : k, el(k).checked ? "on" : "off");
el("engine").onchange = () => send("engine", el("engine").value);
el("gwmtu").onchange = () => send("gateway-mtu", el("gwmtu").value);
el("automatic").onchange = () => send(el("automatic").checked ? "update-enable" : "update-disable");
setInterval(() => {
  if (last && !document.hidden) send("status");
}, 2000);
