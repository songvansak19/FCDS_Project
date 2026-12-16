#!/usr/bin/env fish
# Automated 4-layer lockdown verification for the FCDS Moodle lab.

set -l domain "zenbook-14.tail8a5773.ts.net"
set -l pub_ip (dig +short @1.1.1.1 $domain A | grep -E '^[0-9.]+$' | head -n 1)

if test -z "$pub_ip"
    set_color red
    echo "FAIL: Could not resolve public Funnel IP for $domain"
    set_color normal
    exit 1
end

set_color --bold cyan
echo "================================================================"
echo "  FCDS 4-Layer Admin Lockdown Verification"
echo "================================================================"
set_color normal
echo "  Domain:           https://$domain"
echo "  Public Funnel IP: $pub_ip (simulates public internet, no Tailscale)"
echo ""

set -l passed 0
set -l failed 0

# 1. Public Funnel student login page -> 200
set -l c1 (curl -sS -o /dev/null -w "%{http_code}" --max-time 20 --resolve "$domain:443:$pub_ip" "https://$domain/login/index.php")
if test "$c1" = "200"
    set passed (math $passed + 1)
    set_color --bold green; echo "[PASS] 1. Public Student Login Page (GET /login/index.php)"
    set_color normal
    echo "       Result:   HTTP $c1 (expected 200)"
    echo "       Meaning:  Normal students on the public internet (without Tailscale) can load Moodle's login page."
else
    set failed (math $failed + 1)
    set_color --bold red; echo "[FAIL] 1. Public Student Login Page (GET /login/index.php)"
    set_color normal
    echo "       Result:   HTTP $c1 (expected 200)"
    echo "       Meaning:  Public internet users cannot reach Moodle (HTTP 000 = timeout or Funnel/VM offline)."
    set_color yellow; echo "       Fix Hint: Run 'tailscale funnel status' and '~/School/FCDS_Project/scope1-infrastructure/libvirt/start-lab.fish'."
    set_color normal
end
echo ""

# 2. Public Funnel POST admin login -> 403
set -l c2 (curl -sS -o /dev/null -w "%{http_code}" --max-time 20 --resolve "$domain:443:$pub_ip" -X POST -d "username=admin&password=WrongOrRightPassword" "https://$domain/login/index.php")
if test "$c2" = "403"
    set passed (math $passed + 1)
    set_color --bold green; echo "[PASS] 2. Public Admin Login Hard-Block (POST /login/index.php as admin)"
    set_color normal
    echo "       Result:   HTTP $c2 Forbidden (expected 403)"
    echo "       Meaning:  Moodle admin_guard.php rejected 'admin' login from a non-designated device — even with valid credentials."
else
    set failed (math $failed + 1)
    set_color --bold red; echo "[FAIL] 2. Public Admin Login Hard-Block (POST /login/index.php as admin)"
    set_color normal
    echo "       Result:   HTTP $c2 (expected 403)"
    echo "       Meaning:  A public user was NOT blocked from submitting the admin login form (HTTP 303/200 = guard bypassed or stale OPcache)."
    set_color yellow; echo "       Fix Hint: Check require_once('admin_guard.php') in config.php and run 'sudo systemctl restart apache2' on Moodle-Web-VM."
    set_color normal
end
echo ""

# 3. Public Funnel spoofed Tailscale header -> /admin/ -> 403
set -l c3 (curl -sS -o /dev/null -w "%{http_code}" --max-time 20 --resolve "$domain:443:$pub_ip" -H "Tailscale-User-Login: songvansak19@github" "https://$domain/admin/")
if test "$c3" = "403"
    set passed (math $passed + 1)
    set_color --bold green; echo "[PASS] 3. Anti-Spoofing /admin/ Guard (Forged Tailscale Header)"
    set_color normal
    echo "       Result:   HTTP $c3 Forbidden (expected 403)"
    echo "       Meaning:  Tailscale Funnel stripped the forged 'Tailscale-User-Login' header and Apache blocked /admin/ — attackers cannot fake being an Admin."
else
    set failed (math $failed + 1)
    set_color --bold red; echo "[FAIL] 3. Anti-Spoofing /admin/ Guard (Forged Tailscale Header)"
    set_color normal
    echo "       Result:   HTTP $c3 (expected 403)"
    echo "       Meaning:  /admin/ did not reject a spoofed Tailscale header from the public internet."
    set_color yellow; echo "       Fix Hint: Check <LocationMatch \"^/admin\"> in /etc/apache2/sites-available/moodle.conf on Moodle-Web-VM."
    set_color normal
end
echo ""

# 4. Designated Tailscale Admin device -> /admin/ -> 200 or 303
set -l c4 (curl -sS -o /dev/null -w "%{http_code}" --max-time 15 "https://$domain/admin/")
if test "$c4" = "200" -o "$c4" = "303"
    set passed (math $passed + 1)
    set_color --bold green; echo "[PASS] 4. Designated Tailscale Admin Access (GET /admin/ via Tailnet)"
    set_color normal
    echo "       Result:   HTTP $c4 (expected 200 or 303)"
    echo "       Meaning:  Your designated Tailscale device is recognized and allowed to access Moodle Site Administration normally."
else
    set failed (math $failed + 1)
    set_color --bold red; echo "[FAIL] 4. Designated Tailscale Admin Access (GET /admin/ via Tailnet)"
    set_color normal
    echo "       Result:   HTTP $c4 (expected 200 or 303)"
    echo "       Meaning:  Your designated Tailscale Admin device was blocked (403 = missing from allowlist; 000 = Tailscale/VM offline)."
    set_color yellow; echo "       Fix Hint: Check 'tailscale status' and the Tailscale-User-Login allowlist in moodle.conf & admin_guard.php."
    set_color normal
end
echo ""

# 5. Direct DB port 3306 from CachyOS (192.168.56.1) -> blocked by UFW on Database-VM
if bash -c "timeout 3 bash -c '</dev/tcp/192.168.30.10/3306'" >/dev/null 2>&1
    set failed (math $failed + 1)
    set_color --bold red; echo "[FAIL] 5. Database Network & UFW Isolation (TCP 192.168.30.10:3306)"
    set_color normal
    echo "       Result:   TCP connection ACCEPTED from 192.168.56.1 (expected BLOCKED)"
    echo "       Meaning:  MariaDB port 3306 is reachable from outside Moodle-Web-VM (192.168.20.10)."
    set_color yellow; echo "       Fix Hint: Run 'sudo ufw status verbose' on Database-VM and allow 3306 ONLY from 192.168.20.10."
    set_color normal
else
    set passed (math $passed + 1)
    set_color --bold green; echo "[PASS] 5. Database Network & UFW Isolation (TCP 192.168.30.10:3306)"
    set_color normal
    echo "       Result:   Connection BLOCKED / Timed Out (expected BLOCKED)"
    echo "       Meaning:  Database-VM UFW blocks direct MariaDB access from everywhere except Moodle-Web-VM (192.168.20.10)."
end
echo ""

set_color --bold cyan
echo "================================================================"
if test $failed -eq 0
    set_color --bold green
    echo "  SUMMARY: $passed/5 checks PASSED — 4-Layer Admin Lockdown is SECURE!"
    set_color --bold cyan
    echo "================================================================"
    set_color normal
else
    set_color --bold red
    echo "  SUMMARY: $passed/5 passed, $failed FAILED — review Fix Hints above."
    set_color --bold cyan
    echo "================================================================"
    set_color normal
    exit 1
end
