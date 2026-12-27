#!/usr/bin/env python3
"""Test scripts/promote-release.py against an in-memory registry. No network."""
import collections
import contextlib
import hashlib
import importlib.util
import io
import json
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("promote_release", ROOT / "scripts/promote-release.py")
promote_release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(promote_release)

TAG, RUN = "9.9.9", "77"


def sha(body):
    return "sha256:" + hashlib.sha256(body).hexdigest()


class FakeRegistry(BaseHTTPRequestHandler):
    def handle_any(self):
        state = self.server
        _, _, owner, name, _, reference = self.path.split("/")
        key = (f"{owner}/{name}", reference)
        state.calls[self.command] += 1
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if state.errors:
            self.reply(state.errors.pop(0))
        elif self.command == "PUT":
            state.manifests[key] = body
            self.reply(201, digest=sha(body))
        elif key in state.manifests:
            self.reply(200, state.manifests[key], sha(state.manifests[key]))
        else:
            self.reply(404)

    do_GET = do_HEAD = do_PUT = handle_any

    def reply(self, code, body=b"", digest=None):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        if digest:
            self.send_header("Docker-Content-Digest", digest)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def log_message(self, *_):
        pass


class PromoteTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), FakeRegistry)
        self.server.manifests, self.server.calls, self.server.errors = {}, collections.Counter(), []
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.metadata = Path(directory.name)
        plan = subprocess.check_output(["bash", ROOT / "scripts/build-matrix.sh"], text=True)
        plan = dict(line.split("=", 1) for line in plan.splitlines())
        self.builds = json.loads(plan["matrix"])["include"]
        self.latest = plan["latest"]
        self.env = {"RELEASE_TAG": TAG, "RUN_ID": RUN, "IMAGE_NAME": "u/lamp", "PHP_ARTIFACT_IMAGE_NAME": "u/lamp-php",
                    "MATRIX": plan["matrix"], "LATEST": self.latest, "METADATA_DIR": str(self.metadata)}
        for build in self.builds:
            self.add_candidate(build)

    def add_candidate(self, build, attempt="1", architecture=None):
        name = f"{build['version']}-php{build['php_slug']}-{build['architecture']}"
        candidate = f"candidate-{TAG}-run-{RUN}-{attempt}-{name}"

        def image(repository, tag):
            def entry(os_name, arch, kind):
                return {"mediaType": "application/vnd.oci.image.manifest.v1+json", "size": 1,
                        "digest": sha(f"{repository}{tag}{kind}".encode()),
                        "platform": {"architecture": arch, "os": os_name}}

            body = json.dumps({"schemaVersion": 2, "mediaType": promote_release.OCI_INDEX, "manifests": [
                entry("linux", architecture or build["architecture"], "image"),
                entry("unknown", "unknown", "attestation")]}).encode()
            self.server.manifests[(repository, sha(body))] = body
            reference = f"{repository}:{tag}"
            return {"reference": reference, "digest": sha(body), "immutable_reference": f"{reference}@{sha(body)}"}

        path = self.metadata / f"candidate-metadata-{RUN}-{attempt}-{name}" / "candidate-metadata.json"
        path.parent.mkdir()
        path.write_text(json.dumps({
            "release_tag": TAG, "run_id": RUN, "run_attempt": attempt, "variant": build["version"],
            "php_version": build["php_version"], "platform": build["platform"], "architecture": build["architecture"],
            "php_artifact": image("u/lamp-php", f"php-{build['php_version']}-ubuntu{build['ubuntu_version']}-{candidate}"),
            "image": image("u/lamp", candidate)}))
        return path

    def promote(self, is_latest=True):
        registry = promote_release.Registry(f"http://127.0.0.1:{self.server.server_port}", None)
        with contextlib.redirect_stdout(io.StringIO()), mock.patch.object(promote_release.time, "sleep"):
            promote_release.promote(registry, self.env, lambda: is_latest)

    def tags(self):
        return {key: body for key, body in self.server.manifests.items() if not key[1].startswith("sha256:")}

    def test_publishes_every_tag_and_reads_each_candidate_once(self):
        self.promote()
        images = len(self.builds) // 2
        tags = self.tags()
        self.assertEqual(len(tags), 3 * images + 1)
        self.assertEqual(tags[("u/lamp", "latest")], tags[("u/lamp", f"{TAG}-{self.latest}")])
        # Only GET counts towards Docker Hub's limit.
        self.assertEqual(self.server.calls["GET"], 2 * len(self.builds))
        for body in tags.values():
            platforms = [entry["platform"]["architecture"] for entry in json.loads(body)["manifests"]]
            self.assertEqual(platforms, ["amd64", "unknown", "arm64", "unknown"])

    def test_repeating_a_finished_promotion_changes_nothing(self):
        self.promote()
        before = self.tags()
        self.promote()
        self.assertEqual(self.tags(), before)

    def test_resumes_after_an_interruption(self):
        self.promote()
        complete = self.tags()
        for key in list(complete)[5:]:
            del self.server.manifests[key]
        self.promote()
        self.assertEqual(self.tags(), complete)

    def test_retries_temporary_errors(self):
        self.server.errors = [429, 503, 500]
        self.promote()
        self.assertIn(("u/lamp", "latest"), self.tags())

    def test_writes_nothing_when_the_limit_persists(self):
        self.server.errors = [429] * 50
        with self.assertRaisesRegex(SystemExit, "HTTP 429"):
            self.promote()
        self.assertEqual(self.tags(), {})

    def test_never_replaces_a_release_tag(self):
        self.server.manifests[("u/lamp", f"{TAG}-{self.latest}")] = b"something else"
        with self.assertRaisesRegex(SystemExit, "already exists with different contents"):
            self.promote()
        self.assertEqual(len(self.tags()), 1)

    def test_an_older_release_leaves_the_latest_tags_alone(self):
        self.promote(is_latest=False)
        self.assertFalse([tag for _, tag in self.tags() if tag.startswith("latest")])
        self.assertEqual(len(self.tags()), len(self.builds))

    def test_rejects_a_missing_candidate(self):
        path = next(self.metadata.rglob("*.json"))
        path.unlink()
        with self.assertRaisesRegex(SystemExit, "missing candidates"):
            self.promote()
        self.assertEqual(self.tags(), {})

    def test_uses_the_newest_attempt(self):
        path = self.add_candidate(self.builds[0], attempt="2")
        self.promote()
        digest = json.loads(path.read_text())["image"]["digest"]
        expected = json.loads(self.server.manifests[("u/lamp", digest)])["manifests"][0]
        build = self.builds[0]
        published = json.loads(self.tags()[("u/lamp", f"{TAG}-{build['version']}-php{build['php_branch']}")])
        self.assertIn(expected, published["manifests"])

    def test_rejects_the_wrong_architecture(self):
        build = self.builds[0]
        name = f"{build['version']}-php{build['php_slug']}-{build['architecture']}"
        old = self.metadata / f"candidate-metadata-{RUN}-1-{name}"
        (old / "candidate-metadata.json").unlink()
        old.rmdir()
        self.add_candidate(build, architecture="s390x")
        with self.assertRaisesRegex(SystemExit, "is not a single linux/"):
            self.promote()
        self.assertEqual(self.tags(), {})

    def test_rejects_edited_metadata(self):
        path = next(self.metadata.rglob("*.json"))
        path.write_text(path.read_text().replace(TAG, "9.9.8", 1))
        with self.assertRaisesRegex(SystemExit, "identity does not match"):
            self.promote()


if __name__ == "__main__":
    unittest.main()
