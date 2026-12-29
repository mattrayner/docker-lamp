#!/usr/bin/env python3
"""Print a Markdown list of outdated components, or nothing when all are current.

Covers new patch releases, new PHP branches, and PHP or Ubuntu releases that are
near or past the end of support. Any lookup failure exits non-zero, so a broken
source is never mistaken for "up to date".
"""
import datetime
import json
import os
import re
import shlex
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WARNING_DAYS = 45
ATTEMPTS = 4


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "docker-lamp-update-check"})
    # Anonymous GitHub API requests share one small limit per address, which CI
    # machines often exhaust. Never send the token anywhere else.
    if url.startswith("https://api.github.com/") and os.environ.get("GH_TOKEN"):
        request.add_unredirected_header("Authorization", f"Bearer {os.environ['GH_TOKEN']}")
    for attempt in range(1, ATTEMPTS + 1):
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                return response.read().decode()
        except OSError as error:
            if isinstance(error, urllib.error.HTTPError):
                error.close()
            permanent = isinstance(error, urllib.error.HTTPError) and error.code < 500 and error.code not in (403, 429)
            if permanent or attempt == ATTEMPTS:
                raise SystemExit(f"{url}: {error}")
            print(f"{url}: {error}; retrying", file=sys.stderr)
            time.sleep(5 * 3 ** (attempt - 1))


def read_env(path):
    return dict(token.split("=", 1) for line in path.read_text().splitlines()
                for token in shlex.split(line, comments=True))


def number(version):
    if not re.fullmatch(r"[0-9]+(\.[0-9]+)+", version):
        raise SystemExit(f"unexpected version: {version!r}")
    return tuple(map(int, version.split(".")))


def support_note(name, end, today, action):
    days = (datetime.date.fromisoformat(end) - today).days
    if days < 0:
        return [f"**{name}** lost security support on {end}. {action}"]
    if days <= WARNING_DAYS:
        return [f"**{name}** loses security support on {end}. {action}"]
    return []


def main():
    today = datetime.datetime.now(datetime.timezone.utc).date()
    pinned = read_env(ROOT / "versions.env")
    branches = {path.stem: read_env(path) for path in (ROOT / "php-builder/versions").glob("*.env")}
    notes = []

    def compare(name, current, latest):
        if number(latest) > number(current):
            notes.append(f"**{name}**: {current} → {latest}")

    php = {entry["cycle"]: entry for entry in json.loads(fetch("https://endoflife.date/api/php.json"))}
    pecl = {name: fetch(f"https://pecl.php.net/rest/r/{name}/stable.txt").strip() for name in ("apcu", "xdebug")}
    for branch, versions in sorted(branches.items(), key=lambda item: number(item[0])):
        release = json.loads(fetch(f"https://www.php.net/releases/index.php?json&version={branch}"))
        compare(f"PHP {branch}", versions["PHP_VERSION"], release["version"])
        notes += support_note(f"PHP {branch}", versions["PHP_SECURITY_UNTIL"], today,
                              f"Remove `php-builder/versions/{branch}.env`.")
        compare(f"APCu for PHP {branch}", versions["APCU_VERSION"], pecl["apcu"])
        if versions["XDEBUG_VERSION"]:
            compare(f"Xdebug for PHP {branch}", versions["XDEBUG_VERSION"], pecl["xdebug"])
        elif number(pecl["xdebug"]) > max(number(other["XDEBUG_VERSION"])
                                          for other in branches.values() if other["XDEBUG_VERSION"]):
            notes.append(f"**Xdebug {pecl['xdebug']}** is out. Check whether it supports PHP {branch}.")

    newest = max(map(number, branches))
    for branch, entry in php.items():
        if number(branch) > newest and datetime.date.fromisoformat(entry["releaseDate"]) <= today:
            notes.append(f"**PHP {branch}** is released. Add `php-builder/versions/{branch}.env`.")

    mysql_series = pinned["MYSQL_VERSION"].rsplit(".", 1)[0]
    for entry in json.loads(fetch("https://endoflife.date/api/mysql.json")):
        if entry["cycle"] == mysql_series:
            compare(f"MySQL {mysql_series} LTS", pinned["MYSQL_VERSION"], entry["latest"])
        elif entry["lts"] and number(entry["cycle"]) > number(mysql_series):
            notes.append(f"**MySQL {entry['cycle']} LTS** is released.")

    composer = json.loads(fetch("https://getcomposer.org/versions"))["stable"][0]["version"]
    compare("Composer", pinned["COMPOSER_VERSION"], composer)
    adminer = json.loads(fetch("https://api.github.com/repos/vrana/adminer/releases/latest"))["tag_name"]
    compare("Adminer", pinned["ADMINER_VERSION"], adminer.removeprefix("v"))

    ubuntu = {entry["cycle"].replace(".", ""): entry for entry in json.loads(fetch("https://endoflife.date/api/ubuntu.json"))}
    variants = pinned["VARIANTS"].split()
    for variant in variants:
        notes += support_note(f"Ubuntu {ubuntu[variant]['cycle']}", ubuntu[variant]["eol"], today,
                              f"Remove the `{variant}` variant.")
    for variant, entry in ubuntu.items():
        if int(variant) > max(map(int, variants)) and datetime.date.fromisoformat(entry["releaseDate"]) <= today:
            notes.append(f"**Ubuntu {entry['cycle']}** is released. Add a `{variant}` variant.")

    if notes:
        print("These pinned components need attention. `AGENTS.md` explains how to update each one.\n")
        print("\n".join(f"- {note}" for note in notes))


if __name__ == "__main__":
    main()
