#!/usr/bin/env bash
# Fast consistency checks that need no Docker. versions.env is the reference.
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "${SCRIPT_DIR}/.."
# shellcheck source=../versions.env
source versions.env
php_branches=()
declare -A php_versions=()
for file in php-builder/versions/*.env; do
    branch=$(basename "${file}" .env)
    php_branches+=("${branch}")
    php_versions["${branch}"]=$(sed -n 's/^PHP_VERSION=//p' "${file}")
done
default_php_version=${php_versions[${DEFAULT_PHP_BRANCH}]:-}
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

[[ -n "${default_php_version}" ]] || problem "DEFAULT_PHP_BRANCH=${DEFAULT_PHP_BRANCH} has no file in php-builder/versions"
require php-builder/Dockerfile "ARG PHP_BRANCH=${DEFAULT_PHP_BRANCH}"

for branch in "${php_branches[@]}"; do
    file="php-builder/versions/${branch}.env"
    value() { sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "${file}"; }
    [[ "$(value PHP_VERSION)" == "${branch}".* ]] || problem "${file} pins a PHP version from another branch"
    [[ "$(value PHP_SECURITY_UNTIL)" =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}$ ]] || problem "${file} has no end-of-support date"
    [[ "$(value PHP_SIGNING_KEYS)" =~ ^[0-9A-F]{40}(\ [0-9A-F]{40})*$ ]] || problem "${file} has invalid signing keys"
    for component in PHP APCU XDEBUG; do
        # Xdebug may be absent until a release supports the branch.
        [[ "${component}" == XDEBUG && -z "$(value XDEBUG_VERSION)$(value XDEBUG_SHA256)" ]] && continue
        [[ "$(value "${component}_VERSION")" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || problem "${file} has an invalid ${component}_VERSION"
        [[ "$(value "${component}_SHA256")" =~ ^[0-9a-f]{64}$ ]] || problem "${file} has an invalid ${component}_SHA256"
    done
    require README.md "| ${branch} | ${php_versions[${branch}]} |"
    require docs/docker-hub.md "| ${branch} | \`php${branch}\` |"
done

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
    require "${dockerfile}" "ARG PHP_VERSION=${default_php_version}"
    require "${dockerfile}" "ARG MYSQL_VERSION=${MYSQL_VERSION}"
    require "${dockerfile}" "getcomposer.org/download/${COMPOSER_VERSION}/composer.phar"
    require "${dockerfile}" "download/v${ADMINER_VERSION}/adminer-${ADMINER_VERSION}-mysql.php"
    if ! difference=$(diff <(printf '%s\n' "${reference}") <(normalized "${variant}" "${release}")); then
        problem "${dockerfile} differs from 2404/Dockerfile beyond release names and libraries:"$'\n'"${difference}"
    fi

    require docker-compose.test.yml "  web${variant}:"
    require README.md "mattrayner/lamp:latest-${variant}-php${DEFAULT_PHP_BRANCH}"
    require docs/docker-hub.md "| \`${variant}\` |"
done

# CI builds every PHP branch on every Ubuntu release for both architectures.
planned=$(bash scripts/build-matrix.sh | sed -n 's/^matrix=//p' | grep -o '"version"' | wc -l)
[[ "${planned}" == $(( ${#php_branches[@]} * ${#variants[@]} * 2 )) ]] || problem "scripts/build-matrix.sh plans ${planned} builds"
[[ $(grep -c 'matrix: ${{ fromJSON(needs.plan.outputs.matrix) }}' "${workflow}") == 2 ]] \
    || problem "${workflow} must use the planned matrix for the integration and candidate jobs"

for version in "${default_php_version}" "${COMPOSER_VERSION}" "${ADMINER_VERSION}" "${MYSQL_VERSION}"; do
    require README.md "${version}"
done

# Another patch version of a supported branch anywhere outside the history is a
# missed update.
for branch in "${php_branches[@]}"; do
    stale=$(grep -rnE "\b${branch/./\\.}\.[0-9]+\b" \
        --exclude=CHANGELOG.md --exclude=test-static.sh --exclude-dir=.git --exclude-dir=openspec . \
        | grep -vF "${php_versions[${branch}]}" || true)
    [[ -z "${stale}" ]] || problem "stale PHP ${branch} versions:"$'\n'"${stale}"
done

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

for script in tests/*.sh scripts/*.sh runtime/*.sh runtime/php runtime/docker-lamp-*; do
    bash -n "${script}" || problem "${script} has a syntax error"
done
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck --severity=warning --external-sources \
        tests/*.sh scripts/*.sh runtime/*.sh runtime/php runtime/docker-lamp-* || problem "shellcheck reported warnings"
else
    echo "shellcheck is not installed; skipping shell linting."
fi

(( failures == 0 )) || { echo "${failures} static check(s) failed." >&2; exit 1; }
echo "Static consistency checks passed."
