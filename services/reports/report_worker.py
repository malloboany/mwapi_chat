"""Single-owner scheduler for MWAPI Chat. Serve the WSGI app and run tick separately."""

import contextlib
import hmac
import json
import os
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

MAX_BODY = 65536
MAX_REPLY = 2 * 1024 * 1024
SCHEDULE_ID = re.compile(r"[a-zA-Z0-9_-]{16,64}")
NOTIFICATION_LIMIT = 4096
INTERVALS = {"once": 0, "daily": 86400, "weekly": 604800}


class Problem(ValueError):
    def __init__(self, status, code):
        super().__init__(code)
        self.status = status


class RejectRedirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def request_json(url, headers, data, timeout=45):
    opener = urllib.request.build_opener(RejectRedirects())
    request = urllib.request.Request(
        url, data=json.dumps(data).encode("utf-8"), method="POST",
        headers={**headers, "Content-Type": "application/json", "Accept": "application/json"},
    )
    with opener.open(request, timeout=timeout) as response:
        body = response.read(MAX_REPLY + 1)
        if len(body) > MAX_REPLY:
            raise ValueError("response_too_large")
        return json.loads(body)


class Config:
    def __init__(self):
        self.token = os.environ["MWAPI_REPORT_TOKEN"]
        self.gateway_key = os.environ["MWAPI_REPORT_GATEWAY_KEY"]
        self.gateway = os.environ["MWAPI_REPORT_GATEWAY_URL"].rstrip("/")
        self.protocol = os.environ.get("MWAPI_REPORT_PROTOCOL", "openai")
        self.models = tuple(dict.fromkeys(
            value.strip() for value in os.environ["MWAPI_REPORT_MODELS"].split(",") if value.strip()
        ))
        self.db = os.environ["MWAPI_REPORT_DB"]
        self.firebase = os.environ.get("MWAPI_REPORT_FIREBASE_PROJECT")
        endpoint = urllib.parse.urlsplit(self.gateway)
        if (
            not re.fullmatch(r"[!-~]{32,512}", self.token) or not self.models
            or len(self.models) > 40 or any(len(model) > 200 for model in self.models)
            or self.protocol not in ("openai", "anthropic")
            or endpoint.scheme != "https" or not endpoint.hostname
            or endpoint.username is not None or endpoint.query or endpoint.fragment
            or (self.firebase is not None and not re.fullmatch(r"[a-z0-9-]{4,63}", self.firebase))
        ):
            raise ValueError("invalid environment configuration")
        os.umask(0o077)

    @contextlib.contextmanager
    def connect(self):
        db = sqlite3.connect(self.db, timeout=10)
        db.row_factory = sqlite3.Row
        try:
            with db:
                yield db
        finally:
            db.close()

    def initialize(self):
        with self.connect() as db:
            db.execute("""
                CREATE TABLE IF NOT EXISTS jobs(
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, prompt TEXT NOT NULL,
                    model TEXT NOT NULL, next INTEGER NOT NULL, repeat TEXT NOT NULL,
                    enabled INTEGER NOT NULL, push_token TEXT, revision INTEGER NOT NULL,
                    last_run INTEGER, status TEXT, report TEXT, lease INTEGER NOT NULL DEFAULT 0
                )
            """)


def validate_job(data, config, now):
    if not isinstance(data, dict):
        raise Problem("400 Bad Request", "invalid_job")
    title = data.get("title")
    prompt = data.get("prompt")
    model = data.get("model")
    repeat = data.get("repeat")
    start = data.get("next")
    enabled = data.get("enabled")
    revision = data.get("revision")
    token = data.get("push_token")
    if (
        not isinstance(title, str) or not 1 <= len(title.strip()) <= 80
        or not isinstance(prompt, str) or not 1 <= len(prompt.strip()) <= 12000
        or model not in config.models or not isinstance(repeat, str) or repeat not in INTERVALS
        or type(start) is not int or not 0 <= start <= now + 5 * 366 * 86400
        or type(enabled) is not bool or (enabled and start <= now)
        or type(revision) is not int or not 0 <= revision < 2**62
        or (token is not None and (
            not config.firebase or not isinstance(token, str) or not token.isascii()
            or not 1 <= len(token) <= NOTIFICATION_LIMIT
        ))
    ):
        raise Problem("400 Bad Request", "invalid_job")
    return title.strip(), prompt.strip(), model, start, repeat, int(enabled), token, revision


def read_json(environ):
    try:
        size = int(environ.get("CONTENT_LENGTH") or 0)
        if not 0 < size <= MAX_BODY:
            raise ValueError()
        return json.loads(environ["wsgi.input"].read(size))
    except (ValueError, UnicodeError) as error:
        raise Problem("400 Bad Request", "invalid_json") from error


def route(config, environ):
    header = environ.get("HTTP_AUTHORIZATION", "")
    if not hmac.compare_digest(header.encode("utf-8"), f"Bearer {config.token}".encode("utf-8")):
        raise Problem("401 Unauthorized", "unauthorized")
    method = environ["REQUEST_METHOD"]
    path = environ.get("PATH_INFO", "")
    if path == "/models" and method == "GET":
        return "200 OK", {"models": config.models, "push": config.firebase is not None}
    if path == "/jobs" and method == "GET":
        with config.connect() as db:
            rows = db.execute("""
                SELECT id,title,prompt,model,next,repeat,enabled,revision,last_run,status,
                       push_token IS NOT NULL AS push
                FROM jobs ORDER BY enabled DESC,next,id
            """)
            return "200 OK", {"jobs": [dict(row) for row in rows]}
    job_id = path.removeprefix("/jobs/")
    if not path.startswith("/jobs/") or not SCHEDULE_ID.fullmatch(job_id):
        raise Problem("404 Not Found", "unknown_route")
    with config.connect() as db:
        if method == "GET":
            report = db.execute("SELECT report FROM jobs WHERE id = ?", (job_id,)).fetchone()
            if report is None:
                raise Problem("404 Not Found", "unknown_job")
            return "200 OK", dict(report)
        if method == "DELETE":
            db.execute("DELETE FROM jobs WHERE id = ?", (job_id,))
            return "200 OK", {"ok": True}
        if method != "PUT":
            raise Problem("405 Method Not Allowed", "unknown_method")
        now = int(time.time())
        *values, revision = validate_job(read_json(environ), config, now)
        db.execute("BEGIN IMMEDIATE")
        old = db.execute("SELECT revision FROM jobs WHERE id = ?", (job_id,)).fetchone()
        if old is None:
            if revision != 0:
                raise Problem("409 Conflict", "job_changed")
            if db.execute("SELECT COUNT(*) FROM jobs").fetchone()[0] >= 30:
                raise Problem("409 Conflict", "jobs_limit")
            db.execute("""
                INSERT INTO jobs(title,prompt,model,next,repeat,enabled,push_token,revision,id)
                VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?)
            """, (*values, job_id))
        else:
            if old["revision"] != revision:
                raise Problem("409 Conflict", "job_changed")
            db.execute("""
                UPDATE jobs SET title=?,prompt=?,model=?,next=?,repeat=?,enabled=?,push_token=?,
                    revision=revision+1,lease=0,status=CASE WHEN status='running' THEN 'interrupted' ELSE status END
                WHERE id=?
            """, (*values, job_id))
        return "200 OK", {"ok": True}


def create_app(config=None):
    config = config or Config()
    config.initialize()

    def app(environ, start_response):
        try:
            status, data = route(config, environ)
        except Problem as error:
            status, data = error.status, {"error": str(error)}
        except (OSError, sqlite3.Error):
            status, data = "503 Service Unavailable", {"error": "storage_unavailable"}
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        start_response(status, [
            ("Content-Type", "application/json; charset=utf-8"),
            ("Cache-Control", "no-store"), ("Content-Length", str(len(body))),
        ])
        return [body]

    return app


def claim(config, now):
    with config.connect() as db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("UPDATE jobs SET status='interrupted',lease=0 WHERE status='running' AND lease<=?", (now,))
        row = db.execute("""
            SELECT * FROM jobs WHERE enabled=1 AND next<=? AND lease<=?
            ORDER BY next,id LIMIT 1
        """, (now, now)).fetchone()
        if row is None:
            return None
        span = INTERVALS[row["repeat"]]
        following = row["next"] + ((now - row["next"]) // span + 1) * span if span else row["next"]
        db.execute("""
            UPDATE jobs SET next=?,enabled=?,last_run=?,status='running',lease=?,revision=revision+1
            WHERE id=?
        """, (following, int(span > 0), now, now + 300, row["id"]))
        return dict(row)


def generate(config, job):
    if job["model"] not in config.models:
        raise ValueError("model_disabled")
    body = {
        "model": job["model"], "stream": False,
        "messages": [{"role": "user", "content": job["prompt"]}],
    }
    if config.protocol == "anthropic":
        body["max_tokens"] = 4096
        data = request_json(f"{config.gateway}/messages", {
            "x-api-key": config.gateway_key, "anthropic-version": "2023-06-01",
        }, body)
        answer = "\n".join(block["text"] for block in data["content"] if block.get("type") == "text")
    else:
        data = request_json(f"{config.gateway}/chat/completions",
                            {"Authorization": f"Bearer {config.gateway_key}"}, body)
        answer = data["choices"][0]["message"]["content"]
    if not isinstance(answer, str) or not answer.strip():
        raise ValueError("empty_report")
    return answer[:100000]


def notify(config, token, status):
    if not (config.firebase and token):
        return
    import google.auth
    from google.auth.transport.requests import Request

    credentials, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/firebase.messaging"])
    credentials.refresh(Request())
    body = "A scheduled report is ready." if status == "ready" else "A scheduled report could not finish."
    request_json(
        f"https://fcm.googleapis.com/v1/projects/{config.firebase}/messages:send",
        {"Authorization": f"Bearer {credentials.token}"},
        {"message": {"token": token, "notification": {"title": "MWAPI Chat", "body": body}}},
        timeout=15,
    )


def tick(config, limit=4, now=time.time, generate_report=generate, send_notification=notify):
    config.initialize()
    for _ in range(limit):
        job = claim(config, int(now()))
        if job is None:
            return
        try:
            report, status = generate_report(config, job), "ready"
        except (OSError, ValueError, TypeError, KeyError, IndexError):
            report, status = None, "failed"
        with config.connect() as db:
            saved = db.execute("""
                UPDATE jobs SET report=COALESCE(?,report),status=?,lease=0
                WHERE id=? AND revision=? AND status='running'
            """, (report, status, job["id"], job["revision"] + 1)).rowcount
        if saved and job["push_token"]:
            try:
                send_notification(config, job["push_token"], status)
            except Exception:
                print("Scheduled-report notification was unavailable.", file=sys.stderr)


if __name__ == "__main__":
    if sys.argv[1:] != ["tick"]:
        sys.exit("Usage: python report_worker.py tick")
    tick(Config())
