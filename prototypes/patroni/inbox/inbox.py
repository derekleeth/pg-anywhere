"""Stand-ins for Slack and for a mail server, so that the tests send nothing to anybody. They keep what arrives in
/box/messages.jsonl. The files /box/slack-down and /box/email-down hold the sites (a b c d) that they turn away."""
import base64, email, email.policy, json, os, socketserver, ssl, threading, time

WEBHOOK, LOGIN = "/services/T000/B000/test", ("alerts", os.environ.get("ALERT_SMTP_PASSWORD", ""))
tls = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
tls.load_cert_chain("/box/inbox.crt", "/box/inbox.key")
site = lambda h: "abcd"[int(h.client_address[0][-1]) - 1]  # 10.77.100.11 is a, and so on


def down(what, h):
    f = f"/box/{what}-down"
    return os.path.exists(f) and site(h) in open(f).read()


def keep(**m):
    with open("/box/messages.jsonl", "a") as f:
        f.write(json.dumps({"t": round(time.time(), 1), **m}) + "\n")


class Slack(socketserver.StreamRequestHandler):
    """The answers are those that Slack documents for incoming webhooks."""
    def handle(self):
        if down("slack", self):
            return
        self.request = tls.wrap_socket(self.request, server_side=True)
        self.setup()
        path, size = self.rfile.readline().split()[1].decode(), 0
        while (line := self.rfile.readline().strip()):
            if line.lower().startswith(b"content-length:"):
                size = int(line.split(b":")[1])
        text = json.loads(self.rfile.read(size) or b"{}").get("text")
        answer = "404 no_service" if path != WEBHOOK else "200 ok" if text else "400 no_text"
        if answer == "200 ok":
            keep(to="Slack", by=site(self), text=text)
        code, word = answer.split()
        self.wfile.write(f"HTTP/1.1 {code} x\r\nContent-Length: {len(word)}\r\nConnection: close\r\n\r\n{word}".encode())


class Mail(socketserver.StreamRequestHandler):
    """Insists on encryption and a login."""
    def say(self, line):
        self.wfile.write(line.encode() + b"\r\n")

    def handle(self):
        if down("email", self):
            return
        self.say("220 inbox")
        safe = known = False
        while (line := self.rfile.readline().decode().strip()):
            word = line.split()[0].upper()
            if word == "EHLO":
                self.wfile.write(b"250-inbox\r\n" + (b"250 AUTH PLAIN\r\n" if safe else b"250 STARTTLS\r\n"))
            elif word == "STARTTLS":
                self.say("220 go")
                self.request, safe = tls.wrap_socket(self.request, server_side=True), True
                self.setup()
            elif word == "AUTH" and safe:
                known = tuple(base64.b64decode(line.split()[2]).decode().split("\0")[1:]) == LOGIN
                self.say("235 ok" if known else "535 wrong name or password")
            elif word == "QUIT":
                return self.say("221 bye")
            elif not known:
                self.say("530 log in first")
            elif word == "DATA":
                self.say("354 go")
                raw = b""
                while (l := self.rfile.readline()) != b".\r\n":
                    raw += l[1:] if l.startswith(b"..") else l
                m = email.message_from_bytes(raw, policy=email.policy.default)
                keep(to="email", by=site(self), subject=m["Subject"], sender=m["From"], recipients=m["To"], text=m.get_content())
                self.say("250 kept")
            else:
                self.say("250 ok")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = daemon_threads = True


threading.Thread(target=Server(("", 587), Mail).serve_forever, daemon=True).start()
Server(("", 443), Slack).serve_forever()
