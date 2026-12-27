#!/usr/bin/env bash
# Fast consistency checks that need no Docker. versions.env is the reference.
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "${SCRIPT_DIR}/.."
# shellcheck source=../versions.env
source versions.env
read -r -a variants <<<"${VARIANTS}"

workflow=.github/workflows/publish-release.yml
failures=0

problem() {
    printf 'FAIL: %s\n' "$*" >&2
    failures=$((failures + 1))
}

require() {
    local file=$1 text=$2
    grep -Fq -- "${text}" "${file}" || problem "${file} does not contain: ${text}"
}

# Every directory with a supported Dockerfile is listed, and the reverse.
for dockerfile in 2[2-9]*/Dockerfile; do
    [[ " ${VARIANTS} " == *" ${dockerfile%%/*} "* ]] || problem "${dockerfile} is missing from VARIANTS"
done

require php-builder/Dockerfile "ARG PHP_VERSION=${PHP_VERSION}"
require php-builder/Dockerfile "ARG APCU_VERSION=${APCU_VERSION}"
require php-builder/Dockerfile "ARG XDEBUG_VERSION=${XDEBUG_VERSION}"

# Shared instructions must not drift between variants, so compare everything
# except the lines that legitimately name an Ubuntu release or its packages.
normalized() {
    sed -E \
        -e "s/ubuntu:${2}/ubuntu:RELEASE/g" -e "s/ubuntu${2}/ubuntuRELEASE/g" \
        -e "s/Ubuntu ${2}( LTS)?/Ubuntu RELEASE/" -e "s/image.version=\"${1}\"/image.version=\"RELEASE\"/" \
        -e '/^FROM ubuntu:.* AS mysql$/d' -e '/^        lib[a-z0-9.+-]+ \\$/d' -e '/libaio/d' "$1/Dockerfile"
}
reference=$(normalized 2404 24.04)

for variant in "${variants[@]}"; do
    release="${variant:0:2}.${variant:2}"
    dockerfile="${variant}/Dockerfile"
    [[ -f "${dockerfile}" ]] || { problem "${dockerfile} is missing"; continue; }

    require "${dockerfile}" "FROM ubuntu:${release}"
    require "${dockerfile}" "ARG PHP_ARTIFACT_IMAGE=mattrayner/lamp-php:${PHP_VERSION}-ubuntu${release}-r1"
    require "${dockerfile}" "PHP_VERSION=${PHP_VERSION} "
    require "${dockerfile}" "ARG MYSQL_VERSION=${MYSQL_VERSION}"
    require "${dockerfile}" "getcomposer.org/download/${COMPOSER_VERSION}/composer.phar"
    require "${dockerfile}" "download/v${ADMINER_VERSION}/adminer-${ADMINER_VERSION}-mysql.php"
    if ! difference=$(diff <(printf '%s\n' "${reference}") <(normalized "${variant}" "${release}")); then
        problem "${dockerfile} differs from 2404/Dockerfile beyond release names and libraries:"$'\n'"${difference}"
    fi

    require docker-compose.test.yml "  web${variant}:"
    require README.md "mattrayner/lamp:latest-${variant}-php${PHP_VERSION%.*}"
    require "${workflow}" "\"${variant}\": \"${release}\""
    # Two architectures in each of the integration and candidate matrices.
    [[ $(grep -c "version: '${variant}'" "${workflow}") == 4 ]] \
        || problem "${workflow} must build ${variant} on amd64 and arm64 in both matrices"
    [[ $(grep -Ec "for variant in( [0-9]{4})* ${variant}( [0-9]{4})*; do" "${workflow}") == 3 ]] \
        || problem "${workflow} must promote ${variant} in all three loops"
done

require "${workflow}" "PHP_VERSION: '${PHP_VERSION}'"
require "${workflow}" "\${RELEASE_TAG}-${LATEST_VARIANT}-php${PHP_VERSION%.*}"
for version in "${PHP_VERSION}" "${COMPOSER_VERSION}" "${ADMINER_VERSION}" "${MYSQL_VERSION}"; do
    require README.md "${version}"
done

# Another PHP patch version anywhere outside the history is a missed update.
stale=$(grep -rnE '\b8\.5\.[0-9]+\b' --include='*' \
    --exclude=CHANGELOG.md --exclude=test-static.sh --exclude-dir=.git --exclude-dir=openspec . \
    | grep -vF "${PHP_VERSION}" || true)
[[ -z "${stale}" ]] || problem "stale PHP versions:"$'\n'"${stale}"

# MySQL is downloaded in a stage shared by all variants; keep one base image.
[[ $(grep -hE '^FROM ubuntu:.* AS mysql$' "${variants[@]/%//Dockerfile}" | sort -u | wc -l) == 1 ]] \
    || problem "the mysql stage must be identical in every variant"

# Checksums only count if they are strong and filled in.
for dockerfile in php-builder/Dockerfile "${variants[@]/%//Dockerfile}"; do
    ! grep -Eq 'md5sum|sha1sum' "${dockerfile}" || problem "${dockerfile} uses a weak checksum"
    while IFS= read -r line; do
        [[ "${line}" =~ (=|\')[0-9a-f]{64}($|\ ) ]] || problem "${dockerfile} has an invalid SHA-256: ${line}"
    done < <(grep -E "^ARG [A-Z0-9_]*SHA256|echo '.*  /" "${dockerfile}")
done

for script in tests/*.sh runtime/*.sh runtime/php runtime/docker-lamp-*; do
    bash -n "${script}" || problem "${script} has a syntax error"
done
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck --severity=warning --external-sources \
        tests/*.sh runtime/*.sh runtime/php runtime/docker-lamp-* || problem "shellcheck reported warnings"
else
    echo "shellcheck is not installed; skipping shell linting."
fi

(( failures == 0 )) || { echo "${failures} static check(s) failed." >&2; exit 1; }
echo "Static consistency checks passed."
