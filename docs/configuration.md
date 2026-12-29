# Configuration reference

Settings, ports, mounts and errors for the Docker-LAMP image. For a
walkthrough, see the [README](../README.md). For a ready-made setup, see the
[Compose starter](../examples/compose/compose.yaml).

## Which images this describes

This page describes the source in this repository. Tags:

- `mattrayner/lamp:latest-2204-php8.5`, `latest-2404-php8.5`,
  `latest-2604-php8.5`, and `latest` (same as 26.04, the newest LTS).
- `mattrayner/lamp:latest-2610-php8.5` (Ubuntu 26.10, an interim release
  supported until July 2027), from 1.1.0.
- The same tags ending in `-php8.3`, `-php8.4` and `-php8.6`, from 1.2.1.
- Versioned tags such as `mattrayner/lamp:1.2.1-2404-php8.5`.

The `1.0.0` images differ from this page. They ship an earlier PHP 8.5
patch release, Composer 2.10.3 and Adminer 6.1.2, have fewer PHP extensions,
have no health check,
do not validate the `PHP_*` size and timezone values, and keep the MySQL
password variables in the Apache and PHP environment on restarts after first
initialization. Upgrade to 1.1.0 or later.

Current source: PHP 8.3.38, 8.4.29, 8.5.14 and 8.6.1, MySQL 9.7.4 LTS, Composer 2.11.4, Adminer 6.3.4.
Platforms: `linux/amd64` and `linux/arm64`.

## Environment variables

### MySQL first-run setup

These are used only when `/var/lib/mysql` is empty. Changing them later does
not change accounts in an existing database.

| Variable | Default | Accepted values | Effect |
| --- | --- | --- | --- |
| `MYSQL_ADMIN_PASS` | none | One non-empty line | Password for the `admin` account |
| `MYSQL_ADMIN_PASS_FILE` | none | Path to a readable file with one non-empty line, no NUL bytes | Same, read from a file |
| `MYSQL_USER_NAME` | none | Up to 32 characters: letters, digits, `_ . % $ -`, starting with a letter or digit. Not `root`, `admin`, `mysql.sys`, `mysql.session`, `mysql.infoschema` | Application account name |
| `MYSQL_USER_DB` | none | Up to 64 characters: letters, digits, `_ % $ -`, starting with a letter or digit. Not `mysql`, `sys`, `performance_schema`, `information_schema` | Database created for that account |
| `MYSQL_USER_PASS` | none | One non-empty line | Application account password |
| `MYSQL_USER_PASS_FILE` | none | As for `MYSQL_ADMIN_PASS_FILE` | Same, read from a file |

- A fresh volume needs exactly one of `MYSQL_ADMIN_PASS` or
  `MYSQL_ADMIN_PASS_FILE`.
- An application account needs `MYSQL_USER_NAME`, `MYSQL_USER_DB` and exactly
  one of the two password settings.
- `admin` can connect only from inside the container. The application account
  is limited to `localhost` when `MYSQL_BIND_ADDRESS` is a loopback address,
  and can connect from any host (`%`) otherwise.
- `CREATE_MYSQL_BASIC_USER_AND_DB` is not supported.

The four password variables are removed from the environment before Apache
and PHP start, on every boot. `getenv()` does not return them, so give your
application its database credentials in its own configuration.

This is not a security boundary. Docker gives the container's full environment
to every health check and `docker exec` process, and PHP runs as the same user,
so it could read theirs while they run. It can also read password
files mounted into the container. Use the application account in your code,
never `admin`.

### Server settings

Read at every start.

| Variable | Default | Accepted values | Effect |
| --- | --- | --- | --- |
| `APACHE_ROOT` | `/app` | Absolute path to a readable directory at or below `/app` | Document root. Symlinks are resolved first |
| `APACHE_TLS_ENABLED` | `0` | `0` or `1` | Serve HTTPS on 8443 and redirect port 8080 to HTTPS |
| `APACHE_TLS_CERT_FILE` | none | Readable certificate file | Required when TLS is on |
| `APACHE_TLS_KEY_FILE` | none | Readable private key matching the certificate | Required when TLS is on |
| `MYSQL_BIND_ADDRESS` | `127.0.0.1` | Literal IPv4 or IPv6 address, not IPv4-mapped IPv6 | Address MySQL listens on, such as `0.0.0.0` |
| `MYSQL_USE_NATIVE_AIO` | `1` | `0` or `1` | `0` turns off Linux native AIO, for hosts that run out of AIO slots |

### PHP settings

| Variable | Default | Accepted values | Effect |
| --- | --- | --- | --- |
| `PHP_UPLOAD_MAX_FILESIZE` | `10M` | Digits with optional `K`, `M` or `G` | `upload_max_filesize` |
| `PHP_POST_MAX_SIZE` | `10M` | Digits with optional `K`, `M` or `G` | `post_max_size` |
| `PHP_MEMORY_LIMIT` | PHP's own, `128M` | Digits with optional `K`, `M` or `G`, or `-1` for no limit | `memory_limit`, for web requests and the command line. From 1.3.0 |
| `PHP_TIMEZONE` | `Europe/London` | Timezone name known to PHP | `date.timezone`. MySQL stays on UTC |
| `PHP_USER_OVERRIDES_DISABLED` | `0` | `0` or `1` | `1` ignores `/etc/docker-lamp/php/conf.d` |
| `XDEBUG_ENABLED` | `0` | `0` or `1` | `1` loads Xdebug for Apache and the CLI. Not available for PHP 8.6 yet |
| `XDEBUG_MODE`, `XDEBUG_CONFIG` | Xdebug's own | See [Xdebug settings](https://xdebug.org/docs/all_settings) | Configure Xdebug when enabled |

Your `.ini` files load after the values above, so they override them.

`RUNTIME_UID`, `RUNTIME_GID`, `RUNTIME_PRIVILEGED_COMPAT` and
`RUNTIME_ALLOW_ROOT` are rejected. Setting any of them stops startup.

## Ports

| Container port | Use | Notes |
| --- | --- | --- |
| `8080` | HTTP | Publish as `-p 127.0.0.1:8080:8080` |
| `8443` | HTTPS | Only when `APACHE_TLS_ENABLED=1` |
| `3306` | MySQL | Loopback only by default. Publishing it also needs `MYSQL_BIND_ADDRESS` and a remote-capable account |

## Mounts and volumes

| Container path | Access | Purpose |
| --- | --- | --- |
| `/app` | Read-only is fine | Your application |
| `/var/lib/mysql` | Writable volume | Databases. Never share between running containers |
| `/docker-entrypoint-initdb.d` | Read-only, optional | `.sql`, `.sql.gz` or executable files, run once in filename order on an empty volume |
| `/etc/docker-lamp/php/conf.d` | Read-only, optional | Extra PHP `.ini` files |
| `/run/lamp`, `/run/mysql`, `/tmp` | Writable | Runtime files. Mount as tmpfs with `uid=1000,gid=1000` when the root filesystem is read-only |

The container runs as UID:GID `1000:1000` and never changes ownership of your
files. Directories that PHP writes to need their own writable mounts. See
[directory permissions](../examples/README.md#directory-permissions).

Executable import files receive `MYSQL_INIT_DEFAULTS_FILE`, a MySQL option
file for the `admin` account. Use it as
`mysql --defaults-extra-file="$MYSQL_INIT_DEFAULTS_FILE"`.

Stop with at least a 75 second timeout (`--stop-timeout 75` or
`stop_grace_period: 75s`) so MySQL can shut down cleanly.

MySQL's binary logs, a second copy of recent changes, are kept in the
database volume for three days.

## Files that are never served

Apache returns an error for any path containing a file or folder that starts
with a dot, such as `.git`, except `.well-known`. It also refuses `.phtml` and
`.phar` files. Other files under `APACHE_ROOT` are public, so point it at your
application's public folder rather than the whole project.

## Adding a database account later

The `MYSQL_USER_*` variables only apply to an empty volume. For an existing
one, open a MySQL prompt with your admin password:

```bash
docker exec -it docker-lamp mysql \
  --protocol=socket --socket=/run/mysql/mysqld.sock -uadmin -p
```

Then create the account and give it access to one existing database:

```sql
CREATE USER 'my_app'@'localhost' IDENTIFIED BY 'choose-another-password';
GRANT ALL PRIVILEGES ON my_application.* TO 'my_app'@'localhost';
```

Connect from PHP with the host `localhost`.

## Commands in the image

| Command | Use |
| --- | --- |
| `docker-lamp-healthcheck` | Check that Apache and MySQL answer |
| `docker-lamp-backup --database NAME` | Write a SQL dump of one database to stdout |
| `docker-lamp-restore --database NAME [--input FILE]` | Load SQL into an existing database from stdin or a file |
| `php` | PHP CLI with the same configuration as Apache |
| `composer` | Composer |
| `mysql`, `mysqladmin`, `mysqldump` | MySQL client tools |
| `supervisorctl` | For example `supervisorctl status` or `supervisorctl restart apache2` |

Run them with `docker exec CONTAINER ...`. Backup and restore use the `admin`
account and read `MYSQL_ADMIN_PASS` or `MYSQL_ADMIN_PASS_FILE`, exactly one.
Restore runs the SQL as `admin` and is not transactional, so use only trusted
dumps. Adminer is at `/adminer/`.

## PHP extensions

`apcu` `bcmath` `calendar` `curl` `exif` `gd` `gettext` `gmp` `intl`
`mbstring` `mysqli` `openssl` `pcntl` `pdo_mysql` `pdo_sqlite` `soap`
`sockets` `sodium` `sqlite3` `xml` `zip` and OPcache, along with PHP's
default extensions. `pcntl` works only on the command line, not in web
requests. `xdebug` is included but not loaded unless
`XDEBUG_ENABLED=1`. The PHP 8.6 image has no `xdebug`, because no stable release
supports it yet.

There is no mail server in the image, so PHP's `mail()` does not work. Send
mail through an SMTP library or your CMS's SMTP settings.

### Adding an extension

Build a small image of your own on top of this one. This Dockerfile adds
[redis](https://pecl.php.net/package/redis) from PECL:

```dockerfile
FROM mattrayner/lamp:latest-2404-php8.5

USER root
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends autoconf build-essential; \
    curl -fsSL --output /tmp/redis.tgz https://pecl.php.net/get/redis-6.4.0.tgz; \
    echo 'd57629a0f312a0b5e6ff7c8b68c57774c743904682ee0e7ac13a2f050cd1a97a  /tmp/redis.tgz' | sha256sum -c -; \
    tar -xzf /tmp/redis.tgz -C /tmp; \
    cd /tmp/redis-6.4.0; \
    phpize; \
    ./configure; \
    make -j"$(nproc)"; \
    make install; \
    echo 'extension=redis.so' > /opt/php/etc/conf.d/30-redis.ini; \
    apt-get purge -y --auto-remove autoconf build-essential; \
    rm -rf /tmp/* /var/lib/apt/lists/*
USER 1000:1000
```

Build it with `docker build -t my-lamp .`, use `my-lamp` in place of the
image name, and check it with `docker exec CONTAINER php -m`.

- For another extension, change the name, version and SHA-256. Get the
  checksum by downloading the file and running `sha256sum` on it.
- Some extensions need a library too. Install its `-dev` package with the
  build tools, and keep the library itself installed.
- Always end with `USER 1000:1000`. The container refuses to start as root.
- Rebuild when you change the PHP version. An extension works only with the
  PHP branch it was built for.
- Ubuntu's own `php-*` packages do not work here, because PHP is built from
  source.

## Apache modules

These work in `.htaccess` as well as Apache's defaults: `rewrite`, and from
1.3.0 `headers` and `expires`. To enable another, run
`a2enmod NAME` in your own image between `USER root` and `USER 1000:1000`.

## Health status

The image's `HEALTHCHECK` runs `docker-lamp-healthcheck` every 30 seconds
(every 2 seconds during the start period), with a 10 second timeout, 3
retries and a 300 second start period. It requests a static file that only
the container itself can reach and pings MySQL without credentials. It does
not run your application code.

| Status | Meaning |
| --- | --- |
| `starting` | Within the start period and not yet passed |
| `healthy` | Apache and MySQL both answer |
| `unhealthy` | Three checks in a row failed |

Read it with `docker inspect --format '{{.State.Health.Status}}' CONTAINER`.
Docker does not restart an unhealthy container by itself. Kubernetes ignores
the image's `HEALTHCHECK`; use a probe that runs the same command.

| Output | Cause | Fix |
| --- | --- | --- |
| `healthy` | Both services answer | None |
| `unhealthy: Apache did not answer on port 8080` | Apache is not up | Read `docker logs` |
| `unhealthy: Apache returned HTTP <status> for the health file` | Apache answered with something other than 200 | Check custom Apache configuration |
| `unhealthy: MySQL did not answer on its socket` | MySQL is not up | Read `docker logs` |

## Troubleshooting

Start with `docker logs CONTAINER`. Most startup errors begin with
`docker-lamp runtime error:`. MySQL setting errors continue with
`MySQL configuration:`. The tables omit those prefixes. `<NAME>` stands for
the variable or path named in the message.

### Startup checks

| Message | Cause | Fix |
| --- | --- | --- |
| `the container must run as UID:GID 1000:1000` | Started with another `--user` | Remove `--user` or set `1000:1000` |
| `<NAME> is not supported; the runtime identity is fixed at 1000:1000` | A `RUNTIME_*` variable is set | Unset it |
| `/app must be a readable directory` | UID 1000 cannot read the mount | Fix permissions or file sharing on the host |
| `/var/lib/mysql must be a writable volume prepared for 1000:1000` | Volume or directory not writable by UID 1000 | Use a new named volume, or grant UID 1000 write access on the host |
| `<path> must be a writable runtime mount prepared for 1000:1000` | `/run/lamp`, `/run/mysql` or `/tmp` is not writable | Add a tmpfs with `uid=1000,gid=1000` |
| `APACHE_ROOT must be an absolute path below /app` | Relative path | Use a path such as `/app/public` |
| `APACHE_ROOT must name a readable directory below /app` | Path does not exist | Create it or correct the value |
| `APACHE_ROOT must be below /app` | Path, or its symlink target, is outside `/app` | Keep the document root inside `/app` |
| `APACHE_ROOT contains unsupported characters` | Line break, double quote, backslash or `${` in the path | Rename the directory |
| `APACHE_ROOT must be a readable directory` | Not a directory, or no read or execute permission | Fix the path or permissions |
| `<NAME> must be 0 or 1` | Another value in an on/off setting | Use `0` or `1` |
| `/etc/docker-lamp/php/conf.d must be a readable directory` | Override mount is unreadable or not a directory | Fix permissions, or set `PHP_USER_OVERRIDES_DISABLED=1` |
| `XDEBUG_ENABLED=1 is not available: no Xdebug release supports PHP 8.6 yet` | The image was built without Xdebug | Remove `XDEBUG_ENABLED`, or use a PHP 8.5 tag to debug |
| `PHP Xdebug configuration is unavailable` | `/etc/docker-lamp/php/xdebug-enabled` is missing or unreadable | Do not mount over `/etc/docker-lamp/php`; mount only `conf.d` |
| `<NAME> must be a PHP size such as 10M` | Bad `PHP_UPLOAD_MAX_FILESIZE` or `PHP_POST_MAX_SIZE` | Use digits with optional `K`, `M` or `G` |
| `PHP_MEMORY_LIMIT must be a PHP size such as 256M, or -1 for no limit` | Bad value | Use digits with optional `K`, `M` or `G`, or `-1` |
| `PHP_TIMEZONE must be a timezone name such as Europe/London` | Unsupported characters | Use a timezone name |
| `PHP_TIMEZONE is not a timezone known to PHP` | Unknown timezone | Use a name from [PHP's list](https://www.php.net/manual/en/timezones.php) |
| `generated Apache configuration is invalid` | `apache2 -t` rejected the configuration | Check custom Apache configuration and mounted files |

### TLS

| Message | Cause | Fix |
| --- | --- | --- |
| `APACHE_TLS_CERT_FILE must be set when APACHE_TLS_ENABLED=1` | Missing setting | Set the certificate path |
| `APACHE_TLS_KEY_FILE must be set when APACHE_TLS_ENABLED=1` | Missing setting | Set the key path |
| `APACHE_TLS_CERT_FILE must name a readable regular file` | Missing or unreadable for UID 1000 | Fix the mount or permissions |
| `APACHE_TLS_KEY_FILE must name a readable regular file` | Missing or unreadable for UID 1000 | Fix the mount or permissions |
| `TLS file paths contain unsupported characters` | Line break, double quote, backslash or `${` in a path | Rename the file |
| `APACHE_TLS_CERT_FILE is not a valid certificate` | OpenSSL cannot parse it | Supply a PEM certificate |
| `APACHE_TLS_KEY_FILE is not a valid private key` | OpenSSL cannot parse it | Supply an unencrypted private key |
| `TLS certificate and private key do not match` | Different key pair | Use the key that belongs to the certificate |

### MySQL settings

| Message | Cause | Fix |
| --- | --- | --- |
| `exactly one of <NAME> or <NAME>_FILE must be set` | Neither or both set. Also from backup and restore | Set one |
| `<NAME> must not be empty` | Empty password | Set a value |
| `<NAME>_FILE must name a readable regular file` | Missing or unreadable for UID 1000 | Fix the mount or permissions |
| `<NAME>_FILE must not name an empty file` | Empty file | Put the password in it |
| `<NAME>/<NAME>_FILE must contain exactly one line` | Newline or carriage return inside the value | Use one line with Unix line endings |
| `<NAME>_FILE must not contain NUL bytes` | Binary or UTF-16 file | Save as UTF-8 text |
| `MYSQL_BIND_ADDRESS must be a supported non-mapped literal IPv4 or IPv6 address` | Hostname or mapped address | Use an address such as `127.0.0.1` or `0.0.0.0` |
| `an application account requires non-empty MYSQL_USER_NAME and MYSQL_USER_DB` | Partial `MYSQL_USER_*` settings | Set name, database and password, or none |
| `CREATE_MYSQL_BASIC_USER_AND_DB is not supported; provide the complete MYSQL_USER_* contract` | Old variable is set | Remove it |
| `MYSQL_USER_NAME contains unsupported characters or exceeds MySQL length limits` | Invalid name | See the table of accepted values |
| `MYSQL_USER_NAME is reserved` | Reserved name | Choose another |
| `MYSQL_USER_DB contains unsupported database identifier syntax or exceeds MySQL length limits` | Invalid name. Also from backup and restore | See the table of accepted values |
| `MYSQL_USER_DB is reserved` | System database. Also from backup and restore | Choose another |

### Initialization and volume state

| Message | Cause | Fix |
| --- | --- | --- |
| `/docker-entrypoint-initdb.d must be a readable searchable directory` | Bad mount or permissions | Make it a directory UID 1000 can read |
| `initialization imports must be regular single-line filenames` | A subdirectory or odd entry in the import directory | Keep only regular files there |
| `SQL initialization import is not readable` | Permissions | Make the file readable by UID 1000 |
| `compressed SQL initialization import is not readable` | Permissions | Make the file readable by UID 1000 |
| `compressed SQL initialization import is invalid` | Corrupt gzip file | Compress it again |
| `initialization import must be .sql, .sql.gz, or a readable executable file` | Another file type, or a script without execute permission | `chmod +x` the script or remove the file |
| `validated initialization import became unavailable` | File changed during startup | Keep imports unchanged while starting, then use a new volume |
| `MySQL did not become ready within 60 seconds` | Temporary server did not start | Read the MySQL log lines above it |
| `MySQL initialization did not complete; preserving initializing lifecycle state` | An import or setup step failed | Fix the cause, then start with a new empty volume |
| `MySQL initialization did not produce ready lifecycle state` | State file not written | Check storage, then start with a new empty volume |
| `MySQL initialization preflight data is missing` | Files in `/run/mysql` disappeared | Check the `/run/mysql` mount |
| `docker-lamp received a termination signal during MySQL initialization` | Stopped during first start | Start with a new empty volume |
| `MySQL data directory is initializing; refusing to start an interrupted or inconsistent volume` | An earlier first start was interrupted | Keep the volume if it holds data you need. Otherwise remove it and start again. See [recovery](kubernetes.md#migration-and-recovery-lifecycle) |
| `MySQL data directory is inconsistent; refusing to start an interrupted or inconsistent volume` | Non-empty directory that is not a MySQL data directory, or a bad state file | Use an empty volume. A filesystem with `lost+found` needs a subdirectory |
| `WARNING: legacy MySQL volume has no lifecycle state; ...` | Volume created without a state file. The server starts and accounts are left alone | Back up, then restore into a new volume |

### While running and at shutdown

| Message | Cause | Fix |
| --- | --- | --- |
| `Critical service <name> did not create <pidfile>.` | `apache2` or `mysqld` failed to start. The container stops | Read the log lines above it |
| `Critical service <name> is not running.` | The service exited. The container stops | Read the log lines above it. Check memory limits |
| `docker-lamp runtime cleanup: <reason>` | Normal shutdown notice, with the reason | None for `received termination signal` |
| `docker-lamp runtime cleanup timed out; forcing process termination.` | Services did not stop within 60 seconds | Check for slow storage or long transactions |
| `MySQL did not stop gracefully within 20 seconds; forcing SIGKILL.` | MySQL was still busy | Check for long transactions, then verify your data |
| `MySQL temporary initialization server did not stop within 20 seconds; forcing termination.` | Slow first-run shutdown | Check storage speed |

### Backup and restore

| Message | Cause | Fix |
| --- | --- | --- |
| `Usage: docker-lamp-backup --database NAME` | Wrong arguments | Follow the usage line |
| `Usage: docker-lamp-restore --database NAME [--input FILE]` | Wrong arguments | Follow the usage line |
| `restore input must be a readable regular file` | Bad `--input` path. The path is inside the container | Copy the file in, or pipe it with `docker exec -i` |
| `backup target database does not exist` | Unknown database, or the `admin` login failed (see any MySQL error above) | Check the name and password |
| `restore target database does not exist` | As above | Create the database first and check the password |
