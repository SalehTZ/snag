"""Standard-library client for Snag's local automation API (desktop)."""
from __future__ import annotations

import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_PORT = 47654


class SnagError(Exception):
    pass


class SnagClient:
    def __init__(self, port: int | None = None, token: str | None = None,
                 host: str = "127.0.0.1", timeout: float = 30):
        self.host = host
        self.port = int(port or os.environ.get("SNAG_API_PORT", DEFAULT_PORT))
        self.token = token if token is not None else os.environ.get("SNAG_API_TOKEN", "")
        self.timeout = timeout

    def _request(self, method: str, path: str, body=None, auth: bool = True,
                 query: dict | None = None):
        if auth and not self.token:
            raise SnagError(
                "SNAG_API_TOKEN is not set. Copy the API token from "
                "Snag > Settings > Automation (CLI & MCP)."
            )
        url = f"http://{self.host}:{self.port}{path}"
        if query:
            clean = {k: v for k, v in query.items() if v is not None and str(v) != ""}
            if clean:
                url += "?" + urllib.parse.urlencode(clean)
        headers = {"Accept": "application/json"}
        data = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json"
        elif method == "POST":
            data = b""
        if auth:
            headers["x-snag-token"] = self.token
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as response:
                raw = response.read()
                return json.loads(raw.decode("utf-8")) if raw else {}
        except urllib.error.HTTPError as exc:
            raw = exc.read().decode("utf-8", "replace")
            try:
                payload = json.loads(raw)
                message = payload.get("error") or raw
            except Exception:
                message = raw or str(exc.reason)
            raise SnagError(f"Snag answered HTTP {exc.code}: {message}") from exc
        except urllib.error.URLError as exc:
            raise SnagError(
                f"Cannot reach Snag at {self.host}:{self.port} ({exc.reason}). "
                "Is Snag open and the automation API enabled?"
            ) from exc
        except TimeoutError as exc:
            raise SnagError(f"Snag at {self.host}:{self.port} timed out.") from exc

    def ping(self) -> dict:
        return self._request("GET", "/ping", auth=False)

    def list_downloads(self, status: str | None = None, query: str | None = None) -> dict:
        return self._request("GET", "/api/downloads",
                             query={"status": status, "q": query})

    def get_download(self, download_id: str) -> dict:
        path = "/api/downloads/" + urllib.parse.quote(download_id, safe="")
        return self._request("GET", path)["download"]

    def add_downloads(self, urls, mode=None, quality=None, audio_format=None,
                      connections=None, subtitles=None) -> dict:
        body = {"urls": list(urls)}
        if mode is not None:
            body["mode"] = mode
        if quality is not None:
            body["quality"] = quality
        if audio_format is not None:
            body["audioFormat"] = audio_format
        if connections is not None:
            body["connections"] = connections
        if subtitles is not None:
            body["subtitles"] = subtitles
        return self._request("POST", "/api/downloads", body=body)

    def control(self, download_id: str, action: str) -> dict:
        path = f"/api/downloads/{urllib.parse.quote(download_id, safe='')}/{action}"
        return self._request("POST", path)

    def control_all(self, action: str) -> dict:
        return self._request("POST", f"/api/actions/{action}")

    def wait_for(self, ids, timeout: float = 120.0, interval: float = 1.0) -> dict:
        wanted = list(ids)
        deadline = time.monotonic() + max(0.0, timeout)
        terminal = {"completed", "failed", "cancelled"}
        latest = {}
        while True:
            data = self.list_downloads()
            by_id = {d["id"]: d for d in data.get("downloads", [])}
            latest = {i: by_id.get(i) for i in wanted}
            if wanted and all(
                latest.get(i) and latest[i].get("status") in terminal
                for i in wanted
            ):
                break
            if time.monotonic() >= deadline:
                break
            time.sleep(interval)
        missing = [i for i in wanted if latest.get(i) is None]
        rows = [latest[i] for i in wanted if latest.get(i) is not None]
        done = bool(wanted) and not missing and all(
            r.get("status") in terminal for r in rows
        )
        succeeded = done and all(r.get("status") == "completed" for r in rows)
        return {
            "done": done,
            "succeeded": succeeded,
            "timed_out": not done,
            "missing": missing,
            "downloads": rows,
        }
