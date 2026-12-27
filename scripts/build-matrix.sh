#!/usr/bin/env bash
# Print the CI build plan as GitHub Actions step outputs. Every file in
# php-builder/versions/ is built on every Ubuntu release in versions.env.
set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=../versions.env
source versions.env

entries=()
for file in php-builder/versions/*.env; do
    branch=$(basename "${file}" .env)
    # shellcheck source=../php-builder/versions/8.5.env
    source "${file}"
    for variant in ${VARIANTS}; do
        for architecture in amd64 arm64; do
            runner=ubuntu-24.04
            [[ "${architecture}" == amd64 ]] || runner=ubuntu-24.04-arm
            # php_slug has no dot, because Compose project names cannot.
            entries+=("$(printf '{"version":"%s","ubuntu_version":"%s","php_branch":"%s","php_slug":"%s","php_version":"%s","architecture":"%s","platform":"linux/%s","runner":"%s"}' \
                "${variant}" "${variant:0:2}.${variant:2}" "${branch}" "${branch/./}" "${PHP_VERSION}" \
                "${architecture}" "${architecture}" "${runner}")")
        done
    done
done

printf 'matrix={"include":[%s]}\n' "$(IFS=,; printf '%s' "${entries[*]}")"
printf 'latest=%s-php%s\n' "${LATEST_VARIANT}" "${DEFAULT_PHP_BRANCH}"
