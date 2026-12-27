<?php
declare(strict_types=1);

/**
 * AVA Smart Building - Hardened Remote Discovery & Heartbeat Gateway
 *
 * Security model:
 * 1. Tokens are NEVER stored in plaintext; only SHA-256 hashes are stored/compared via hash_equals().
 * 2. Per-house isolation: X-House-Id + X-House-Token can ONLY write/read that exact house_id.
 * 3. Public GET (without per-house credentials) returns ONLY the public remote tunnel URL,
 *    never exposing any house's private local_url or metadata.
 * 4. Strict input validation on house_id, private local_url, and HTTPS tunnel url.
 * 5. Data file is protected with a PHP exit header so direct HTTP access returns 403.
 */

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store, private');
header('X-Content-Type-Options: nosniff');

// ---------------------------------------------------------------------------
// Configuration: set SHA-256 hash of your AVA_DISCOVERY_KEY and per-house tokens
// Example to generate hash in PHP / shell:
//   php -r "echo hash('sha256', 'YOUR_RAW_KEY');"
// ---------------------------------------------------------------------------
const ADMIN_KEY_HASH = 'REPLACE_WITH_SHA256_OF_AVA_DISCOVERY_KEY';
const STORE_FILE = __DIR__ . '/ava_gateway_store.json.php';
const STORE_LOCK_FILE = __DIR__ . '/ava_gateway_store.lock';
const STORE_GUARD = "<?php http_response_code(403); exit; /*\n";
const STORE_FOOTER = "\n*/";
const MAX_REQUEST_BYTES = 16384;

// Optional pre-provisioned house token hashes (house_id => sha256(discovery_token))
// Additional houses can also be provisioned securely using X-AVA-Key (action=provision_house).
const STATIC_HOUSE_TOKEN_HASHES = [
    // 'floor1' => 'sha256_hex_here',
];

function respond(int $status, array $payload): void
{
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function get_header_ci(string $name): string
{
    $key = 'HTTP_' . strtoupper(str_replace('-', '_', $name));
    if (isset($_SERVER[$key]) && is_string($_SERVER[$key])) {
        return trim($_SERVER[$key]);
    }
    if (function_exists('getallheaders')) {
        foreach (getallheaders() as $k => $v) {
            if (strcasecmp((string)$k, $name) === 0 && is_string($v)) {
                return trim($v);
            }
        }
    }
    return '';
}

function is_valid_house_id(string $id): bool
{
    return (bool)preg_match('/^[a-z0-9][a-z0-9_-]{1,31}$/', $id);
}

function has_forbidden_php_markers(string $val): bool
{
    return str_contains($val, '*/') || str_contains($val, '/*') || str_contains($val, '<?') || str_contains($val, '?>');
}

function is_private_rfc1918_or_loopback_ipv4(string $ip): bool
{
    if ($ip === '127.0.0.1') {
        return true;
    }
    $long = ip2long($ip);
    if ($long === false) {
        return false;
    }
    $u = (int)sprintf('%u', $long);
    // 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16
    return ($u >= 167772160 && $u <= 184549375)
        || ($u >= 2886729728 && $u <= 2887778303)
        || ($u >= 3232235520 && $u <= 3232301055);
}

function is_valid_local_url(string $url): bool
{
    if ($url === '' || strlen($url) > 256 || preg_match('/[\s\x00-\x1f\x7f]/', $url) || has_forbidden_php_markers($url)) {
        return false;
    }
    $parts = parse_url($url);
    if (!is_array($parts) || ($parts['scheme'] ?? '') !== 'http') {
        return false;
    }
    if (isset($parts['user']) || isset($parts['pass']) || isset($parts['query']) || isset($parts['fragment'])) {
        return false;
    }
    $path = (string)($parts['path'] ?? '');
    if ($path !== '' && $path !== '/') {
        return false;
    }
    $host = strtolower((string)($parts['host'] ?? ''));
    if ($host === '') {
        return false;
    }
    $port = (int)($parts['port'] ?? 80);
    if ($port < 1024 || $port > 65535) {
        return false;
    }
    if ($host === 'localhost' || (str_ends_with($host, '.local') && preg_match('/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9-]+)*\.local$/', $host))) {
        return true;
    }
    if (!filter_var($host, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4)) {
        return false;
    }
    return is_private_rfc1918_or_loopback_ipv4($host);
}

function is_valid_tunnel_url(string $url): bool
{
    if ($url === '' || strlen($url) > 256 || preg_match('/[\s\x00-\x1f\x7f]/', $url) || has_forbidden_php_markers($url)) {
        return false;
    }
    $parts = parse_url($url);
    if (!is_array($parts) || ($parts['scheme'] ?? '') !== 'https') {
        return false;
    }
    if (isset($parts['user']) || isset($parts['pass']) || isset($parts['query']) || isset($parts['fragment'])) {
        return false;
    }
    $path = (string)($parts['path'] ?? '');
    if ($path !== '' && $path !== '/') {
        return false;
    }
    $host = strtolower((string)($parts['host'] ?? ''));
    if ($host === '' || $host === 'localhost' || str_ends_with($host, '.local')) {
        return false;
    }
    if (filter_var($host, FILTER_VALIDATE_IP)) {
        return filter_var(
            $host,
            FILTER_VALIDATE_IP,
            FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE
        ) !== false;
    }
    return (bool)preg_match('/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/', $host);
}

function with_store_lock(callable $callback): mixed
{
    $lockFp = @fopen(STORE_LOCK_FILE, 'cb');
    if (!$lockFp) {
        return $callback();
    }
    flock($lockFp, LOCK_EX);
    try {
        return $callback();
    } finally {
        flock($lockFp, LOCK_UN);
        fclose($lockFp);
    }
}

function load_store(): array
{
    $default = ['tunnel_url' => '', 'tunnel_updated_at' => 0, 'houses' => []];
    if (!file_exists(STORE_FILE)) {
        return $default;
    }
    $raw = @file_get_contents(STORE_FILE);
    if ($raw === false) {
        return $default;
    }
    if (str_starts_with($raw, STORE_GUARD)) {
        $raw = substr($raw, strlen(STORE_GUARD));
    }
    if (str_ends_with($raw, STORE_FOOTER)) {
        $raw = substr($raw, 0, -strlen(STORE_FOOTER));
    }
    $decoded = json_decode(trim($raw), true);
    if (!is_array($decoded)) {
        return $default;
    }
    if (!isset($decoded['houses']) || !is_array($decoded['houses'])) {
        $decoded['houses'] = [];
    }
    return $decoded;
}

function save_store(array $store): bool
{
    $json = json_encode($store, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE);
    if ($json === false || has_forbidden_php_markers($json)) {
        return false;
    }
    $tmp = STORE_FILE . '.tmp.' . bin2hex(random_bytes(4));
    $fp = @fopen($tmp, 'wb');
    if (!$fp) {
        return false;
    }
    fwrite($fp, STORE_GUARD . $json . STORE_FOOTER);
    fflush($fp);
    fclose($fp);
    return @rename($tmp, STORE_FILE);
}

function is_admin_authenticated(string $avaKey): bool
{
    if ($avaKey === '' || ADMIN_KEY_HASH === '' || str_starts_with(ADMIN_KEY_HASH, 'REPLACE_')) {
        return false;
    }
    return hash_equals(strtolower(ADMIN_KEY_HASH), hash('sha256', $avaKey));
}

function verify_house_token(array $store, string $houseId, string $rawToken): bool
{
    if (!is_valid_house_id($houseId) || $rawToken === '') {
        return false;
    }
    $presentedHash = hash('sha256', $rawToken);
    if (isset(STATIC_HOUSE_TOKEN_HASHES[$houseId])) {
        return hash_equals(strtolower((string)STATIC_HOUSE_TOKEN_HASHES[$houseId]), $presentedHash);
    }
    $storedHash = (string)($store['houses'][$houseId]['token_hash'] ?? '');
    if ($storedHash === '') {
        return false;
    }
    return hash_equals(strtolower($storedHash), $presentedHash);
}

$method = strtoupper($_SERVER['REQUEST_METHOD'] ?? 'GET');
$store = load_store();

$avaKey = get_header_ci('X-AVA-Key');
$houseId = strtolower(get_header_ci('X-House-Id'));
$houseToken = get_header_ci('X-House-Token');

if ($method === 'GET') {
    // Authenticated per-house read: returns ONLY that house's local_url
    if ($houseId !== '' || $houseToken !== '') {
        if (!verify_house_token($store, $houseId, $houseToken)) {
            respond(401, ['ok' => false, 'error' => 'INVALID_HOUSE_CREDENTIALS']);
        }
        $record = $store['houses'][$houseId] ?? [];
        respond(200, [
            'ok' => true,
            'house_id' => $houseId,
            'local_url' => (string)($record['local_url'] ?? ''),
            'timestamp' => (float)($record['timestamp'] ?? 0),
            'updated_at' => (int)($record['updated_at'] ?? 0),
            'url' => (string)($store['tunnel_url'] ?? ''),
        ]);
    }

    // Public discovery GET: returns ONLY the remote tunnel URL (zero private LAN exposure)
    respond(200, [
        'ok' => true,
        'url' => (string)($store['tunnel_url'] ?? ''),
        'updated_at' => (int)($store['tunnel_updated_at'] ?? 0),
    ]);
}

if ($method === 'POST') {
    $rawBody = file_get_contents('php://input', false, null, 0, MAX_REQUEST_BYTES + 1);
    if ($rawBody !== false && strlen($rawBody) > MAX_REQUEST_BYTES) {
        respond(413, ['ok' => false, 'error' => 'PAYLOAD_TOO_LARGE']);
    }
    $data = json_decode($rawBody ?: '{}', true);
    if (!is_array($data)) {
        respond(400, ['ok' => false, 'error' => 'INVALID_JSON']);
    }

    $isAdmin = is_admin_authenticated($avaKey);
    $action = strtolower(trim((string)($data['action'] ?? '')));

    with_store_lock(function () use ($action, $isAdmin, $data, $houseId, $houseToken): void {
        $store = load_store();

        // Admin-only: provision or rotate per-house token hash
        if ($action === 'provision_house') {
            if (!$isAdmin) {
                respond(401, ['ok' => false, 'error' => 'ADMIN_AUTH_REQUIRED']);
            }
            $targetId = strtolower(trim((string)($data['house_id'] ?? '')));
            $rawNewToken = trim((string)($data['house_token'] ?? ''));
            if (!is_valid_house_id($targetId) || strlen($rawNewToken) < 16) {
                respond(422, ['ok' => false, 'error' => 'INVALID_HOUSE_OR_TOKEN']);
            }
            if (!isset($store['houses'][$targetId])) {
                $store['houses'][$targetId] = [];
            }
            $store['houses'][$targetId]['token_hash'] = hash('sha256', $rawNewToken);
            $store['houses'][$targetId]['updated_at'] = time();
            if (!save_store($store)) {
                respond(500, ['ok' => false, 'error' => 'STORE_WRITE_FAILED']);
            }
            respond(200, ['ok' => true, 'house_id' => $targetId, 'provisioned' => true]);
        }

        // Per-house heartbeat update (ONLY writes that house's own local_url)
        $bodyHouseId = strtolower(trim((string)($data['house_id'] ?? '')));
        if ($houseId !== '' || $bodyHouseId !== '') {
            $targetHouse = $houseId !== '' ? $houseId : $bodyHouseId;
            if ($houseId !== '' && $bodyHouseId !== '' && $houseId !== $bodyHouseId) {
                respond(403, ['ok' => false, 'error' => 'HOUSE_ID_MISMATCH']);
            }
            if (!verify_house_token($store, $targetHouse, $houseToken)) {
                respond(401, ['ok' => false, 'error' => 'INVALID_HOUSE_TOKEN']);
            }

            $localUrl = rtrim(trim((string)($data['local_url'] ?? '')), '/');
            if (!is_valid_local_url($localUrl)) {
                respond(422, ['ok' => false, 'error' => 'INVALID_LOCAL_URL']);
            }
            $ts = isset($data['timestamp']) && is_numeric($data['timestamp']) ? (float)$data['timestamp'] : (float)time();
            $store['houses'][$targetHouse]['local_url'] = $localUrl;
            $store['houses'][$targetHouse]['timestamp'] = $ts;
            $store['houses'][$targetHouse]['updated_at'] = time();

            // Optional tunnel URL update if also admin-authenticated
            if ($isAdmin && !empty($data['url'])) {
                $tunnelUrl = rtrim(trim((string)$data['url']), '/');
                if (!is_valid_tunnel_url($tunnelUrl)) {
                    respond(422, ['ok' => false, 'error' => 'INVALID_TUNNEL_URL']);
                }
                $store['tunnel_url'] = $tunnelUrl;
                $store['tunnel_updated_at'] = time();
            }

            if (!save_store($store)) {
                respond(500, ['ok' => false, 'error' => 'STORE_WRITE_FAILED']);
            }
            respond(200, ['ok' => true, 'house_id' => $targetHouse, 'updated_at' => time()]);
        }

        // Admin tunnel URL update (backward compatible with start_cloudflare_tunnel.ps1 & run.py)
        if (!$isAdmin) {
            respond(401, ['ok' => false, 'error' => 'UNAUTHORIZED']);
        }
        $tunnelUrl = rtrim(trim((string)($data['url'] ?? '')), '/');
        if (!is_valid_tunnel_url($tunnelUrl)) {
            respond(422, ['ok' => false, 'error' => 'INVALID_TUNNEL_URL']);
        }
        $store['tunnel_url'] = $tunnelUrl;
        $store['tunnel_updated_at'] = time();
        if (!save_store($store)) {
            respond(500, ['ok' => false, 'error' => 'STORE_WRITE_FAILED']);
        }
        respond(200, ['ok' => true, 'url' => $tunnelUrl, 'updated_at' => $store['tunnel_updated_at']]);
    });
}

respond(405, ['ok' => false, 'error' => 'METHOD_NOT_ALLOWED']);
