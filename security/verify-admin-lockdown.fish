#!/usr/bin/env fish
# Automated 4-layer lockdown verification for FCDS Moodle lab.

set -l domain "zenbook-14.tail8a5773.ts.net"
set -l pub_ip (dig +short @1.1.1.1 $domain A | grep -E '^[0-9.]+$' | head -n 1)

if test -z "$pub_ip"
    echo "FAIL: Could not resolve public Funnel IP for $domain"
    exit 1
end

echo "=== FCDS 4-Layer Admin Lockdown Verification ==="
echo "Public Funnel IP: $pub_ip"
echo ""

set -l failed 0

# 1. Public Funnel student login page -> 200
set -l c1 (curl -sS -o /dev/null -w "%{http_code}" --max-time 10 --resolve "$domain:443:$pub_ip" "https://$domain/login/index.php")
if test "$c1" = "200"
    echo "[PASS] 1. Public Funnel GET /login/index.php -> HTTP $c1 (students can access)"
else
    echo "[FAIL] 1. Public Funnel GET /login/index.php -> HTTP $c1 (expected 200)"
    set failed 1
end

# 2. Public Funnel POST admin login -> 403
set -l c2 (curl -sS -o /dev/null -w "%{http_code}" --max-time 10 --resolve "$domain:443:$pub_ip" -X POST -d "username=admin&password=WrongOrRightPassword" "https://$domain/login/index.php")
if test "$c2" = "403"
    echo "[PASS] 2. Public Funnel POST admin login -> HTTP $c2 (hard-blocked)"
else
    echo "[FAIL] 2. Public Funnel POST admin login -> HTTP $c2 (expected 403)"
    set failed 1
end

# 3. Public Funnel spoofed Tailscale header -> /admin/ -> 403
set -l c3 (curl -sS -o /dev/null -w "%{http_code}" --max-time 10 --resolve "$domain:443:$pub_ip" -H "Tailscale-User-Login: songvansak19@github" "https://$domain/admin/")
if test "$c3" = "403"
    echo "[PASS] 3. Public Funnel spoofed header /admin/ -> HTTP $c3 (header stripped)"
else
    echo "[FAIL] 3. Public Funnel spoofed header /admin/ -> HTTP $c3 (expected 403)"
    set failed 1
end

# 4. Designated Tailscale Admin device -> /admin/ -> 200 or 303
set -l c4 (curl -sS -o /dev/null -w "%{http_code}" --max-time 10 "https://$domain/admin/")
if test "$c4" = "200" -o "$c4" = "303"
    echo "[PASS] 4. Tailscale Admin (songvansak19@github) /admin/ -> HTTP $c4 (allowed)"
else
    echo "[FAIL] 4. Tailscale Admin /admin/ -> HTTP $c4 (expected 200/303)"
    set failed 1
end

# 5. Direct DB port 3306 from CachyOS (192.168.56.1) -> blocked by UFW on Database-VM
if bash -c "timeout 3 bash -c '</dev/tcp/192.168.30.10/3306'" >/dev/null 2>&1
    echo "[FAIL] 5. Direct TCP 192.168.30.10:3306 from 192.168.56.1 SUCCEEDED (expected blocked)"
    set failed 1
else
    echo "[PASS] 5. Direct TCP 192.168.30.10:3306 from 192.168.56.1 -> BLOCKED"
end

echo ""
if test $failed -eq 0
    echo "ALL 5 CHECKS PASSED!"
else
    echo "SOME CHECKS FAILED — see above."
    exit 1
end
