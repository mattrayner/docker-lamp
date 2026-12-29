<?php
declare(strict_types=1);

header('Content-Type: text/plain; charset=UTF-8');

/** @param callable(): bool $check */
function report_check(string $name, callable $check): bool
{
    try {
        $passed = $check();
    } catch (Throwable) {
        $passed = false;
    }

    echo $name . '=' . ($passed ? 'ok' : 'failed') . "\n";
    return $passed;
}

$passed = true;
echo 'upload_max_filesize=' . ini_get('upload_max_filesize') . "\n";
echo 'post_max_size=' . ini_get('post_max_size') . "\n";
echo 'memory_limit=' . ini_get('memory_limit') . "\n";
echo 'timezone=' . ini_get('date.timezone') . "\n";
echo 'xdebug=' . (extension_loaded('xdebug') ? 'enabled' : 'disabled') . "\n";

$passed = report_check('apcu', static function (): bool {
    $key = 'docker_lamp_apcu_' . bin2hex(random_bytes(8));
    return apcu_enabled() && apcu_store($key, 'stored-value') && apcu_fetch($key) === 'stored-value';
}) && $passed;

$passed = report_check('curl', static function (): bool {
    $handle = curl_init('http://127.0.0.1:8080/static-check.txt');
    curl_setopt_array($handle, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 3,
        CURLOPT_TIMEOUT => 5,
    ]);
    $body = curl_exec($handle);
    $status = curl_getinfo($handle, CURLINFO_RESPONSE_CODE);
    curl_close($handle);

    return $status === 200 && $body === "docker-lamp static fixture\n";
}) && $passed;

$passed = report_check('gd', static function (): bool {
    $image = imagecreatetruecolor(2, 3);
    ob_start();
    imagepng($image);
    $png = ob_get_clean();
    imagedestroy($image);
    $parsed = imagecreatefromstring($png);
    $valid = imagesx($parsed) === 2 && imagesy($parsed) === 3;
    imagedestroy($parsed);

    return $valid;
}) && $passed;

$passed = report_check('mbstring', static function (): bool {
    return mb_strlen('😀 café', 'UTF-8') === 6 && mb_strtoupper('é', 'UTF-8') === 'É';
}) && $passed;

$passed = report_check('intl', static function (): bool {
    $formatter = new NumberFormatter('de_DE', NumberFormatter::DECIMAL);
    return $formatter->format(1234.5) === '1.234,5'
        && Normalizer::normalize("e\u{301}") === "\u{e9}"
        && transliterator_transliterate('Any-Latin; Latin-ASCII', 'Žluťoučký') === 'Zlutoucky';
}) && $passed;

$passed = report_check('bcmath', static fn (): bool => bcadd('0.1', '0.2', 1) === '0.3') && $passed;

$passed = report_check('gmp', static fn (): bool => gmp_strval(gmp_pow(2, 100)) === '1267650600228229401496703205376') && $passed;

$passed = report_check('sodium', static function (): bool {
    $key = sodium_crypto_secretbox_keygen();
    $nonce = random_bytes(SODIUM_CRYPTO_SECRETBOX_NONCEBYTES);
    return sodium_crypto_secretbox_open(sodium_crypto_secretbox('secret', $nonce, $key), $nonce, $key) === 'secret';
}) && $passed;

$passed = report_check('soap', static fn (): bool => (new SoapClient(null, ['location' => 'http://127.0.0.1/', 'uri' => 'urn:x'])) instanceof SoapClient) && $passed;

$passed = report_check('exif', static fn (): bool => exif_tagname(0x0110) === 'Model') && $passed;

$passed = report_check('gettext', static fn (): bool => gettext('untranslated') === 'untranslated') && $passed;

$passed = report_check('image-formats', static function (): bool {
    foreach (['imagejpeg', 'imagewebp', 'imagepng'] as $encoder) {
        ob_start();
        $encoder(imagecreatetruecolor(2, 3));
        if (imagesx(imagecreatefromstring(ob_get_clean())) !== 2) {
            return false;
        }
    }
    return (bool) (gd_info()['FreeType Support'] ?? false);
}) && $passed;

// Ubuntu releases ship different OpenSSL major versions, so exercise PHP's use
// of the library offline: key generation, signing and a certificate round trip.
$passed = report_check('https-stack', static function (): bool {
    $key = openssl_pkey_new(['private_key_type' => OPENSSL_KEYTYPE_EC, 'curve_name' => 'prime256v1']);
    $request = openssl_csr_new(['commonName' => 'localhost'], $key);
    $certificate = openssl_csr_sign($request, null, $key, 1);
    return openssl_sign('payload', $signature, $key, OPENSSL_ALGO_SHA256)
        && openssl_verify('payload', $signature, $certificate, OPENSSL_ALGO_SHA256) === 1
        && in_array('https', curl_version()['protocols'], true)
        && in_array('tls', stream_get_transports(), true);
}) && $passed;

$passed = report_check('xml', static function (): bool {
    $xml = simplexml_load_string('<root><item>✓</item></root>');
    return $xml !== false && (string) $xml->item === '✓';
}) && $passed;

$passed = report_check('zip', static function (): bool {
    $path = tempnam(sys_get_temp_dir(), 'docker-lamp-zip-');
    $zip = new ZipArchive();
    if ($zip->open($path, ZipArchive::OVERWRITE) !== true) {
        return false;
    }
    $zip->addFromString('check.txt', 'zip-content');
    $zip->close();
    $zip = new ZipArchive();
    $opened = $zip->open($path) === true;
    $contents = $opened ? $zip->getFromName('check.txt') : false;
    $zip->close();
    unlink($path);

    return $contents === 'zip-content';
}) && $passed;

$password = $_SERVER['HTTP_X_DOCKER_LAMP_TEST_ADMIN_PASSWORD'] ?? '';
$passed = report_check('mysqli', static function () use ($password): bool {
    $mysqli = mysqli_init();
    if (!$mysqli || !mysqli_real_connect($mysqli, '127.0.0.1', 'admin', $password, null, 3306)) {
        return false;
    }
    $result = mysqli_query($mysqli, 'SELECT 85 AS answer');
    $row = $result ? mysqli_fetch_assoc($result) : null;
    mysqli_close($mysqli);

    return $row !== null && $row['answer'] === '85';
}) && $passed;

$passed = report_check('pdo_mysql', static function () use ($password): bool {
    $pdo = new PDO(
        'mysql:host=127.0.0.1;port=3306',
        'admin',
        $password,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );

    return (int) $pdo->query('SELECT 85')->fetchColumn() === 85;
}) && $passed;

if (!$passed) {
    http_response_code(500);
}
