<?php
// Starter page. Edit it and refresh the browser.
$mysql = @stream_socket_client('unix:///run/mysql/mysqld.sock', $errno, $error, 2);
?>
<!doctype html>
<meta charset="utf-8">
<title>Docker-LAMP</title>
<h1>Hello from Docker-LAMP</h1>
<p>PHP <?= htmlspecialchars(PHP_VERSION) ?></p>
<p>MySQL: <?= $mysql ? 'accepting connections' : 'not answering' ?></p>
<p><a href="/adminer/">Open Adminer</a> (user <code>admin</code>)</p>
