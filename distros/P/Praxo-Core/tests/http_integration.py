from __future__ import annotations

import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time


REPO = Path(__file__).resolve().parents[3]
DRIVER = Path(__file__).resolve().parent / "http_integration.pl"
OUTER_TIMEOUT_SECONDS = 20.0


def find_perl() -> str:
    candidate = os.environ.get("PERL")
    if candidate:
        return candidate
    found = shutil.which("perl")
    if found:
        return found
    for fallback in (
        Path(r"D:\dev\msys64\usr\bin\perl.exe"),
        Path(r"C:\msys64\usr\bin\perl.exe"),
    ):
        if fallback.exists():
            return str(fallback)
    raise RuntimeError("perl executable not found; set PERL")


PERL = find_perl()


def json_bytes(value: dict) -> bytes:
    return json.dumps(value, separators=(",", ":")).encode("utf-8")


class QuietHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, _format, *_args):
        return

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length else b""
        self._handle("POST", body)

    def do_DELETE(self):
        self._handle("DELETE", b"")

    def _handle(self, method: str, body: bytes) -> None:
        self.server.requests.append({
            "method": method,
            "path": self.path,
            "headers": {key.lower(): value for key, value in self.headers.items()},
            "body": body,
        })
        path = self.path.split("?", 1)[0]
        if path.startswith("/target"):
            self._send(200, b"{}", "application/json")
            return
        if path.startswith("/redirect/"):
            target = f"http://127.0.0.1:{self.server.server_port}/target"
            self._send(302, b"", "text/plain", {"Location": target})
            return
        if path.startswith("/slow/"):
            time.sleep(1.0)
            self._send(200, b"{}", "application/json")
            return
        if not path.startswith("/ok/"):
            self._send(404, b"not found", "text/plain")
            return
        suffix = path[len("/ok"):]
        if suffix == "/chat/completions":
            payload = json.loads(body.decode("utf-8")) if body else {}
            if payload.get("stream") is True:
                sse = (
                    'data: {"choices":[{"delta":{"content":"he"}}]}\n\n'
                    'data: {"choices":[{"delta":{"content":"llo"}}]}\n\n'
                    'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
                    'data: [DONE]\n\n'
                )
                self._send(200, sse.encode("utf-8"), "text/event-stream")
                return
            self._send_json({
                "choices": [{
                    "message": {"content": "hello"},
                    "finish_reason": "stop",
                }],
                "usage": {"prompt_tokens": 3, "completion_tokens": 2},
            })
            return
        if suffix == "/v1/messages":
            payload = json.loads(body.decode("utf-8")) if body else {}
            if payload.get("stream") is True:
                events = [
                    {"type": "message_start",
                     "message": {"usage": {"input_tokens": 4}}},
                    {"type": "content_block_start", "index": 0,
                     "content_block": {"type": "text", "text": ""}},
                    {"type": "content_block_delta", "index": 0,
                     "delta": {"type": "text_delta", "text": "he"}},
                    {"type": "content_block_delta", "index": 0,
                     "delta": {"type": "text_delta", "text": "llo"}},
                    {"type": "message_delta",
                     "delta": {"stop_reason": "end_turn"},
                     "usage": {"output_tokens": 2}},
                    {"type": "message_stop"},
                ]
                sse = "\n\n".join(
                    "data: " + json.dumps(event, separators=(",", ":"))
                    for event in events
                ) + "\n\n"
                self._send(200, sse.encode("utf-8"), "text/event-stream")
                return
            self._send_json({
                "content": [{"type": "text", "text": "hello"}],
                "stop_reason": "end_turn",
                "usage": {"input_tokens": 3, "output_tokens": 2},
            })
            return
        if suffix == "/v1beta/models/test:generateContent":
            self._send_json({
                "candidates": [{
                    "content": {"parts": [{"text": "hello"}]},
                    "finishReason": "STOP",
                }],
                "usageMetadata": {
                    "promptTokenCount": 3,
                    "candidatesTokenCount": 2,
                },
            })
            return
        if suffix == "/v1beta/models/test:streamGenerateContent":
            sse = (
                'data: {"candidates":[{"content":{"parts":[{"text":"he"}]}}]}\n\n'
                'data: {"candidates":[{"content":{"parts":[{"text":"llo"}]},'
                '"finishReason":"STOP"}],"usageMetadata":'
                '{"promptTokenCount":4,"candidatesTokenCount":2}}\n\n'
            )
            self._send(200, sse.encode("utf-8"), "text/event-stream")
            return
        if suffix == "/events":
            self._send(201, b"", "application/json")
            return
        if suffix in ("/v1/traces", "/v1/metrics"):
            self._send(204, b"", "application/json")
            return
        if suffix == "/mcp":
            if method == "DELETE":
                self._send(200, b"", "application/json")
                return
            try:
                message = json.loads(body.decode("utf-8")) if body else {}
            except (UnicodeDecodeError, json.JSONDecodeError):
                message = {}
            rpc = message.get("method", "")
            if rpc == "notifications/initialized":
                self._send(202, b"", "application/json",
                           {"mcp-session-id": "sess-1"})
                return
            if rpc == "tools/list":
                result = {"tools": [{
                    "name": "echo",
                    "description": "Echo",
                    "inputSchema": {"type": "object"},
                }]}
            elif rpc == "tools/call":
                result = {"content": [{"type": "text", "text": "ok"}]}
            else:
                result = {
                    "protocolVersion": "2025-03-26",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "perl-fixture", "version": "1"},
                }
            response = {"jsonrpc": "2.0", "result": result}
            if "id" in message:
                response["id"] = message["id"]
            self._send(200, json_bytes(response), "application/json",
                       {"mcp-session-id": "sess-1"})
            return
        self._send(404, b"not found", "text/plain")

    def _send_json(self, value: dict) -> None:
        self._send(200, json_bytes(value), "application/json")

    def _send(self, status, body, content_type, headers=None):
        try:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            for key, value in (headers or {}).items():
                self.send_header(key, value)
            self.end_headers()
            if body:
                self.wfile.write(body)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            return


class FixtureServer(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address):
        super().__init__(address, QuietHandler)
        self.requests = []


def run_driver(base_url: str, scenario: str) -> tuple[subprocess.CompletedProcess[str], float]:
    env = os.environ.copy()
    for key in list(env):
        if key.lower() in (
            "http_proxy", "https_proxy", "all_proxy", "no_proxy",
            "ftp_proxy",
        ):
            env.pop(key, None)
    driver = DRIVER.relative_to(REPO).as_posix()
    start = time.monotonic()
    completed = subprocess.run(
        [PERL, driver, scenario, base_url],
        cwd=str(REPO),
        env=env,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=OUTER_TIMEOUT_SECONDS,
    )
    return completed, time.monotonic() - start


def require_success(base_url: str, scenario: str) -> tuple[float, int]:
    before = len(server.requests)
    completed, elapsed = run_driver(base_url, scenario)
    if completed.returncode != 0 or f"ok {scenario}" not in completed.stdout:
        raise AssertionError(
            f"{scenario} failed rc={completed.returncode} "
            f"stdout={completed.stdout!r} stderr={completed.stderr!r}"
        )
    return elapsed, len(server.requests) - before


def require_redirect_refusal(base_url: str, scenario: str, expected_requests: int) -> None:
    before = len(server.requests)
    completed, _ = run_driver(base_url, scenario)
    if completed.returncode != 0 or f"ok {scenario}" not in completed.stdout:
        raise AssertionError(
            f"{scenario} failed rc={completed.returncode} "
            f"stdout={completed.stdout!r} stderr={completed.stderr!r}"
        )
    received = server.requests[before:]
    if len(received) != expected_requests:
        raise AssertionError(
            f"{scenario} expected {expected_requests} requests, got {received}"
        )


def main() -> int:
    global server
    server = FixtureServer(("127.0.0.1", 0))
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        host, port = server.server_address
        base_url = f"http://{host}:{port}"

        elapsed, count = require_success(base_url, "provider_success")
        if count != 6:
            raise AssertionError(
                f"provider_success expected 6 requests, got {count}"
            )
        if elapsed >= OUTER_TIMEOUT_SECONDS:
            raise AssertionError(f"provider_success exceeded bound: {elapsed}")

        _, count = require_success(base_url, "event_success")
        if count != 3:
            raise AssertionError(f"event_success expected 3 requests, got {count}")

        _, count = require_success(base_url, "mcp_success")
        if count != 4:
            raise AssertionError(
                f"mcp_success expected 4 requests, got {count} "
                f"{[r['method'] + ' ' + r['path'] for r in server.requests[-5:]]}"
            )

        require_redirect_refusal(base_url, "providers_redirect", 3)
        require_redirect_refusal(base_url, "events_redirect", 3)
        require_redirect_refusal(base_url, "mcp_redirect", 1)

        for scenario in ("providers_timeout", "events_timeout", "mcp_timeout"):
            elapsed, count = require_success(base_url, scenario)
            if elapsed >= 8.0:
                raise AssertionError(f"{scenario} timeout not bounded: {elapsed}")

        if any(request["path"].startswith("/target") for request in server.requests):
            raise AssertionError("redirect target was called")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2.0)
    print("perl default HTTP loopback integration tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
