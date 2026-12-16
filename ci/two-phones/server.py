"""A throwaway Crew server for the two-phone run: pretend sign-in, plus PostgREST on the real migrations.

Only for CI. It hands a session to anyone who asks, so never put it on a network."""
import base64, hashlib, hmac, http.client, json, os, ssl, subprocess, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit

SECRET = os.environ["PGRST_JWT_SECRET"].encode()
CODE = "123456"
challenges = {}


def b64(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def session(who):
    uid = str(uuid.uuid5(uuid.NAMESPACE_DNS, who))
    subprocess.run(["psql", os.environ["PGRST_DB_URI"], "-qc", f"insert into auth.users values ('{uid}') on conflict do nothing"], check=True)
    body = b64(b'{"alg":"HS256","typ":"JWT"}') + "." + b64(json.dumps({"sub": uid, "role": "authenticated", "exp": int(time.time()) + 7200}).encode())
    token = body + "." + b64(hmac.new(SECRET, body.encode(), hashlib.sha256).digest())
    return {"access_token": token, "refresh_token": "r", "expires_in": 7200, "token_type": "bearer", "user": {"id": uid, "user_metadata": {}}}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status, body=b"", headers=()):
        self.send_response(status)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def say(self, status, obj):
        self.reply(status, json.dumps(obj).encode(), [("Content-Type", "application/json")])

    def handle_any(self):
        url = urlsplit(self.path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if url.path.startswith("/rest/v1/"):
            c = http.client.HTTPConnection("127.0.0.1", 3001, timeout=20)
            keep = {k: v for k, v in self.headers.items() if k.lower() in ("authorization", "content-type", "prefer", "accept")}
            c.request(self.command, self.path[len("/rest/v1"):], body or None, keep)
            r = c.getresponse()
            return self.reply(r.status, r.read(), [("Content-Type", r.getheader("Content-Type") or "application/json")])
        data = json.loads(body or b"{}")
        match url.path.removeprefix("/auth/v1/"):
            case "settings":
                self.say(200, {"external": {"email": True, "google": True}})
            case "otp" | "logout":
                self.say(200, {})
            case "verify":
                self.say(200, session(data["email"])) if data.get("token") == CODE else self.say(403, {"msg": "Token has expired or is invalid"})
            case "authorize":
                code = uuid.uuid4().hex
                challenges[code] = q["code_challenge"]
                self.reply(302, headers=[("Location", q["redirect_to"] + "?" + urlencode({"code": code}))])
            case "token" if q.get("grant_type") == "pkce":
                want = challenges.pop(data["auth_code"], None)
                good = want == b64(hashlib.sha256(data["code_verifier"].encode()).digest())
                self.say(200, session("google-user")) if good else self.say(400, {"msg": "code verifier doesn't match"})
            case _:
                self.say(404, {"msg": "not here"})

    do_GET = do_POST = do_PATCH = do_DELETE = handle_any


server = ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
tls.load_cert_chain(os.environ["CERT"], os.environ["CERT_KEY"])
server.socket = tls.wrap_socket(server.socket, server_side=True)
server.serve_forever()
