#!/usr/bin/env python3
"""Test scripts/check-updates.py with canned upstream answers. No network."""
import contextlib
import datetime
import importlib.util
import io
import json
import os
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("check_updates", ROOT / "scripts/check-updates.py")
check_updates = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_updates)

PINNED = check_updates.read_env(ROOT / "versions.env")
BRANCHES = {path.stem: check_updates.read_env(path) for path in (ROOT / "php-builder/versions").glob("*.env")}
ADMINER = "https://api.github.com/repos/vrana/adminer/releases/latest"


def day(offset):
    return (datetime.datetime.now(datetime.timezone.utc).date() + datetime.timedelta(days=offset)).isoformat()


class ReportTest(unittest.TestCase):
    def setUp(self):
        """Answer every lookup with exactly what the repository pins."""
        newest = {name: max(filter(None, (branch[f"{name.upper()}_VERSION"] for branch in BRANCHES.values())),
                            key=check_updates.number) for name in ("apcu", "xdebug")}
        series = PINNED["MYSQL_VERSION"].rsplit(".", 1)[0]
        self.php = [{"cycle": branch, "releaseDate": day(-100)} for branch in BRANCHES]
        self.mysql = [{"cycle": series, "latest": PINNED["MYSQL_VERSION"], "lts": True}]
        self.ubuntu = [{"cycle": f"{v[:2]}.{v[2:]}", "eol": day(400), "releaseDate": day(-100)}
                       for v in PINNED["VARIANTS"].split()]
        self.answers = {f"https://pecl.php.net/rest/r/{name}/stable.txt": version for name, version in newest.items()}
        for branch, versions in BRANCHES.items():
            self.answers[f"https://www.php.net/releases/index.php?json&version={branch}"] = {"version": versions["PHP_VERSION"]}
        self.answers["https://getcomposer.org/versions"] = {"stable": [{"version": PINNED["COMPOSER_VERSION"]}]}
        self.answers[ADMINER] = {"tag_name": f"v{PINNED['ADMINER_VERSION']}"}

    def report(self):
        answers = dict(self.answers)
        for name in ("php", "mysql", "ubuntu"):
            answers[f"https://endoflife.date/api/{name}.json"] = getattr(self, name)
        output = io.StringIO()
        # The real support dates would make these tests fail one day; SupportNoteTest covers them.
        with mock.patch.object(check_updates, "support_note", lambda *_: []), contextlib.redirect_stdout(output), \
                mock.patch.object(check_updates, "fetch", lambda url: answers[url] if isinstance(answers[url], str)
                                  else json.dumps(answers[url])):
            check_updates.main()
        return output.getvalue()

    def test_says_nothing_when_everything_is_current(self):
        self.assertEqual(self.report(), "")

    def test_reports_new_versions(self):
        self.answers["https://getcomposer.org/versions"] = {"stable": [{"version": "99.0.0"}]}
        self.answers[ADMINER] = {"tag_name": "v99.0.0"}
        self.mysql[0]["latest"] = PINNED["MYSQL_VERSION"].rsplit(".", 1)[0] + ".99"
        report = self.report()
        for name in ("Composer", "Adminer", "MySQL"):
            self.assertIn(f"**{name}", report)

    def test_reports_only_releases_that_are_out(self):
        self.php += [{"cycle": "98.0", "releaseDate": day(-1)}, {"cycle": "99.0", "releaseDate": day(1)}]
        self.ubuntu += [{"cycle": "98.04", "eol": day(900), "releaseDate": day(-1)},
                        {"cycle": "99.04", "eol": day(900), "releaseDate": day(1)}]
        report = self.report()
        self.assertIn("**PHP 98.0** is released", report)
        self.assertIn("**Ubuntu 98.04** is released", report)
        self.assertNotIn("99.0", report)

    def test_rejects_an_unexpected_version(self):
        self.answers[ADMINER] = {"tag_name": "nightly"}
        with self.assertRaisesRegex(SystemExit, "unexpected version"):
            self.report()


class SupportNoteTest(unittest.TestCase):
    def note(self, offset):
        today = datetime.datetime.now(datetime.timezone.utc).date()
        return "".join(check_updates.support_note("PHP 1.0", day(offset), today, "Remove it."))

    def test_warns_before_and_after_the_end_of_support(self):
        self.assertEqual(self.note(check_updates.WARNING_DAYS + 1), "")
        self.assertIn("loses security support", self.note(check_updates.WARNING_DAYS))
        self.assertIn("lost security support", self.note(-1))


class FetchTest(unittest.TestCase):
    def fetch(self, url, *answers):
        self.requests = []

        def urlopen(request, timeout):
            self.requests.append(request)
            answer = answers[len(self.requests) - 1]
            if isinstance(answer, int):
                raise urllib.error.HTTPError(url, answer, "error", {}, None)
            return contextlib.closing(io.BytesIO(answer))

        with mock.patch.object(check_updates.urllib.request, "urlopen", urlopen), \
                mock.patch.object(check_updates.time, "sleep"), contextlib.redirect_stderr(io.StringIO()), \
                mock.patch.dict(os.environ, {"GH_TOKEN": "secret"}):
            return check_updates.fetch(url)

    def test_sends_the_token_to_github_only(self):
        self.fetch(ADMINER, b"ok")
        self.assertEqual(self.requests[0].get_header("Authorization"), "Bearer secret")
        for url in ("https://getcomposer.org/versions", "https://api.github.com.example/"):
            self.fetch(url, b"ok")
            self.assertIsNone(self.requests[0].get_header("Authorization"))

    def test_retries_temporary_errors(self):
        self.assertEqual(self.fetch(ADMINER, 403, 503, b"ok"), "ok")

    def test_gives_up_with_an_error(self):
        with self.assertRaisesRegex(SystemExit, "403"):
            self.fetch(ADMINER, *[403] * check_updates.ATTEMPTS)
        with self.assertRaisesRegex(SystemExit, "404"):
            self.fetch(ADMINER, 404)
        self.assertEqual(len(self.requests), 1)


if __name__ == "__main__":
    unittest.main()
