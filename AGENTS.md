# Working on Docker-LAMP

For AI agents and new contributors changing this repository. To use the
image, read [README.md](README.md) and
[docs/configuration.md](docs/configuration.md).

## Repository map

| Path | Contents |
| --- | --- |
| `versions.env` | Pinned component versions, variant list, `latest` variant |
| `php-builder/versions/` | One file per supported PHP branch: versions, checksums, signing keys, end of support |
| `scripts/` | CI build plan, release publishing and the upstream version check |
| `php-builder/Dockerfile` | Builds PHP, APCu and Xdebug from source as an artifact image |
| `2204/`, `2404/`, `2604/`, `2610/` | Final image Dockerfile per Ubuntu release |
| `runtime/` | Entrypoint, shell library, health check, backup and restore tools |
| `runtime/config/` | Apache, Adminer and Supervisor config shared by all variants |
| `app/` | Default page served when nothing is mounted at `/app` |
| `tests/` | Static, integration and rootless runtime tests |
| `docs/docker-hub.md` | Text of the Docker Hub page, which cannot use relative links |
| `docker-compose.test.yml` | One test service per variant |
| `kubernetes/`, `docs/kubernetes.md` | Deployment template and its guide |
| `examples/` | Application examples and the Compose starter |
| `.github/workflows/publish-release.yml` | CI and release publishing |
| `.github/workflows/scan-images.yml` | Weekly vulnerability scan of the published images |
| `.github/workflows/check-updates.yml` | Daily check that opens an issue when a pinned version is outdated |

## Commands

Run from the repository root, fastest first. Integration tests need Docker
with Buildx and Compose.

| Command | What it does |
| --- | --- |
| `bash -n FILE` | Syntax check of one shell script |
| `make static` | Checks versions and variant lists against `versions.env`, shell syntax, and ShellCheck if installed. No Docker needed |
| `make test VARIANTS=2404` | Builds PHP and the image, then runs the integration suite for one variant |
| `make test` | Integration suite for all variants |
| `make test-full VARIANTS=2404` | Integration and rootless suites for one variant |
| `make test-full` | Everything, all variants |
| `TEST_PHP_BRANCH=8.4 make test VARIANTS=2404` | The same for another PHP branch. The default is `DEFAULT_PHP_BRANCH` in `versions.env` |
| `make clean` | Removes test containers and their data |

`make` sets `DOCKER_DEFAULT_PLATFORM` for this machine and uses the Compose
project `docker-lamp-dev`. Set `TEST_COMPOSE_PROJECT` to something else for
a second run at the same time. Calling `./tests/test.sh` directly requires
`DOCKER_DEFAULT_PLATFORM`.

Building PHP from source is slow. Run `make static` first, then one variant,
then all of them. A change to `runtime/`, `php-builder/` or a Dockerfile
needs `make test-full` before it is done.

## Rules that must not break

- The container runs as UID:GID `1000:1000` from the first process. No root
  bootstrap, no ID remapping, no setuid or setgid binaries.
- It works with a read-only root filesystem, all capabilities dropped and no
  privilege escalation. Runtime writes go only to `/run/lamp`, `/run/mysql`,
  `/tmp` and `/var/lib/mysql`, plus mounts the user makes writable.
- `entrypoint.sh` validates and prepares MySQL, then replaces itself with
  `run-services.sh` without the password variables. Keep services out of
  `entrypoint.sh`, or PHP can read the admin password.
- Never put credentials in logs or in command arguments. Pass them through
  files with mode 0600 or through stdin. Error messages name variables, not
  values.
- Never `chown` or `chmod` user storage to repair it. Fail with a clear
  message.
- MySQL records its lifecycle in `/var/lib/mysql/.docker-lamp-mysql-state`
  (`initializing`, then `ready`). Interrupted or inconsistent volumes must
  not start. `ready` and legacy volumes must not have accounts changed or
  imports replayed.
- All variants behave the same. Only release and package names differ between
  the per-variant Dockerfiles, and `make static` compares each with 2404.
  Shared behaviour goes in `runtime/`.
- MySQL listens on `127.0.0.1` unless the user sets `MYSQL_BIND_ADDRESS`.
- `latest` points to the newest LTS, never to an interim release.
- When behaviour changes, update the tests, `docs/configuration.md` (including
  the troubleshooting table when an error message changes), `README.md` and
  `CHANGELOG.md`.

## Updating a component

1. Get the new version and checksum from the upstream project's own release
   page or download server. Download the file and confirm the checksum. Do
   not copy a checksum from a third-party page.
2. Change the version in `versions.env`.
3. Change the pin and its SHA-256 together:

   | Component | Where |
   | --- | --- |
   | PHP, APCu, Xdebug | `php-builder/versions/<branch>.env`. For the default PHP branch, also `ARG PHP_VERSION` in every variant Dockerfile |
   | MySQL | `MYSQL_VERSION`, `MYSQL_SHA256_AMD64`, `MYSQL_SHA256_ARM64` in every variant Dockerfile |
   | Composer, Adminer | Download URL and SHA-256 in every variant Dockerfile |

4. PHP must be signed by a key in `PHP_SIGNING_KEYS`. If the build rejects
   the key, confirm the new one for that branch on
   <https://www.php.net/gpg-keys.php> before adding it.
5. A new MySQL series (not a patch release) also changes labels, tags,
   tests and documentation. Search the repository for the old series.
6. Published PHP artifact tags are never overwritten. If you change how PHP
   is built without changing its version, raise the `-r1` revision.
7. Update `README.md`, `docs/configuration.md`, the examples and
   `CHANGELOG.md`.
8. Run `make static`, then `make test-full`. The static check also rejects
   any other PHP patch version outside `CHANGELOG.md`.

## Adding or removing a PHP branch

Every file in `php-builder/versions/` is built on every Ubuntu variant, and CI
picks it up by itself. Include a branch from its first stable release until
its security support ends.

- **Add:** copy the newest file, then set the versions, checksums, signing keys
  and `PHP_SECURITY_UNTIL`. Leave both `XDEBUG_` values empty if no stable
  Xdebug supports the branch. Run `make test-full` with `TEST_PHP_BRANCH` set.
- **Remove:** delete the file.
- **Either way:** update the PHP tables in `README.md` and
  `docs/docker-hub.md`, the tags in `docs/configuration.md`, and `CHANGELOG.md`.
- **Default:** `DEFAULT_PHP_BRANCH` in `versions.env` sets what `latest` points
  to. Change it only to a branch with a stable Xdebug, and update the
  Dockerfile defaults and the documented tags with it.

## Adding an Ubuntu variant

The variant name is the release without the dot, such as `2704` for 27.04.

| File | Change |
| --- | --- |
| `NNNN/Dockerfile` | Copy the newest variant. Change the artifact tag, `FROM ubuntu:` of the final stage, labels and library package names. The `mysql` stage stays the same |
| `php-builder/Dockerfile` | Only if a build package was renamed. Changes must still build on older releases |
| `versions.env` | Add to `VARIANTS`. Change `LATEST_VARIANT` only for a new LTS |
| `docker-compose.test.yml` | Add a `webNNNN` service |
| `.github/workflows/publish-release.yml` | No change; `scripts/build-matrix.sh` reads `versions.env` |
| `README.md` | Image version table, noting that the tag is unpublished until the next release |
| `docs/configuration.md`, `docs/docker-hub.md` | Tag list |
| `examples/` | Only if the recommended tag changes |
| `CHANGELOG.md` | Entry |

`tests/_helpers.sh` reads the variant list from `versions.env`. Check the
library package names inside the new base image; Ubuntu renames them when a
library version changes. Then run `make static` and
`make test-full VARIANTS=NNNN`.

## Releasing

Publishing a GitHub release (not a prerelease) makes the workflow push images
to Docker Hub, including `latest` for the current latest release. Never
create, publish or edit a release, push release tags or run `docker push`
unless the maintainer asks for it in so many words.

`scripts/promote-release.py` moves the public tags after every image passes.
Docker Hub limits manifest reads per account, so keep its `GET` requests to one
per candidate; `tests/test-promote-release.py` checks this. If only the
`promote` job fails, use "Re-run failed jobs": it publishes the same tested
images.
