# Security policy

## Supported versions

Only the latest release gets security fixes. Older tags on Docker Hub stay
available but are not rebuilt.

A PHP version or Ubuntu release is included while its own project supports it
with security fixes, and is dropped in the first release after that ends. The
[README](README.md#image-versions) lists the current ones.

## Reporting a vulnerability

Please do not open a public issue. Use
[private vulnerability reporting](https://github.com/mattrayner/docker-lamp/security/advisories/new)
and include the image tag, how to reproduce the problem and what an attacker
could do.

Report vulnerabilities in PHP, MySQL, Apache, Adminer, Composer or Ubuntu to
those projects. If a fix is already out and the latest image does not have it,
a normal issue is fine.

## What is checked

Published images are scanned weekly for known vulnerabilities in Ubuntu
packages. PHP and MySQL are not Ubuntu packages, so the scan may not cover
them; a daily job checks for new versions of those instead.
