import asyncio
import base64
import stat
import json
import os
from pathlib import Path


class Plugin:
    def __init__(self):
        self._agent = None
        self._lock = asyncio.Lock()

    async def _start(self):
        if self._agent is None or self._agent.returncode is not None:
            self._agent = await asyncio.create_subprocess_exec(
                str(Path(os.environ.get("DECKY_PLUGIN_DIR") or Path(__file__).resolve().parent) / "bin" / "caelo-agent"),
                "-data", str(Path("/home/deck") / ".local" / "share" / "caelo-deck"),
                stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
                limit=1024 * 1024,
            )

    async def _main(self):
        async with self._lock:
            await self._start()

    async def _unload(self):
        # Decky выгружает модуль при остановке своего цикла событий. Ожидание
        # wait() в этом месте может пережить отведённые загрузчиком пять секунд.
        agent, self._agent = self._agent, None
        if agent is not None and agent.returncode is None:
            agent.stdin.close()
            try:
                agent.terminate()
            except ProcessLookupError:
                pass

    async def _stop(self):
        if self._agent is not None and self._agent.returncode is None:
            self._agent.stdin.close()
            await self._agent.wait()
        self._agent = None

    async def _uninstall(self):
        await self._unload()

    async def request(self, action: str, value: str, check: str):
        # Один запрос на строку. Ссылка не попадает в аргументы процесса и журнал.
        async with self._lock:
            try:
                if action in ("qr-file", "list-file", "config-file"):
                    path = Path(value).resolve()
                    kind, suffixes = {
                        "qr-file": ("qr", {".png", ".jpg", ".jpeg"}),
                        "list-file": ("preview", {".txt", ".json", ".csv"}),
                        "config-file": ("local", {".txt", ".json", ".conf"}),
                    }[action]
                    if (not path.is_relative_to("/home/deck/Downloads") or
                            path.suffix.lower() not in suffixes or
                            not stat.S_ISREG(path.stat().st_mode)):
                        return {"error": "Выберите файл из «Загрузок»"}
                    with path.open("rb") as f:
                        raw = f.read(4194305)
                    if len(raw) > 4194304:
                        return {"error": "Файл больше 4 МиБ"}
                    value = base64.b64encode(raw).decode() if kind == "qr" else raw.decode("utf-8-sig")
                    action = kind
                await self._start()
                data = json.dumps(dict(action=action, value=value, check=check), ensure_ascii=False)
                if len(data.encode()) > 7 * 1024 * 1024:
                    return {"error": "Слишком длинное значение"}
                agent = self._agent
                agent.stdin.write(data.encode() + b"\n")
                await agent.stdin.drain()
                return json.loads(await agent.stdout.readline())
            except (OSError, ValueError):
                await self._stop()
                return {"error": "Служба Caelo недоступна"}
            except asyncio.CancelledError:
                await self._stop()
                raise
