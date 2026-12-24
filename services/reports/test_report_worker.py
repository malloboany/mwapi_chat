import io
import json
import os
import tempfile
import time
import unittest
from unittest.mock import patch

import report_worker as worker


class ReportWorkerTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.environment = patch.dict(os.environ, {
            "MWAPI_REPORT_TOKEN": "synthetic-report-service-token-for-tests",
            "MWAPI_REPORT_GATEWAY_URL": "https://gateway.example.com/v1",
            "MWAPI_REPORT_GATEWAY_KEY": "example-gateway-key",
            "MWAPI_REPORT_MODELS": "sample-model",
            "MWAPI_REPORT_PROTOCOL": "openai",
            "MWAPI_REPORT_FIREBASE_PROJECT": "test-project",
            "MWAPI_REPORT_DB": os.path.join(self.folder.name, "report.db"),
        })
        self.environment.start()
        self.addCleanup(self.environment.stop)
        self.config = worker.Config()
        self.app = worker.create_app(self.config)
        self.now = int(time.time())
        self.id = "test_job_aBcDeFgHiJk"
        self.path = f"/jobs/{self.id}"

    def request(self, method, path, body=None, auth=True):
        payload = json.dumps(body).encode()
        response = []
        chunks = self.app({
            "REQUEST_METHOD": method, "PATH_INFO": path,
            "HTTP_AUTHORIZATION": f"Bearer {self.config.token}" if auth else "",
            "CONTENT_LENGTH": str(len(payload)), "wsgi.input": io.BytesIO(payload),
        }, lambda status, headers: response.append(status))
        return int(response[0].split()[0]), json.loads(b"".join(chunks))

    def job(self, **changes):
        return {
            "title": "Sample report", "model": "sample-model", "prompt": "Test content",
            "repeat": "daily", "next": self.now + 600, "enabled": True, "revision": 0, **changes,
        }

    def test_authenticated_jobs_and_model_allowlist(self):
        self.assertEqual(self.request("GET", "/jobs", auth=False)[0], 401)
        self.assertEqual(self.request("PUT", self.path, self.job(model="not-configured"))[0], 400)
        self.assertEqual(self.request("PUT", self.path, self.job())[0], 200)
        self.assertEqual(self.request("PUT", self.path, self.job(title="Stale update"))[0], 409)
        self.assertEqual(self.request("GET", "/jobs")[1]["jobs"][0]["title"], "Sample report")

    def test_recurring_worker_catches_up_once_and_keeps_results_private(self):
        self.assertEqual(self.request("PUT", self.path, self.job(push_token="synthetic-device-token"))[0], 200)
        calls = []
        notifications = []

        def generate(config, job):
            calls.append(job["id"])
            return "Synthetic report"

        time_after_gap = self.now + 600 + 3 * 86400
        for _ in range(2):
            worker.tick(self.config, now=lambda: time_after_gap,
                        generate_report=generate, send_notification=lambda _, *values: notifications.append(values))
        self.assertEqual(calls, [self.id])
        self.assertEqual(notifications, [("synthetic-device-token", "ready")])
        rows = self.request("GET", "/jobs")[1]["jobs"]
        self.assertGreater(rows[0]["next"], time_after_gap)
        self.assertNotIn("push_token", rows[0])
        self.assertNotIn("report", rows[0])
        self.assertEqual(self.request("GET", self.path)[1]["report"], "Synthetic report")

    def test_one_time_claim_is_exclusive_and_revision_prevents_stale_updates(self):
        self.assertEqual(self.request("PUT", self.path, self.job(repeat="once"))[0], 200)
        now = self.now + 601
        claim = worker.claim(self.config, now)
        self.assertEqual(claim["id"], self.id)
        self.assertIsNone(worker.claim(self.config, now))
        row = self.request("GET", "/jobs")[1]["jobs"][0]
        self.assertEqual(row["enabled"], 0)
        self.assertEqual(row["status"], "running")
        self.assertEqual(self.request("DELETE", self.path)[0], 200)
        self.assertEqual(self.request("GET", self.path)[0], 404)


if __name__ == "__main__":
    unittest.main()
