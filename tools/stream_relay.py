"""Bounded Chat Completions SSE bridge for OpenUI's incremental mode."""
import codecs
import hmac
import json
import os
import re
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from http.client import HTTPException
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

MAX_INPUT = 256 * 1024
MAX_OUTPUT = 2 * 1024 * 1024
MAX_ACTIVE = 16
LIFETIME = 120
STREAM_PATH = re.compile(r"/streams/([0-9a-f]{32})")


class NoRedirects(HTTPRedirectHandler):
    # Never send the provider key to a redirect target.
    def redirect_request(self, *args, **kwargs):
        return None


class Stream:
    def __init__(self):
        self.condition = threading.Condition()
        self.expiry = time.monotonic() + LIFETIME
        self.chunks = []
        self.done = False
        self.cancelled = False
        self.error = None

    def append(self, chunk):
        with self.condition:
            if self.cancelled:
                return False
            if len(self.chunks) >= 4096:
                self.error = "response_too_large"
                return False
            self.chunks.append(chunk)
            self.condition.notify_all()
            return True

    def finish(self, error=None):
        with self.condition:
            self.error = self.error or error
            self.done = True
            self.condition.notify_all()

    def cancel(self):
        with self.condition:
            self.cancelled = True
            self.condition.notify_all()

    def poll(self, offset):
        with self.condition:
            if offset > len(self.chunks):
                return None
            self.condition.wait_for(
                lambda: len(self.chunks) > offset or self.done or self.cancelled, 8
            )
            chunks = self.chunks[offset : offset + 32]
            cursor = offset + len(chunks)
            ended = self.done and cursor == len(self.chunks)
            return {
                "chunks": chunks,
                "next": cursor,
                "done": ended or self.cancelled,
                "error": self.error if ended else None,
            }


class Relay(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, upstream, api_key, token):
        super().__init__(address, Handler)
        self.upstream = upstream.rstrip("/")
        if not self.upstream.endswith("/chat/completions"):
            self.upstream += "/chat/completions"
        self.api_key = api_key
        self.token = token
        self.streams = {}
        self.active = 0
        self.lock = threading.Lock()

    def start_stream(self, payload):
        with self.lock:
            now = time.monotonic()
            for key, old in list(self.streams.items()):
                if now >= old.expiry:
                    old.cancel()
                    del self.streams[key]
            if self.active >= MAX_ACTIVE or len(self.streams) >= MAX_ACTIVE * 2:
                return None
            stream_id = uuid.uuid4().hex
            stream = Stream()
            self.streams[stream_id] = stream
            self.active += 1
        threading.Thread(target=self.pull, args=(stream, payload), daemon=True).start()
        return stream_id

    def pull(self, stream, payload):
        headers = {
            "Authorization": "Bearer " + self.api_key,
            "Accept": "text/event-stream",
            "Accept-Encoding": "identity",
            "Content-Type": "application/json",
        }
        request = Request(self.upstream, data=json.dumps(payload).encode(), headers=headers)
        try:
            with build_opener(NoRedirects()).open(request, timeout=20) as response:
                decoder = codecs.getincrementaldecoder("utf-8")()
                total = 0
                # read() can wait to fill the entire buffer. read1() yields available bytes.
                while raw := response.read1(2048):
                    total += len(raw)
                    if total > MAX_OUTPUT:
                        stream.finish("response_too_large")
                        return
                    if time.monotonic() >= stream.expiry:
                        stream.finish("upstream_error")
                        return
                    chunk = decoder.decode(raw)
                    if chunk and not stream.append(chunk):
                        return
                tail = decoder.decode(b"", final=True)
                if tail:
                    stream.append(tail)
        except HTTPError as error:
            error.close()
            stream.finish({401: "authentication", 403: "authentication", 429: "rate_limit"}.get(
                error.code, "upstream_error"
            ))
        except (URLError, HTTPException, OSError, ValueError, UnicodeError):
            stream.finish("upstream_error")
        finally:
            stream.finish()
            with self.lock:
                self.active -= 1


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(15)
        super().setup()

    def log_message(self, *_):
        pass

    def reply(self, status, payload):
        body = json.dumps(payload, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def authorized(self):
        supplied = self.headers.get("Authorization", "").encode()
        if hmac.compare_digest(supplied, ("Bearer " + self.server.token).encode()):
            return True
        self.reply(401, {"error": "unauthorized"})
        return False

    def do_POST(self):
        if not self.authorized():
            return
        if urlsplit(self.path).path != "/streams":
            self.reply(404, {"error": "unknown route"})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= MAX_INPUT:
                self.reply(413, {"error": "invalid body size"})
                return
            payload = json.loads(self.rfile.read(size))
            if not isinstance(payload, dict) or payload.get("stream") is not True:
                raise ValueError()
        except (ValueError, OSError):
            self.reply(400, {"error": "invalid streaming request"})
            return
        stream_id = self.server.start_stream(payload)
        if stream_id:
            self.reply(201, {"id": stream_id})
        else:
            self.reply(429, {"error": "relay capacity reached"})

    def do_GET(self):
        if not self.authorized():
            return
        parsed = urlsplit(self.path)
        match = STREAM_PATH.fullmatch(parsed.path)
        with self.server.lock:
            stream = self.server.streams.get(match[1]) if match else None
        if stream is None or time.monotonic() >= stream.expiry:
            self.reply(404, {"error": "unknown stream"})
            return
        try:
            offset = int(parse_qs(parsed.query).get("from", ["0"])[0])
            if offset < 0:
                raise ValueError()
        except ValueError:
            self.reply(400, {"error": "invalid cursor"})
            return
        packet = stream.poll(offset)
        if packet is None:
            self.reply(400, {"error": "invalid cursor"})
        else:
            self.reply(200, packet)

    def do_DELETE(self):
        if not self.authorized():
            return
        match = STREAM_PATH.fullmatch(urlsplit(self.path).path)
        if not match:
            self.reply(404, {"error": "unknown route"})
            return
        with self.server.lock:
            stream = self.server.streams.pop(match[1], None)
        if stream:
            stream.cancel()
        self.reply(200, {})


if __name__ == "__main__":
    provider_key = os.environ.get("OPENUI_API_KEY") or os.environ.get("NEBIUS_API_KEY")
    relay_token = os.environ.get("OPENUI_RELAY_TOKEN")
    if not provider_key or not relay_token:
        raise SystemExit("Set OPENUI_RELAY_TOKEN and OPENUI_API_KEY (or NEBIUS_API_KEY).")
    address = (os.environ.get("OPENUI_RELAY_BIND", "127.0.0.1"), int(os.environ.get("OPENUI_RELAY_PORT", "8788")))
    upstream = os.environ.get("OPENUI_RELAY_UPSTREAM", "https://api.tokenfactory.nebius.com/v1")
    with Relay(address, upstream, provider_key, relay_token) as relay:
        print(f"OpenUI streaming relay listening on {address[0]}:{address[1]}", flush=True)
        relay.serve_forever()
