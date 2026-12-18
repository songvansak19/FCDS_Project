#!/usr/bin/env fish
# Decrypt and restore an AES-256-encrypted Moodle backup (.sql.gz.enc) into Database-VM
# Usage:
#   fcds-restore /path/to/moodle-backup-YYYYMMDD-HHMM.sql.gz.enc

set -l C_RESET (set_color normal)
set -l C_BOLD (set_color --bold)
set -l C_DIM (set_color brblack)
set -l C_CYAN (set_color --bold cyan)
set -l C_GREEN (set_color --bold green)
set -l C_YELLOW (set_color --bold yellow)
set -l C_RED (set_color --bold red)

if test (count $argv) -ne 1
    echo "Usage: fcds-restore <backup-file.sql.gz.enc>" >&2
    exit 1
end

set -l BACKUP_FILE $argv[1]
set -l KEY_FILE "$HOME/.config/fcds-backup/backup.key"
set -l DB_HOST "192.168.30.10"
set -l DB_SSH_USER "songvansak"
set -l DB_USER "dbadmin"
set -l DB_PASS "DbAdminLab2026#"
set -l DB_NAME "moodle"

if not test -f "$BACKUP_FILE"
    printf "  %s✖ ERROR%s  Backup file not found: %s\n" "$C_RED" "$C_RESET" "$BACKUP_FILE" >&2
    exit 1
end

if not test -f "$KEY_FILE"
    printf "  %s✖ ERROR%s  Missing encryption keyfile: %s\n" "$C_RED" "$C_RESET" "$KEY_FILE" >&2
    exit 1
end

echo ""
printf "%s╭──────────────────────────────────────────────────────────────╮%s\n" "$C_YELLOW" "$C_RESET"
printf "%s│%s  %s⚠  FCDS Moodle Database Restore%s                             %s│%s\n" \
    "$C_YELLOW" "$C_RESET" "$C_BOLD" "$C_RESET" "$C_YELLOW" "$C_RESET"
printf "%s╰──────────────────────────────────────────────────────────────╯%s\n" "$C_YELLOW" "$C_RESET"
printf "  %s%-13s%s %s\n" "$C_DIM" "Source File:" "$C_RESET" "$BACKUP_FILE"
printf "  %s%-13s%s %s%s%s @ %s (will be overwritten)\n" "$C_DIM" "Target DB:" "$C_RESET" "$C_BOLD" "$DB_NAME" "$C_RESET" "$DB_HOST"
echo ""

read -P "  Type 'RESTORE' to continue: " confirm
if test "$confirm" != "RESTORE"
    echo ""
    printf "  %sCancelled — no changes made.%s\n" "$C_DIM" "$C_RESET"
    echo ""
    exit 0
end

echo ""
printf "  %s[1/1]%s Decrypting & restoring into MariaDB over SSH + TLS... " "$C_CYAN" "$C_RESET"
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "file:$KEY_FILE" -in "$BACKUP_FILE" \
    | gunzip -c \
    | ssh -o BatchMode=yes "$DB_SSH_USER@$DB_HOST" \
        "mariadb --ssl --ssl-verify-server-cert=0 -h $DB_HOST -u $DB_USER -p'$DB_PASS' $DB_NAME"

if test $status -eq 0
    printf "%s✔ Restored%s\n\n" "$C_GREEN" "$C_RESET"
    printf "  %s✔ Database '%s' restored successfully!%s\n\n" "$C_GREEN" "$DB_NAME" "$C_RESET"
else
    printf "%s✖ FAILED%s\n" "$C_RED" "$C_RESET"
    printf "        %sCheck keyfile, SSH connectivity, and MariaDB status.%s\n" "$C_DIM" "$C_RESET" >&2
    exit 1
end
