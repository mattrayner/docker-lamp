<?php
declare(strict_types=1);

// Adminer still validates and authenticates every submitted credential. This
// wrapper only supplies a convenient local database host when none is chosen.
if (!isset($_GET['server']) || $_GET['server'] === '') {
    $_GET['server'] = 'localhost';
}

// Only a login form submits auth[]. Never create it for other POST requests:
// Adminer would treat SQL execution and exports as a new login (issue #146).
if (is_array($_POST['auth'] ?? null) && ($_POST['auth']['server'] ?? '') === '') {
    $_POST['auth']['server'] = 'localhost';
}

require __DIR__ . '/adminer.php';
