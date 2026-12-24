// Проверки панели работают с демонстрационными данными и без доступа к сети.
const assert = require("node:assert/strict");
const { chromium, webkit } = require("../packaging/decky/node_modules/playwright");
const { resolve } = require("node:path");
const { pathToFileURL } = require("node:url");

async function smoke(engine, width, height) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width, height }, locale: "ru-RU", offline: true });
    page.setDefaultTimeout(5000);
    const errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    page.on("request", (r) => {
      if (/^https?:/.test(r.url())) errors.push("Внешний запрос");
    });
    page.on("dialog", (dialog) => dialog.accept());
    await page.goto(pathToFileURL(resolve("core/build/checks/Caelo-Router.html")).href);
    await page.waitForSelector("#hero.up");
    const nav = (id) => page.click("nav [data-page=" + id + "]");
    const shot = (id) =>
      page.screenshot({ path: "core/build/checks/" + id + "-" + width + ".png", fullPage: true });
    const check = async (id) => {
      assert.equal(
        await page.evaluate(() => document.documentElement.scrollWidth > innerWidth),
        false,
        id + " " + width
      );
    };
    for (const id of [
      "home",
      "servers",
      "profiles",
      "routes",
      "devices",
      "mask",
      "diagnostics",
      "settings",
    ]) {
      await nav(id);
      await page.waitForSelector("#" + id);
      await check(id);
      if (["home", "devices", "servers", "settings"].includes(id)) await shot(id);
      if (id === "devices") {
        const rows = page.locator("#deviceList [role=switch]");
        assert.equal(await rows.count(), 3);
        assert.equal(await rows.first().isDisabled(), true);
        await rows.nth(1).click();
        await page.waitForSelector("#deviceList button[aria-checked=true]:enabled");
        assert.equal(await page.locator("#deviceList button[aria-checked=true]").count(), 2);
        await rows.nth(1).click();
        await page.waitForSelector("#deviceList button[aria-checked=true]:disabled");
      }
    }
    await nav("home");
    await page.click("#power");
    await page.waitForSelector("#hero:not(.up)");
    await nav("servers");
    const search = page.locator("#search");
    await search.fill("Франк");
    assert.equal(await page.locator("#serverList [data-speed]").count(), 1);
    await page.click("[data-speed=b]");
    await page.waitForSelector("#serverList [data-node=b] small:has-text('Мбит/с')");
    await check("speed");
    await page.click("#serverList [data-node=b]");
    await page.click("#power");
    await page.waitForSelector("#hero.up");
    assert.equal(await page.textContent("#server"), "Франкфурт");
    await nav("settings");
    await page.selectOption("#language", "en");
    await page.waitForSelector("html[lang=en]");
    await page.selectOption("#theme", "light");
    await page.waitForSelector("html.light");
    await nav("devices");
    await page.waitForSelector("#deviceList button[aria-checked=false]");
    await check("devices-light");
    await shot("light");
    assert.deepEqual(errors, []);
    console.log("Панель", width, "×", height, engine.name(), "проверена");
  } finally {
    await browser.close();
  }
}
(async () => {
  await smoke(chromium, 1380, 975);
  await smoke(webkit, 1024, 768);
  await smoke(webkit, 390, 844);
})().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
