"""Google falso para o teste de ponta a ponta da sincronização (spec/e2e-drive.sh).

Responde como os endpoints que o plugin usa (código de login, token, lista/leitura/escrita de arquivos do Drive).
POST /_phone com um JSON de palavra simula o celular salvando uma palavra no bukvar.json do Drive.
GET /_state devolve o que está guardado. Uso: python3 fake_google.py PORTA
"""
import json, sys, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

S = {"files": {}, "next": 1, "pending": 1, "tokens": set(), "calls": []}


def new_id(prefix):
    S["next"] += 1
    return f"{prefix}-{S['next']}"


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, obj=None, raw=None):
        body = raw if raw is not None else json.dumps(obj or {}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def authed(self):
        tok = (self.headers.get("Authorization") or "")[7:]
        return tok in S["tokens"]

    def route(self, method):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        S["calls"].append(f"{method} {u.path}")
        data = self.body() if method in ("POST", "PATCH") else b""
        if u.path == "/_state":
            return self.send(200, {"files": S["files"], "calls": S["calls"]})
        if u.path == "/_phone":
            w = json.loads(data)
            for f in S["files"].values():
                if f["name"] == "bukvar.json":
                    d = json.loads(f["content"])
                    d["words"][w["id"]] = w
                    d["updatedAt"] = w["updated"]
                    f["content"] = json.dumps(d, ensure_ascii=False)
            return self.send(200, {})
        if u.path == "/device/code":
            f = urllib.parse.parse_qs(data.decode())
            if f.get("scope") != ["https://www.googleapis.com/auth/drive.file"]:
                return self.send(400, {"error": "invalid_scope"})
            return self.send(200, {"device_code": "dev-1", "user_code": "BKVR-TEST",
                                   "verification_url": "https://www.google.com/device", "expires_in": 1800, "interval": 1})
        if u.path == "/token":
            f = urllib.parse.parse_qs(data.decode())
            if f.get("client_secret") != ["sec"]:
                return self.send(401, {"error": "invalid_client"})
            if f["grant_type"][0].endswith("device_code") and S["pending"] > 0:
                S["pending"] -= 1
                return self.send(428, {"error": "authorization_pending"})
            tok = new_id("at")
            S["tokens"].add(tok)
            return self.send(200, {"access_token": tok, "expires_in": 3599, "refresh_token": "rt-1"})
        if not self.authed():
            return self.send(401, {"error": {"code": 401}})
        if u.path == "/drive/v3/files" and method == "GET":
            qq = q["q"][0]
            folder = "mimeType='application/vnd.google-apps.folder'" in qq
            name = qq.split("name='")[1].split("'")[0] if "name='" in qq else None
            out = [{"id": i, "name": f["name"]} for i, f in S["files"].items()
                   if (f["mime"] == "application/vnd.google-apps.folder") == folder and (not name or f["name"] == name)]
            return self.send(200, {"files": out})
        if u.path == "/drive/v3/files" and method == "POST":
            m = json.loads(data)
            i = new_id("folder")
            S["files"][i] = {"name": m["name"], "mime": m["mimeType"], "app": m["appProperties"]["app"]}
            return self.send(200, {"id": i})
        if u.path == "/upload/drive/v3/files" and method == "POST":
            boundary = self.headers["Content-Type"].split("boundary=")[1]
            parts = data.decode().split("--" + boundary)
            meta = json.loads(parts[1].split("\r\n\r\n", 1)[1].rstrip("\r\n"))
            content = parts[2].split("\r\n\r\n", 1)[1][:-2]
            json.loads(content)
            i = new_id("file")
            S["files"][i] = {"name": meta["name"], "mime": meta["mimeType"], "app": meta["appProperties"]["app"],
                             "parents": meta["parents"], "content": content}
            return self.send(200, {"id": i})
        fid = u.path.rsplit("/", 1)[-1]
        f = S["files"].get(fid)
        if not f:
            return self.send(404, {"error": {"code": 404}})
        if method == "GET" and q.get("alt") == ["media"]:
            return self.send(200, raw=f["content"].encode())
        if method == "PATCH":
            json.loads(data)
            f["content"] = data.decode()
            return self.send(200, {"id": fid})
        return self.send(400, {})

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def do_PATCH(self):
        self.route("PATCH")


HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
