<?php
// FCDS Project: Enforce Tailscale-designated Admin access and hard-block public admin login.
// Included from /var/www/html/moodle/config.php before lib/setup.php.

if (PHP_SAPI === 'cli' || (defined('CLI_SCRIPT') && CLI_SCRIPT)) {
    return;
}

$allowedAdminLogins = [
    'songvansak19@github',
    'kagekishi@github',
    'sakvansong059@gmail.com',
    'sreuvisal95@gmail.com',
    "sarimsereyboth@gmail.com",
];
$tsLogin = strtolower(trim((string)($_SERVER['HTTP_TAILSCALE_USER_LOGIN'] ?? '')));
$isDesignatedAdminDevice = (
    ($_SERVER['REMOTE_ADDR'] ?? '') === '192.168.56.1' &&
    in_array($tsLogin, $allowedAdminLogins, true)
);

if (!$isDesignatedAdminDevice) {
    // Strip Site Administrator privileges on every non-designated request.
    $CFG->siteadmins = '';

    // Hard-block any attempt to log in as admin (by username or email) from non-designated devices.
    $reqPath = parse_url($_SERVER['REQUEST_URI'] ?? '', PHP_URL_PATH) ?? '';
    $isLoginPost = (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') && (
        str_ends_with($reqPath, '/login/index.php') ||
        str_ends_with($_SERVER['SCRIPT_NAME'] ?? '', '/login/index.php')
    );

    if ($isLoginPost) {
        $loginInput = strtolower(trim((string)($_POST['username'] ?? '')));
        $isAdminTarget = ($loginInput === 'admin');

        // Also block if someone types the admin account's email address instead of "admin".
        if (!$isAdminTarget && $loginInput !== '' && str_contains($loginInput, '@')) {
            $dbPort = (int)($CFG->dboptions['dbport'] ?? 3306);
            $mysqli = mysqli_init();
            if ($mysqli) {
                $caPath = $CFG->dboptions['sslca'] ?? '/etc/ssl/certs/moodle-db-ca.pem';
                $flags = 0;
                if (is_readable($caPath)) {
                    $mysqli->ssl_set(null, null, $caPath, null, null);
                    $flags = MYSQLI_CLIENT_SSL;
                }
                if (@$mysqli->real_connect($CFG->dbhost, $CFG->dbuser, $CFG->dbpass, $CFG->dbname, $dbPort, null, $flags)) {
                    $prefix = $CFG->prefix ?? 'mdl_';
                    $stmt = $mysqli->prepare(
                        "SELECT username FROM {$prefix}user WHERE LOWER(email) = ? AND deleted = 0 LIMIT 1"
                    );
                    if ($stmt) {
                        $stmt->bind_param('s', $loginInput);
                        $stmt->execute();
                        $res = $stmt->get_result();
                        if ($row = $res->fetch_assoc()) {
                            if (strtolower((string)$row['username']) === 'admin') {
                                $isAdminTarget = true;
                            }
                        }
                        $stmt->close();
                    }
                    $mysqli->close();
                }
            }
        }

        if ($isAdminTarget) {
            http_response_code(403);
            header('Content-Type: text/html; charset=utf-8');
            echo '<!DOCTYPE html><html><head><title>403 Forbidden</title></head><body style="font-family:sans-serif;max-width:560px;margin:80px auto;padding:24px;border:1px solid #fca5a5;background:#fef2f2;border-radius:10px;color:#7f1d1d;">';
            echo '<h2>403 Forbidden — Admin Access Denied</h2>';
            echo '<p>Administrator login is restricted to <strong>Tailscale-designated Admin devices</strong> only.</p>';
            echo '<p>Even with valid credentials, non-designated devices cannot log in as <code>admin</code>.</p>';
            echo '<p><a href="/login/index.php">Return to Student Login</a></p>';
            echo '</body></html>';
            exit;
        }
    }
}
