# Docker-LAMP

Apache, MySQL and PHP in one container, for developing and running PHP
applications. Composer and Adminer are included. It runs without root, on
Intel/AMD and ARM, including Apple silicon.

## Quick start

Put your PHP files in a folder called `app`, then run:

```bash
docker run --detach --name docker-lamp --stop-timeout 75 \
  -p 127.0.0.1:8080:8080 \
  -e MYSQL_ADMIN_PASS='choose-a-strong-password' \
  -v "${PWD}/app:/app:ro" \
  -v docker-lamp-mysql:/var/lib/mysql \
  mattrayner/lamp:latest-2404-php8.5
```

Open <http://localhost:8080/>. Adminer is at <http://localhost:8080/adminer/>;
log in as `admin` with the password you chose.

For Docker Compose, copy the
[Compose starter](https://github.com/mattrayner/docker-lamp/tree/master/examples/compose).

## Tags

Tags look like `latest-2404-php8.5`. Combine any Ubuntu release with any PHP
version:

| Ubuntu | In the tag |
| --- | --- |
| 22.04 LTS | `2204` |
| 24.04 LTS | `2404` |
| 26.04 LTS | `2604` |
| 26.10 | `2610` |

| PHP | In the tag | Security fixes until |
| --- | --- | --- |
| 8.3 | `php8.3` | December 2027 |
| 8.4 | `php8.4` | December 2028 |
| 8.5 | `php8.5` | December 2029 |
| 8.6 | `php8.6` | December 2030 |

- All of these images use MySQL 9.7 LTS.
- `latest` is Ubuntu 26.04 with PHP 8.5, and will move to newer versions.
- To pin a release, put its number in place of `latest`, such as
  `1.2.1-2404-php8.5`.
- Tags with `candidate` or `promotion-plan` in the name are build leftovers.
  Do not use them.
- Other tags, such as `latest-1804`, are old and no longer updated.

## Documentation

- [Full guide](https://github.com/mattrayner/docker-lamp#readme)
- [Settings, ports, PHP extensions and troubleshooting](https://github.com/mattrayner/docker-lamp/blob/master/docs/configuration.md)
- [WordPress, Concrete CMS and other examples](https://github.com/mattrayner/docker-lamp/blob/master/examples/README.md)
- [Kubernetes](https://github.com/mattrayner/docker-lamp/blob/master/docs/kubernetes.md)
- [Changelog](https://github.com/mattrayner/docker-lamp/blob/master/CHANGELOG.md)
- [Report a problem](https://github.com/mattrayner/docker-lamp/issues) or a
  [security issue](https://github.com/mattrayner/docker-lamp/blob/master/SECURITY.md)
