import decky from "@decky/rollup";
import { readFileSync } from "node:fs";

// Decky загружает пакет с type=module через import() и вызывает default.
const config = decky({});
config.output = { ...config.output, format: "es", sourcemap: false };
config.plugins.unshift({
  name: "caelo-art",
  resolveId(id) {
    return id === "caelo-art" ? "\0caelo-art" : null;
  },
  load(id) {
    if (id !== "\0caelo-art") return;
    const url = (path, type) => "data:image/" + type + ";base64," + readFileSync(path).toString("base64");
    return (
      "export default " +
      JSON.stringify({
        sky: url("../../core/internal/routerui/sky.svg", "svg+xml"),
        css: readFileSync("src/style.css", "utf8"),
      })
    );
  },
});
export default config;
