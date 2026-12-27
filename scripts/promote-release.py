#!/usr/bin/env python3
"""Publish tested release candidates under their public Docker Hub tags.

Each public tag is an image index that joins the amd64 and arm64 candidates.
Docker Hub limits how many manifests an account may read, so this reads every
candidate index once, builds the joined index locally, and uses HEAD requests,
which do not count, for everything else.

Nothing is written until every candidate is verified and every release tag is
known to be absent or already identical. That makes a failed run safe to repeat.
"""
import base64
import hashlib
import json
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

PLATFORMS = {"amd64": "linux/amd64", "arm64": "linux/arm64"}
OCI_INDEX = "application/vnd.oci.image.index.v1+json"
MANIFEST_TYPES = ", ".join((
    OCI_INDEX,
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json",
))
DIGEST = re.compile(r"sha256:[0-9a-f]{64}")
ATTEMPTS = 5


def fail(message):
    raise SystemExit(f"promotion failed: {message}")


def branch_of(php_version):
    return ".".join(php_version.split(".")[:2])


class Registry:
    def __init__(self, url, authorization):
        self.url = url
        self.authorization = authorization
        self.tokens = {}

    def token(self, repository):
        """Return a pull and push token, renewed before it expires."""
        token, expires = self.tokens.get(repository, (None, 0))
        if time.monotonic() >= expires:
            query = urllib.parse.urlencode({
                "service": "registry.docker.io", "scope": f"repository:{repository}:pull,push",
            })
            request = urllib.request.Request(f"https://auth.docker.io/token?{query}",
                                             headers={"Authorization": self.authorization})
            with urllib.request.urlopen(request, timeout=30) as response:
                body = json.load(response)
            token = body["token"]
            self.tokens[repository] = (token, time.monotonic() + body.get("expires_in", 60) / 2)
        return token

    def request(self, method, repository, reference, body=None):
        """Return (digest, body), or (None, None) when the manifest is absent."""
        target = f"{repository}:{reference}"
        for attempt in range(1, ATTEMPTS + 1):
            try:
                headers = {"Accept": MANIFEST_TYPES}
                if self.authorization:
                    headers["Authorization"] = f"Bearer {self.token(repository)}"
                if body is not None:
                    headers["Content-Type"] = OCI_INDEX
                request = urllib.request.Request(f"{self.url}/v2/{repository}/manifests/{reference}",
                                                 data=body, headers=headers, method=method)
                with urllib.request.urlopen(request, timeout=60) as response:
                    return response.headers.get("Docker-Content-Digest"), response.read()
            except urllib.error.HTTPError as error:
                with error:
                    if error.code == 404 and method != "PUT":
                        return None, None
                    detail = f"HTTP {error.code}"
                    if error.code != 429 and error.code < 500:
                        fail(f"{method} {target}: {detail} {error.read(500).decode(errors='replace')}")
            except OSError as error:
                detail = str(error)
            if attempt < ATTEMPTS:
                print(f"{method} {target}: {detail}; retrying")
                time.sleep(min(5 * 2 ** attempt, 60))
        fail(f"{method} {target}: {detail} after {ATTEMPTS} attempts")

    def digest(self, repository, reference):
        digest, _ = self.request("HEAD", repository, reference)
        if digest is not None and not DIGEST.fullmatch(digest):
            fail(f"the registry returned no valid digest for {repository}:{reference}")
        return digest

    def put(self, repository, tag, body):
        self.request("PUT", repository, tag, body)
        expected = "sha256:" + hashlib.sha256(body).hexdigest()
        if self.digest(repository, tag) != expected:
            fail(f"{repository}:{tag} was not published with the intended digest")


def load_plan(matrix):
    """Map (Ubuntu variant, PHP version) to its Ubuntu release."""
    images, planned = {}, set()
    for entry in json.loads(matrix)["include"]:
        images[(entry["version"], entry["php_version"])] = entry["ubuntu_version"]
        planned.add((entry["version"], entry["php_version"], entry["architecture"]))
    if not images or planned != {(*image, architecture) for image in images for architecture in PLATFORMS}:
        fail("the build plan does not cover every architecture of every image")
    return images, planned


def load_candidates(root, images, planned, release_tag, run_id, image_name, php_image_name):
    """Return verified digests for every planned build.

    A re-run of failed jobs keeps the results of earlier attempts, so accept any
    attempt of this workflow run and prefer the newest.
    """
    slug = re.sub(r"[^A-Za-z0-9_.-]", "-", release_tag)[:48]
    records = {}
    for path in sorted(Path(root).rglob("candidate-metadata.json")):
        record = json.loads(path.read_text(encoding="utf-8"))
        if set(record) != {"release_tag", "run_id", "run_attempt", "variant", "php_version",
                           "platform", "architecture", "php_artifact", "image"}:
            fail(f"{path}: unexpected metadata schema")
        attempt = record["run_attempt"]
        if record["release_tag"] != release_tag or record["run_id"] != run_id \
                or not re.fullmatch(r"[1-9][0-9]*", attempt):
            fail(f"{path}: release or workflow identity does not match")

        variant, php_version, architecture = key = (
            record["variant"], record["php_version"], record["architecture"])
        if key not in planned or record["platform"] != PLATFORMS[architecture]:
            fail(f"{path}: unexpected variant, PHP version or platform")
        build = f"{variant}-php{branch_of(php_version).replace('.', '')}-{architecture}"
        if path.parent.name != f"candidate-metadata-{run_id}-{attempt}-{build}":
            fail(f"{path}: artifact name does not match its contents")

        candidate = f"candidate-{slug}-run-{run_id}-{attempt}-{build}"
        expected = {
            "php_artifact": f"{php_image_name}:php-{php_version}-ubuntu{images[(variant, php_version)]}-{candidate}",
            "image": f"{image_name}:{candidate}",
        }
        for field, reference in expected.items():
            image = record[field]
            if set(image) != {"reference", "digest", "immutable_reference"} \
                    or image["reference"] != reference or not DIGEST.fullmatch(str(image["digest"])) \
                    or image["immutable_reference"] != f"{reference}@{image['digest']}":
                fail(f"{path}: invalid {field} candidate reference")
        if key not in records or int(attempt) > records[key][0]:
            records[key] = (int(attempt), {field: record[field]["digest"] for field in expected})
    if set(records) != planned:
        fail(f"missing candidates: {sorted(planned - set(records))}")
    return {key: digests for key, (_, digests) in records.items()}


def join(registry, repository, digests):
    """Build one image index from an {architecture: candidate digest} mapping."""
    manifests = []
    for architecture, digest in digests.items():
        _, body = registry.request("GET", repository, digest)
        if body is None or "sha256:" + hashlib.sha256(body).hexdigest() != digest:
            fail(f"{repository}@{digest} is missing or does not match its digest")
        index = json.loads(body)
        if index.get("mediaType") != OCI_INDEX:
            fail(f"{repository}@{digest} is not an OCI image index")
        platforms = [(entry["platform"]["os"], entry["platform"]["architecture"]) for entry in index["manifests"]]
        # Everything besides the image itself must be its attestations.
        if platforms.count(("linux", architecture)) != 1 \
                or set(platforms) - {("linux", architecture), ("unknown", "unknown")}:
            fail(f"{repository}@{digest} is not a single linux/{architecture} image")
        manifests += index["manifests"]
    return json.dumps({"schemaVersion": 2, "mediaType": OCI_INDEX, "manifests": manifests},
                      separators=(",", ":")).encode()


def latest_release_id(repository, token):
    request = urllib.request.Request(f"https://api.github.com/repos/{repository}/releases/latest",
                                     headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return str(json.load(response)["id"])


def docker_hub_authorization():
    config = json.loads((Path.home() / ".docker/config.json").read_text(encoding="utf-8"))
    for host, entry in config.get("auths", {}).items():
        if "docker.io" in host and "auth" in entry:
            user, _, _ = base64.b64decode(entry["auth"]).decode().partition(":")
            print(f"Publishing to Docker Hub as {user}")
            return "Basic " + entry["auth"]
    fail("not logged in to Docker Hub")


def promote(registry, env, is_latest):
    release_tag, image_name, php_image_name = env["RELEASE_TAG"], env["IMAGE_NAME"], env["PHP_ARTIFACT_IMAGE_NAME"]
    images, planned = load_plan(env["MATRIX"])
    candidates = load_candidates(env["METADATA_DIR"], images, planned, release_tag, env["RUN_ID"],
                                 image_name, php_image_name)

    releases, aliases = [], []
    for (variant, php_version), ubuntu_version in sorted(images.items()):
        def digests(field):
            return {architecture: candidates[(variant, php_version, architecture)][field]
                    for architecture in PLATFORMS}

        name = f"{variant}-php{branch_of(php_version)}"
        php_index = join(registry, php_image_name, digests("php_artifact"))
        image_index = join(registry, image_name, digests("image"))
        releases.append((php_image_name, f"{php_version}-ubuntu{ubuntu_version}-r1-{release_tag}", php_index))
        releases.append((image_name, f"{release_tag}-{name}", image_index))
        aliases.append((image_name, f"latest-{name}", image_index))
        if name == env["LATEST"]:
            aliases.append((image_name, "latest", image_index))
    if "latest" not in [tag for _, tag, _ in aliases]:
        fail(f"no image matches the latest variant {env['LATEST']}")

    # Look at every release tag before writing any of them.
    missing = []
    for repository, tag, body in releases:
        existing = registry.digest(repository, tag)
        if existing is None:
            missing.append((repository, tag, body))
        elif existing != "sha256:" + hashlib.sha256(body).hexdigest():
            fail(f"{repository}:{tag} already exists with different contents")
    for repository, tag, body in missing:
        registry.put(repository, tag, body)
        print(f"Published {repository}:{tag}")

    # Check just before moving the shared tags, so a delayed or repeated run of an
    # older release cannot take them back.
    if not is_latest():
        print("This release is not GitHub's latest release; leaving the latest tags alone.")
        return
    for repository, tag, body in aliases:
        registry.put(repository, tag, body)
        print(f"Published {repository}:{tag}")


def main():
    env = os.environ
    promote(
        Registry("https://registry-1.docker.io", docker_hub_authorization()), env,
        lambda: latest_release_id(env["GITHUB_REPOSITORY"], env["GH_TOKEN"]) == env["RELEASE_ID"],
    )


if __name__ == "__main__":
    main()
