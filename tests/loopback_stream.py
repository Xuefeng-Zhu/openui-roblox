"""Run the default Roblox server path over HTTP against the shipped relay."""
import json
import os
from pathlib import Path
import subprocess
import sys
from threading import Event, Thread
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from stream_relay import Relay


class Upstream(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.server.release.set()
        self.send_response(204)
        self.end_headers()

    def do_POST(self):
        assert self.path == "/v1/chat/completions"
        assert self.headers["Authorization"] == "Bearer loopback-key"
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert payload["stream"] is True
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()

        def event(text, reason=None):
            payload = {"choices": [{"index": 0, "delta": {"content": text}, "finish_reason": reason}]}
            return ("data: " + json.dumps(payload, ensure_ascii=False) + "\n\n").encode()

        self.wfile.write(event('root = Stack([first, second])\nfirst = TextContent("Online ω")\n'))
        self.wfile.flush()
        if self.server.release.wait(7):
            self.wfile.write(event('second = TextContent("Ready")', "stop") + b"data: [DONE]\n\n")


if __name__ == "__main__":
    os.environ["no_proxy"] = "127.0.0.1"
    with ThreadingHTTPServer(("127.0.0.1", 0), Upstream) as upstream:
        upstream.release = Event()
        upstream_url = f"http://127.0.0.1:{upstream.server_port}"
        with Relay(("127.0.0.1", 0), upstream_url + "/v1", "loopback-key", "loopback-token") as relay:
            servers = (upstream, relay)
            for server in servers:
                Thread(target=server.serve_forever, daemon=True).start()
            try:
                subprocess.run(
                    ["lune", "run", "tests/loopback_stream"],
                    check=True,
                    timeout=15,
                    env={
                        **os.environ,
                        "OPENUI_TEST_RELAY": f"http://127.0.0.1:{relay.server_port}",
                        "OPENUI_TEST_RELEASE": upstream_url + "/release",
                    },
                )
            finally:
                for server in servers:
                    server.shutdown()
