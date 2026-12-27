<?php
declare(strict_types=1);

$release = is_readable('/etc/os-release') ? parse_ini_file('/etc/os-release') : false;
$versions = [
    'OS' => $release['PRETTY_NAME'] ?? PHP_OS_FAMILY,
    'Apache' => function_exists('apache_get_version') ? apache_get_version() : 'unknown',
    'PHP' => PHP_VERSION,
];
?>
<!doctype html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Hello World from Docker-LAMP</title>
    <style>
        body { font-family: system-ui, sans-serif; line-height: 1.5; margin: 0 auto; max-width: 48rem; padding: 2rem 1rem; }
        pre { background: #f7f7f7; border-radius: 3px; overflow: auto; padding: 1rem; }
    </style>
</head>
<body>
    <h1>Welcome to <a href="https://github.com/mattrayner/docker-lamp">Docker-LAMP</a></h1>
    <p>Mount your own files at <code>/app</code> to replace this page. Manage databases with <a href="/adminer/">Adminer</a>.</p>
    <pre><?php foreach ($versions as $name => $version) {
        echo htmlspecialchars("{$name}: {$version}"), "\n";
    } ?></pre>
</body>
</html>
