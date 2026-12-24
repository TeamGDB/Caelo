import { DialogButton, DropdownItem, Focusable, TextField, ToggleField } from "@decky/ui";
import { callable, definePlugin, openFilePicker, FileSelectionType } from "@decky/api";
import { useState, useEffect, useRef, ReactNode } from "react";
import {
  FiPower,
  FiPlay,
  FiArrowLeft,
  FiGlobe,
  FiChevronRight,
  FiSettings,
  FiLayers,
  FiSliders,
  FiActivity,
  FiCheck,
  FiRefreshCw,
  FiPlus,
  FiShield,
  FiFile,
  FiCamera,
  FiDownload,
  FiArrowDownLeft,
  FiArrowUpRight,
  FiWifi,
  FiMoon,
  FiTrash2,
  FiSearch,
  FiZap,
  FiInfo,
} from "react-icons/fi";
import art from "caelo-art";

type Choice = {
  id: string;
  name: string;
  kind: string;
  country?: string;
  description?: string;
  probe?: number;
  mbps?: number;
  pending?: boolean;
  profile?: string;
  local?: boolean;
};
type Page =
  | "home"
  | "settings"
  | "servers"
  | "games"
  | "sources"
  | "routes"
  | "routeDetails"
  | "lists"
  | "mask"
  | "checks"
  | "updates"
  | "appearance"
  | "config";
type State = {
  games?: number[];
  runningGames?: number[];
  gameConnected?: boolean;
  updates: {
    enabled: boolean;
    online: boolean;
    busy: boolean;
    version: string;
    note: string;
    available: string;
  };
  up: boolean;
  wanted: boolean;
  autoStart: boolean;
  ping: number;
  active: string;
  choices: Choice[];
  selected: string;
  routes: string;
  check: string;
  message: string;
  error?: string;
  since: number;
  verified: number;
  traffic: { down: number; up: number; rx: number; tx: number };
  mode: string;
  lists?: { name: string; enabled: boolean; remote: boolean; count: number }[];
  daily: boolean;
  sources?: string[];
  theme: string;
  language: string;
  core: string;
  protocol: string;
  activeId: string;
  mask: { enabled: boolean; auto: boolean; stable: boolean; udp: string; tcp: string };
  profiles: { id: string; ru: string; en: string; tcp: boolean }[];
  logging: boolean;
  events?: string[];
  trial: string;
  running: boolean;
  preview?: string[];
  previewCount: number;
};
const request = callable<[string, string, string], State>("request");
const names: Record<Page, [string, string]> = {
  home: ["Главная", "Home"],
  settings: ["Настройки", "Settings"],
  servers: ["Серверы", "Servers"],
  games: ["Игры", "Games"],
  sources: ["Подписки", "Subscriptions"],
  routes: ["Маршруты", "Routing"],
  routeDetails: ["Адреса и проверка", "Addresses and check"],
  lists: ["Списки адресов", "Address lists"],
  mask: ["Маскировка", "Masking"],
  checks: ["Диагностика", "Diagnostics"],
  updates: ["Обновления", "Updates"],
  appearance: ["Оформление", "Appearance"],
  config: ["Мои конфигурации", "My configurations"],
};
function elapsed(s: number) {
  const n = Math.max(0, Math.floor(Date.now() / 1000) - s);
  return [Math.floor(n / 3600), Math.floor(n / 60) % 60, n % 60]
    .map((i) => String(i).padStart(2, "0"))
    .join(":");
}
function flag(code?: string) {
  return code && /^[A-Z]{2}$/.test(code)
    ? String.fromCodePoint(...[...code].map((c) => 127397 + c.charCodeAt(0)))
    : null;
}
function gameName(id: number) {
  try {
    return window.appStore?.GetAppOverviewByAppID?.(id)?.display_name || "AppID " + id;
  } catch {
    return "AppID " + id;
  }
}
function Panel() {
  const [s, setState] = useState<State>();
  const [page, setPage] = useState<Page>("home");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [url, setUrl] = useState("");
  const [routes, setRoutes] = useState("");
  const [check, setCheck] = useState("");
  const routeOrigin = useRef<Page>("home");
  const [name, setName] = useState("");
  const [confirm, ask] = useState("");
  const [filter, search] = useState("");
  const init = useRef(false),
    working = useRef(false),
    epoch = useRef(0);
  const english = s?.language === "en" || (s?.language === "system" && !navigator.language.startsWith("ru"));
  const t = (ru: string, en: string) => (english ? en : ru);
  const title = (k: Page) => names[k][english ? 1 : 0];
  const ms = t(" мс", " ms");
  const rate = (v: number) =>
    v >= 1048576 ? (v / 1048576).toFixed(1) + t(" МБ", " MB") : Math.round(v / 1024) + t(" КБ", " KB");
  function go(p: Page) {
    if (p === "routes" && (page === "settings" || page === "home")) routeOrigin.current = page;
    if (p === "routeDetails" && s) {
      setRoutes(s.routes);
      setCheck(s.check);
    }
    if (p === "games") void send("games-scan");
    setPage(p);
    setNotice("");
    ask("");
    setUrl("");
    setName("");
    search("");
  }
  function back() {
    go(
      page === "lists" || page === "routeDetails"
        ? "routes"
        : page === "routes"
        ? routeOrigin.current
        : page === "home" || page === "settings" || page === "servers"
        ? "home"
        : "settings"
    );
  }
  async function send(action: string, value = "", target = "") {
    const poll = action === "status";
    if (working.current) return;
    if (!poll) {
      working.current = true;
      setBusy(true);
      setNotice("");
    }
    const seq = ++epoch.current;
    try {
      const next = await request(action, value, target);
      if (seq !== epoch.current) return;
      if (next.error) setNotice(next.error);
      if (!next.choices) return;
      if (!init.current || action === "forget") {
        setRoutes(next.routes);
        setCheck(next.check);
        init.current = true;
      }
      setState(next);
      if (!next.error && !poll) {
        if (action === "refresh") setNotice(t("Список обновлён", "List updated"));
        if (["add", "qr-file", "local", "config-file", "select"].includes(action)) go("home");
        else if (["direct", "only", "off-routes"].includes(action)) {
          if (page === "routeDetails") go("routes");
        } else if (["list-save", "rename", "game-add", "game-remove"].includes(action)) {
          setUrl("");
          setName("");
          setNotice(t("Сохранено", "Saved"));
        }
        ask("");
      }
    } catch {
      if (seq === epoch.current) setNotice(t("Нет связи с Caelo", "Cannot reach Caelo"));
    } finally {
      if (!poll) {
        working.current = false;
        setBusy(false);
      }
    }
  }
  useEffect(() => {
    let pending = false;
    async function poll() {
      if (pending) return;
      pending = true;
      try {
        await send("status");
      } finally {
        pending = false;
      }
    }
    void poll();
    const timer = setInterval(poll, 2000);
    return () => {
      clearInterval(timer);
      epoch.current++;
    };
  }, []);
  async function pick(kind: string, ext: string[]) {
    try {
      const file = await openFilePicker(
        FileSelectionType.FILE,
        "/home/deck/Downloads",
        true,
        false,
        undefined,
        ext
      );
      if (file?.realpath || file?.path) await send(kind, file.realpath || file.path, name);
    } catch {
      setNotice(t("Выберите файл из «Загрузок»", "Select a file from Downloads"));
    }
  }
  const canEdit = !busy && !s?.wanted && !s?.running;
  const selected = s?.choices.find((n) => n.id === (s.activeId || s.selected));
  const auto = t("Автоматически", "Automatic");
  const metric = (icon: ReactNode, label: string, value: string) => (
    <div>
      <small>
        {icon} {label}
      </small>
      {value}
    </div>
  );
  const row = (
    icon: ReactNode,
    text: string,
    sub: string,
    click: () => void,
    disabled = false,
    end: ReactNode = <FiChevronRight />
  ) => (
    <DialogButton className="cl-btn" disabled={disabled} onClick={click}>
      <span className="cl-row">
        <span className="cl-icon">{icon}</span>
        <span className="cl-body">
          {text}
          {sub && <small>{sub}</small>}
        </span>
        <span className="cl-arrow">{end}</span>
      </span>
    </DialogButton>
  );
  const primary = (text: string, fn: () => void, disabled = false) => (
    <DialogButton className="cl-btn cl-primary" disabled={disabled || busy} onClick={fn}>
      <span>{text}</span>
    </DialogButton>
  );
  const field = (label: string, value: string, set: (v: string) => void, secret = false) => (
    <TextField
      label={label}
      bIsPassword={secret}
      value={value}
      disabled={busy}
      onChange={(e) => set(e.target.value)}
    />
  );
  const toggle = (label: string, on: boolean, fn: (v: boolean) => void, disabled = false) => (
    <ToggleField label={label} checked={!!on} disabled={disabled || busy} onChange={fn} />
  );
  const dropdown = (
    label: string,
    value: string,
    values: string[][],
    change: (v: string) => void,
    disabled = false
  ) => (
    <DropdownItem
      label={label}
      selectedOption={value}
      disabled={disabled || busy}
      rgOptions={values.map(([data, label]) => ({ data, label }))}
      onChange={(o) => change(o.data)}
    />
  );
  const remove = (label: string, action: string, id: string) =>
    row(
      <FiTrash2 />,
      confirm === action + id ? t("Подтвердить удаление", "Confirm removal") : label,
      "",
      () => (confirm === action + id ? send(action, id) : ask(action + id)),
      !canEdit
    );
  const note = (text: string) => <div className="cl-note">{text}</div>;
  const group = (text: string) => <div className="cl-label">{text}</div>;
  const modes = [
    ["off", t("Весь трафик", "All traffic")],
    ["only", t("Только список через VPN", "Only listed via VPN")],
    ["direct", t("Список напрямую", "Bypass listed")],
  ];
  const nav = (p: Page, icon: ReactNode, sub = "") => row(icon, title(p), sub, () => go(p));
  const stop = s?.running ? primary(t("Остановить проверку", "Stop test"), () => send("cancel")) : null;
  const locked = s?.wanted
    ? note(t("Отключите VPN, чтобы изменить параметры.", "Disconnect to edit."))
    : null;
  const mask = (patch: Partial<State["mask"]>) => send("mask", JSON.stringify({ ...s!.mask, ...patch }));
  const chooseProfile = (tcp: boolean) => {
    const items = s!.profiles.filter((p) => p.tcp === tcp).map((p) => [p.id, t(p.ru, p.en)]);
    return dropdown(
      tcp ? "TCP · VLESS" : "UDP · AmneziaWG",
      tcp ? s!.mask.tcp : s!.mask.udp,
      [["baseline", t("Без маскировки", "Unmodified")], ...items],
      (value) => mask(tcp ? { tcp: value } : { udp: value }),
      !canEdit
    );
  };
  function body(v: State) {
    const u = v.updates;
    const connected = v.up,
      empty = !v.choices.length;
    const modeName = modes.find((m) => m[0] === v.mode)?.[1] || "";
    switch (page) {
      case "home":
        return (
          <>
            <div
              className={"cl-hero" + (connected ? " cl-up" : "")}
              style={{ backgroundImage: "url(" + art.sky + ")" }}
            >
              <DialogButton
                className="cl-btn"
                disabled={busy || v.running}
                onClick={() => (empty ? go("sources") : send(v.wanted ? "off" : "on"))}
                onOKActionDescription={
                  empty
                    ? title("sources")
                    : v.wanted
                    ? t("Отключить", "Disconnect")
                    : t("Включить", "Connect")
                }
              >
                {empty ? <FiPlus size={42} /> : <FiPower size={40} />}
              </DialogButton>
              <b>
                {busy
                  ? t("Подождите…", "Working…")
                  : empty
                  ? t("Добавить подписку", "Add subscription")
                  : connected
                  ? t("Подключено", "Connected")
                  : v.wanted
                  ? t("Подключение…", "Connecting…")
                  : t("Подключить", "Connect")}
              </b>
              <small>
                {v.message ||
                  (connected
                    ? elapsed(v.since) + "  ·  " + v.protocol
                    : empty
                    ? t("По ссылке или QR-коду", "Use a link or QR code")
                    : modeName)}
              </small>
            </div>
            {!empty && (
              <>
                <div className="cl-stats">
                  {metric(
                    <FiArrowDownLeft />,
                    t("Приём", "Down"),
                    connected ? rate(v.traffic.down) + t("/с", "/s") : "—"
                  )}
                  {metric(
                    <FiArrowUpRight />,
                    t("Отдача", "Up"),
                    connected ? rate(v.traffic.up) + t("/с", "/s") : "—"
                  )}
                  {metric(<FiWifi />, t("Пинг", "Ping"), v.ping ? v.ping + ms : "—")}
                </div>
                {row(
                  flag(selected?.country) || <FiGlobe />,
                  v.active || selected?.name || auto,
                  selected?.kind || title("servers"),
                  () => go("servers")
                )}
              </>
            )}
            {empty ? nav("config", <FiFile />) : nav("routes", <FiLayers />, modeName)}
            {nav("settings", <FiSettings />)}
            {v.running && note(v.trial)}
            {stop}
          </>
        );
      case "servers":
        return (
          <>
            {locked}
            {row(<FiZap />, auto, "", () => send("select"), !canEdit, !v.selected ? <FiCheck /> : null)}
            {v.choices.length > 5 && field(t("Поиск", "Search"), filter, search)}
            {v.choices
              .filter((n) => (n.name + " " + n.kind).toLowerCase().includes(filter.toLowerCase()))
              .map((n) => (
                <div key={n.id}>
                  {row(
                    flag(n.country) || <FiGlobe />,
                    n.name,
                    n.kind +
                      (n.description ? " · " + n.description : "") +
                      (n.mbps ? " · " + n.mbps.toFixed(1) + t(" Мбит/с", " Mbps") : ""),
                    () => send("select", n.id),
                    !canEdit,
                    <>
                      {n.probe ? (n.probe > 0 ? n.probe + ms : "—") : ""} {n.id === v.selected && <FiCheck />}
                    </>
                  )}
                </div>
              ))}
            {note(v.trial)}
            {stop ||
              primary(t("Проверить все серверы", "Test all servers"), () => send("probe-all"), !canEdit)}
          </>
        );
      case "settings":
        return (
          <>
            {nav("sources", <FiGlobe />, v.sources?.length ? String(v.sources.length) : "")}
            {nav("config", <FiFile />)}
            {nav(
              "mask",
              <FiShield />,
              v.mask.enabled ? (v.mask.auto ? auto : t("Включена", "On")) : t("Выключена", "Off")
            )}
            {nav("routes", <FiLayers />, modeName)}
            {nav("games", <FiPlay />, v.games?.length ? String(v.games.length) : "")}
            {nav("appearance", <FiMoon />)}
            {nav("updates", <FiDownload />, u.version)}
            {nav("checks", <FiActivity />)}
            {toggle(
              t("Подключаться при запуске", "Connect at startup"),
              v.autoStart,
              (on) => send("startup", on ? "on" : "off"),
              empty
            )}
          </>
        );
      case "games": {
        const games = v.games || [];
        const running = v.runningGames || [];
        return (
          <>
            {note(
              t(
                "Caelo включит VPN для всей консоли при запуске выбранной игры. После выхода отключится только автоматическое подключение.",
                "Caelo connects the whole device when a selected game starts. Only automatic connections stop when you quit."
              )
            )}
            {v.gameConnected && note(t("Подключено для игры", "Connected for a game"))}
            {games.map((id) => (
              <div key={id}>
                {row(
                  <FiCheck />,
                  gameName(id),
                  confirm === "remove" + id
                    ? t("Ещё раз для удаления", "Press again to remove")
                    : t("Убрать из списка", "Remove from list"),
                  () => (confirm === "remove" + id ? send("game-remove", String(id)) : ask("remove" + id)),
                  busy,
                  <FiTrash2 />
                )}
              </div>
            ))}
            {running
              .filter((id) => !games.includes(id))
              .map((id) => (
                <div key={id}>
                  {row(
                    <FiPlay />,
                    gameName(id),
                    t("Добавить запущенную игру", "Add running game"),
                    () => send("game-add", String(id)),
                    busy || empty,
                    <FiPlus />
                  )}
                </div>
              ))}
            {row(
              <FiRefreshCw />,
              t("Найти запущенные игры", "Find running games"),
              "",
              () => send("games-scan"),
              busy
            )}
            {field(t("Или укажите AppID", "Or enter an AppID"), name, setName)}
            {primary(
              t("Добавить игру", "Add game"),
              () => send("game-add", name.trim()),
              empty || !/^[0-9]{1,10}$/.test(name.trim())
            )}
          </>
        );
      }
      case "sources":
        return (
          <>
            {locked}
            {field(t("Ссылка подписки", "Subscription link"), url, setUrl, true)}
            {primary(
              t("Добавить подписку", "Add subscription"),
              () => send("add", url),
              !canEdit || !url.trim()
            )}
            {row(
              <FiCamera />,
              t("Открыть QR-код", "Import QR"),
              "PNG · JPG",
              () => pick("qr-file", ["jpg", "png", "jpeg"]),
              !canEdit
            )}
            {v.sources?.map((host, i) => (
              <div key={i}>{remove(host, "remove-source", String(i))}</div>
            ))}
            {!!v.sources?.length &&
              row(<FiRefreshCw />, t("Обновить список", "Refresh"), "", () => send("refresh"), busy)}
            {v.choices.length > 0 && remove(t("Забыть все данные", "Forget all data"), "forget", "")}
          </>
        );
      case "config":
        return (
          <>
            {locked}
            {field(t("Название", "Name"), name, setName)}
            {field(t("Ссылка VLESS или конфигурация", "VLESS URI or configuration"), url, setUrl, true)}
            {primary(t("Добавить", "Add"), () => send("local", url, name), !canEdit || !url)}
            {row(
              <FiFile />,
              t("Открыть из загрузок", "Open from Downloads"),
              ".conf · .json · .txt",
              () => pick("config-file", ["conf", "json", "txt"]),
              !canEdit
            )}
            {v.choices
              .filter((n) => n.local)
              .map((n) => (
                <div key={n.id}>
                  {row(
                    <FiFile />,
                    n.name,
                    t("Переименовать", "Rename"),
                    () => send("rename", n.id, name),
                    !name || !canEdit
                  )}
                  {remove(t("Удалить", "Remove"), "delete", n.id)}
                </div>
              ))}
          </>
        );
      case "routes": {
        const lists = v.lists?.filter((l) => l.enabled) || [];
        const count = lists.reduce((sum, l) => sum + l.count, 0);
        const summaries = [
          t("Все адреса через VPN", "Everything through VPN"),
          t("Остальное напрямую", "Everything else goes direct"),
          t("Остальное через VPN", "Everything else through VPN"),
        ];
        return (
          <>
            {locked}
            {group(t("Режим", "Mode"))}
            {/* Галочка отражает только подтверждённое службой значение.
                Модальное меню Steam может закрыть панель вместе с выбором. */}
            {modes.map(([id, label], i) => (
              <div key={id} data-mode={id} data-active={v.mode === id}>
                {row(
                  [<FiGlobe />, <FiShield />, <FiLayers />][i],
                  label,
                  summaries[i],
                  () => send(id === "off" ? "off-routes" : id, v.routes, v.check),
                  v.wanted || v.running,
                  v.mode === id ? <FiCheck /> : null
                )}
              </div>
            ))}
            {nav(
              "lists",
              <FiLayers />,
              count
                ? t("Сетей в активных списках: ", "Networks in enabled lists: ") + count
                : t("Добавить или включить список", "Add or enable a list")
            )}
            {nav("routeDetails", <FiSliders />)}
          </>
        );
      }
      case "routeDetails":
        return (
          <>
            {locked}
            {field(
              t("Адреса IPv4 или сети через запятую", "IPv4 and CIDRs separated by commas"),
              routes,
              setRoutes
            )}
            {field(t("Проверка сервиса · IPv4:порт", "Check service · IPv4:port"), check, setCheck)}
            {note(
              t(
                "Оба поля необязательны. Для частной сети можно указать адрес игрового сервера.",
                "Both fields are optional. For a private network you can specify the game server address."
              )
            )}
            {primary(
              t("Сохранить маршруты", "Save routes"),
              () => send(v.mode === "off" ? "off-routes" : v.mode, routes, check),
              !canEdit
            )}
          </>
        );
      case "lists":
        return (
          <>
            {locked}
            {field(t("HTTPS, домен или список адресов", "HTTPS, domain or addresses"), url, setUrl)}
            {row(
              <FiSearch />,
              t("Предпросмотр", "Preview"),
              "",
              () => send("preview", url),
              !canEdit || !url
            )}
            {row(
              <FiGlobe />,
              t("Получить IP домена", "Resolve domain"),
              "",
              () => send("resolve", url),
              !canEdit || !url
            )}
            {row(
              <FiFile />,
              t("Список из загрузок", "List from Downloads"),
              "",
              () => pick("list-file", ["json", "txt", "csv"]),
              !canEdit
            )}
            {v.previewCount > 0 && (
              <>
                {note(v.preview?.join(", ") + " · " + v.previewCount)}
                {field(t("Проверить IP", "Find IP"), filter, search)}
                {row(
                  <FiSearch />,
                  t("Найти адрес", "Search"),
                  v.trial,
                  () => send("list-find", filter),
                  !filter
                )}
                {primary(t("Добавить список", "Add list"), () => send("list-save"), !canEdit)}
                {row(<FiArrowLeft />, t("Отменить", "Cancel"), "", () => send("discard"))}
              </>
            )}
            {v.lists?.map((l, i) => (
              <div key={i}>
                {toggle(l.name + " · " + l.count, l.enabled, () => send("list-toggle", String(i)), !canEdit)}
                {row(
                  <FiSearch />,
                  t("Посмотреть", "Inspect"),
                  "",
                  () => send("list-open", String(i)),
                  !canEdit
                )}
                {l.remote &&
                  row(
                    <FiRefreshCw />,
                    t("Обновить", "Refresh"),
                    "",
                    () => send("list-refresh", String(i)),
                    !canEdit
                  )}
                {remove(t("Удалить список", "Delete list"), "list-delete", String(i))}
              </div>
            ))}
            {toggle(t("Обновлять раз в сутки", "Update daily"), v.daily, (on) =>
              send("daily", on ? "on" : "off")
            )}
          </>
        );
      case "mask":
        return (
          <>
            {locked}
            {toggle(t("Маскировка", "Masking"), v.mask.enabled, (on) => mask({ enabled: on }), !canEdit)}
            {v.mask.enabled && (
              <>
                {toggle(t("Автоподбор", "Auto-select"), v.mask.auto, (on) => mask({ auto: on }), !canEdit)}
                {toggle(
                  t("Длительная проверка", "Extended test"),
                  v.mask.stable,
                  (on) => mask({ stable: on }),
                  !canEdit
                )}
                {chooseProfile(false)}
                {chooseProfile(true)}
              </>
            )}
            {nav("servers", <FiGlobe />, selected?.name || auto)}
            {selected?.profile && note(t("Профиль", "Profile") + " · " + selected.profile)}
            {note(v.trial)}
            {stop || (
              <>
                {primary(
                  t("Проверить профиль", "Test profile"),
                  () => send("probe", v.selected),
                  !canEdit || !v.selected
                )}
                {row(
                  <FiSliders />,
                  t("Подобрать профиль", "Find profile"),
                  "",
                  () => send("discover", v.selected),
                  !canEdit || !v.selected
                )}
              </>
            )}
          </>
        );
      case "updates":
        return (
          <>
            {group("Caelo " + u.version)}
            {toggle(
              t("Автообновление", "Automatic updates"),
              u.enabled,
              (on) => send(on ? "update-enable" : "update-disable"),
              !u.online || u.busy
            )}
            {note(
              u.note ||
                t(
                  "Установка после выхода из игры и отключения VPN.",
                  "Updates wait for VPN and games to stop."
                )
            )}
            {primary(
              t("Проверить обновления", "Check for updates"),
              () => send("update-check"),
              !u.online || u.busy
            )}
            {!!u.available &&
              primary(
                t("Установить ", "Install ") + u.available,
                () => send("update-install"),
                !canEdit || u.busy
              )}
          </>
        );
      case "checks":
        return (
          <>
            {note(
              v.verified
                ? t("Проверено ", "Checked ") + new Date(v.verified * 1000).toLocaleTimeString()
                : t("Трафик не проверен", "Traffic unverified")
            )}
            {note("↓ " + rate(v.traffic.rx) + "   ↑ " + rate(v.traffic.tx))}
            {primary(
              t("Проверить соединение", "Check connection"),
              () => send(v.wanted ? "health" : "probe", v.selected),
              empty || v.running
            )}
            {selected &&
              !selected.pending &&
              (!v.wanted || (v.up && v.mode === "off")) &&
              row(
                <FiDownload />,
                t("Скорость загрузки", "Download speed"),
                (selected.mbps ? selected.mbps.toFixed(1) + t(" Мбит/с", " Mbps") + " · " : "") +
                  selected.name,
                () =>
                  confirm === "speed" + selected.id ? send("speed", selected.id) : ask("speed" + selected.id),
                v.running || busy
              )}
            {selected &&
              confirm === "speed" + selected.id &&
              note(t("Нажмите ещё раз, чтобы загрузить 10 МиБ.", "Press again to download 10 MiB."))}
            {note(v.trial)}
            {stop}
            {toggle(t("Журнал событий", "Event log"), v.logging, (on) => send("log", on ? "on" : "off"))}
            {v.logging && (
              <>
                <div className="cl-log">{v.events?.join("\n")}</div>
                {row(<FiTrash2 />, t("Очистить", "Clear"), "", () => send("clear"))}
              </>
            )}
            <div className="cl-path">
              <FiInfo /> Caelo {v.core} · GPL-3.0
            </div>
          </>
        );
      case "appearance":
        return (
          <>
            {dropdown(
              t("Тема", "Theme"),
              v.theme || "dark",
              [
                ["system", t("Системная", "System")],
                ["dark", t("Тёмная", "Dark")],
                ["light", t("Светлая", "Light")],
              ],
              (x) => send("theme", x)
            )}
            {dropdown(
              t("Язык", "Language"),
              v.language || "ru",
              [
                ["system", t("Системный", "System")],
                ["ru", "Русский"],
                ["en", "English"],
              ],
              (x) => send("language", x)
            )}
          </>
        );
    }
  }
  return (
    <Focusable
      className="cld-ui"
      data-theme={
        s?.theme === "system"
          ? matchMedia("(prefers-color-scheme: light)").matches
            ? "light"
            : "dark"
          : s?.theme
      }
      flow-children="vertical"
      onCancel={(event) => {
        if (page !== "home") {
          event.stopPropagation();
          back();
        }
      }}
    >
      <style>{art.css}</style>
      {page !== "home" && row(<FiArrowLeft />, title(page), "", back, false, null)}
      {notice && (
        <div className="cl-note cl-warning" role="alert">
          {notice}
        </div>
      )}
      {s ? body(s) : note(t("Загрузка…", "Loading…"))}
    </Focusable>
  );
}
export default definePlugin(() => {
  void request("update-ready", "", "").catch(() => {});
  return {
    name: "Caelo",
    titleView: <div>Caelo</div>,
    content: <Panel />,
    // Decky сам задаёт цвет и размер значка при переключении фокуса.
    icon: (
      <svg width="1em" height="1em" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
        <path
          fillRule="evenodd"
          d="M6.3 20a5.8 5.8 0 0 1-1.6-11.4 7.6 7.6 0 0 1 14.6 1A5.25 5.25 0 0 1 18.2 20H6.3Z
             M3.6 15.9c1.6-5.7 5.7-6.7 9.3-3.1 2.8 2.8 4.7 2.9 7.6-.4-1.5 5.9-6 6.7-9.6 3.1-2.6-2.6-4.7-2.7-7.3.4Z"
        />
      </svg>
    ),
    onDismount() {},
  };
});
