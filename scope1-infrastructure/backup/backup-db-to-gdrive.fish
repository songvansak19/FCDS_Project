#!/usr/bin/env fish
# Smart, AES-256-encrypted Moodle MariaDB backup -> Local / Google Drive (rclone)
# Usage:
#   fcds-backup                           # Local encrypted backup (shortcut)
#   backup-db-to-gdrive.fish              # Smart backup + rclone upload (skips if unchanged)
#   backup-db-to-gdrive.fish --force      # Force backup even if DB unchanged
#   backup-db-to-gdrive.fish --local-only # Dump + encrypt locally without rclone upload

set -l DB_HOST "192.168.30.10"
set -l DB_SSH_USER "songvansak"
set -l DB_USER "dbadmin"
set -l DB_PASS "DbAdminLab2026#"
set -l DB_NAME "moodle"

set -l RCLONE_REMOTE "gdrive:FCDS_Database_Backups"
set -l DRIVE_URL "https://drive.google.com/drive/folders/1PzSV2QTwiQZ4ubWj_pRQGIqQOk5xx0Xm"
set -l KEEP_COUNT 7

set -l KEY_FILE "$HOME/.config/fcds-backup/backup.key"
set -l STATE_DIR "$HOME/.local/state/fcds-backup"
set -l LOCAL_DIR "$HOME/.local/share/fcds-backup"
set -l LAST_HASH_FILE "$STATE_DIR/last.sha256"

# ANSI colors (using fish built-in set_color)
set -l C_RESET (set_color normal)
set -l C_BOLD (set_color --bold)
set -l C_DIM (set_color brblack)
set -l C_CYAN (set_color --bold cyan)
set -l C_BLUE (set_color --bold blue)
set -l C_GREEN (set_color --bold green)
set -l C_YELLOW (set_color --bold yellow)
set -l C_RED (set_color --bold red)

set -l FORCE 0
set -l LOCAL_ONLY 0
for arg in $argv
    switch $arg
        case --force
            set FORCE 1
        case --local-only
            set LOCAL_ONLY 1
    end
end

set -l MODE_LABEL "Google Drive (rclone)"
set -l TOTAL_STEPS 4
if test $LOCAL_ONLY -eq 1
    set MODE_LABEL "Local Encrypted Backup"
    set TOTAL_STEPS 3
end

set -l START_TS (date +%s)

echo ""
printf "%s╭──────────────────────────────────────────────────────────────╮%s\n" "$C_CYAN" "$C_RESET"
printf "%s│%s  %s🔐 FCDS Moodle Database Backup%s                              %s│%s\n" \
    "$C_CYAN" "$C_RESET" "$C_BOLD" "$C_RESET" "$C_CYAN" "$C_RESET"
printf "%s╰──────────────────────────────────────────────────────────────╯%s\n" "$C_CYAN" "$C_RESET"
printf "  %s%-13s%s %s%s%s @ %s (SSH + TLS 1.3)\n" "$C_DIM" "Target DB:" "$C_RESET" "$C_BOLD" "$DB_NAME" "$C_RESET" "$DB_HOST"
printf "  %s%-13s%s %s\n" "$C_DIM" "Mode:" "$C_RESET" "$MODE_LABEL"
printf "  %s%-13s%s AES-256-CBC (PBKDF2, 600k iterations)\n" "$C_DIM" "Encryption:" "$C_RESET"
printf "  %s%-13s%s Keep latest %d backups\n" "$C_DIM" "Retention:" "$C_RESET" "$KEEP_COUNT"
echo ""

mkdir -p "$STATE_DIR" "$LOCAL_DIR"

if not test -f "$KEY_FILE"
    printf "  %s✖ ERROR%s  Missing encryption keyfile: %s\n" "$C_RED" "$C_RESET" "$KEY_FILE" >&2
    printf "  %sFix:%s     mkdir -p ~/.config/fcds-backup && chmod 700 ~/.config/fcds-backup && openssl rand -hex 32 > %s && chmod 600 %s\n" "$C_DIM" "$C_RESET" "$KEY_FILE" "$KEY_FILE" >&2
    exit 1
end

if test $LOCAL_ONLY -eq 0; and not command -q rclone
    printf "  %s✖ ERROR%s  rclone is not installed. Run: sudo pacman -S rclone && rclone config\n" "$C_RED" "$C_RESET" >&2
    exit 1
end

# Step 1: Verify Database-VM is reachable over passwordless SSH
printf "  %s[1/%d]%s Connecting to Database-VM (%s)... " "$C_BLUE" "$TOTAL_STEPS" "$C_RESET" "$DB_HOST"
if not ssh -o BatchMode=yes -o ConnectTimeout=5 "$DB_SSH_USER@$DB_HOST" "true" 2>/dev/null
    printf "%s✖ FAILED%s\n" "$C_RED" "$C_RESET"
    printf "        %sHint: Make sure Database-VM is running (virsh list --all).%s\n" "$C_DIM" "$C_RESET" >&2
    exit 1
end
printf "%s✔ Connected%s\n" "$C_GREEN" "$C_RESET"

# Step 2: Dump MariaDB over TLS 1.3 (--skip-dump-date keeps output deterministic)
set -l TMP_DIR (mktemp -d /tmp/fcds-backup.XXXXXX)
set -l TMP_SQL "$TMP_DIR/moodle.sql"

printf "  %s[2/%d]%s Exporting '%s' database over TLS 1.3... " "$C_BLUE" "$TOTAL_STEPS" "$C_RESET" "$DB_NAME"
ssh -o BatchMode=yes "$DB_SSH_USER@$DB_HOST" \
    "mariadb-dump --ssl --ssl-verify-server-cert=0 --single-transaction --no-tablespaces --skip-dump-date -h $DB_HOST -u $DB_USER -p'$DB_PASS' $DB_NAME" \
    > "$TMP_SQL"

if test $status -ne 0; or not test -s "$TMP_SQL"
    printf "%s✖ FAILED%s\n" "$C_RED" "$C_RESET"
    printf "        %smariadb-dump failed or produced an empty file.%s\n" "$C_DIM" "$C_RESET" >&2
    rm -rf "$TMP_DIR"
    exit 1
end

set -l RAW_SIZE (du -h "$TMP_SQL" | awk '{print $1}')
printf "%s✔ Exported (%s raw SQL)%s\n" "$C_GREEN" "$RAW_SIZE" "$C_RESET"

# Smart change detection via SHA-256 of deterministic SQL dump
set -l NEW_HASH (sha256sum "$TMP_SQL" | awk '{print $1}')
set -l SHORT_HASH (string sub -l 16 "$NEW_HASH")
set -l OLD_HASH ""
if test -f "$LAST_HASH_FILE"
    set OLD_HASH (cat "$LAST_HASH_FILE")
end

if test $FORCE -eq 0; and test "$NEW_HASH" = "$OLD_HASH"
    rm -rf "$TMP_DIR"
    echo ""
    printf "  %s⏭ SKIPPED%s  No database changes detected since last backup.\n" "$C_YELLOW" "$C_RESET"
    printf "  %s%-13s%s %s...\n" "$C_DIM" "SQL SHA-256:" "$C_RESET" "$SHORT_HASH"
    echo ""
    exit 0
end

# Step 3: Compress (gzip) + AES-256-CBC encrypt
set -l STAMP (date +%Y%m%d-%H%M)
set -l OUT_NAME "moodle-backup-$STAMP.sql.gz.enc"
set -l OUT_PATH "$LOCAL_DIR/$OUT_NAME"

printf "  %s[3/%d]%s Compressing & encrypting (AES-256-CBC)... " "$C_BLUE" "$TOTAL_STEPS" "$C_RESET"
gzip -c "$TMP_SQL" | openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -pass "file:$KEY_FILE" -out "$OUT_PATH"
if test $status -ne 0; or not test -s "$OUT_PATH"
    printf "%s✖ FAILED%s\n" "$C_RED" "$C_RESET"
    rm -f "$OUT_PATH"
    rm -rf "$TMP_DIR"
    exit 1
end
chmod 600 "$OUT_PATH"
rm -rf "$TMP_DIR"

set -l ENC_SIZE (du -h "$OUT_PATH" | awk '{print $1}')
printf "%s✔ Encrypted (%s)%s\n" "$C_GREEN" "$ENC_SIZE" "$C_RESET"

# Step 4 (optional): Upload to Google Drive via rclone
set -l PRUNED_REMOTE 0
if test $LOCAL_ONLY -eq 0
    printf "  %s[4/%d]%s Uploading to %s... " "$C_BLUE" "$TOTAL_STEPS" "$C_RESET" "$RCLONE_REMOTE"
    rclone copy "$OUT_PATH" "$RCLONE_REMOTE" 2>/dev/null
    if test $status -ne 0
        printf "%s✖ FAILED%s\n" "$C_RED" "$C_RESET"
        printf "        %sLocal backup kept safely at: %s%s\n" "$C_DIM" "$OUT_PATH" "$C_RESET" >&2
        exit 1
    end
    printf "%s✔ Uploaded%s\n" "$C_GREEN" "$C_RESET"

    # Prune remote backups beyond $KEEP_COUNT
    set -l REMOTE_FILES (rclone lsf "$RCLONE_REMOTE" --include "moodle-backup-*.sql.gz.enc" | sort)
    set -l REMOTE_COUNT (count $REMOTE_FILES)
    if test $REMOTE_COUNT -gt $KEEP_COUNT
        set -l TO_DELETE_END (math $REMOTE_COUNT - $KEEP_COUNT)
        for old_file in $REMOTE_FILES[1..$TO_DELETE_END]
            rclone deletefile "$RCLONE_REMOTE/$old_file" 2>/dev/null
            set PRUNED_REMOTE (math $PRUNED_REMOTE + 1)
        end
    end
end

# Prune local backups beyond $KEEP_COUNT
set -l PRUNED_LOCAL 0
set -l LOCAL_FILES (ls -1 "$LOCAL_DIR"/moodle-backup-*.sql.gz.enc 2>/dev/null | sort)
set -l LOCAL_COUNT (count $LOCAL_FILES)
if test $LOCAL_COUNT -gt $KEEP_COUNT
    set -l TO_DELETE_END (math $LOCAL_COUNT - $KEEP_COUNT)
    for old_file in $LOCAL_FILES[1..$TO_DELETE_END]
        rm -f "$old_file"
        set PRUNED_LOCAL (math $PRUNED_LOCAL + 1)
    end
    set LOCAL_COUNT $KEEP_COUNT
end

# Save new SHA-256 hash
echo "$NEW_HASH" > "$LAST_HASH_FILE"

set -l ELAPSED (math (date +%s) - $START_TS)
set -l DONE_MSG "(finished in "$ELAPSED"s)"

echo ""
printf "%s╭──────────────────────────────────────────────────────────────╮%s\n" "$C_GREEN" "$C_RESET"
printf "%s│%s  %s✔ BACKUP COMPLETE%s  %s%-39s%s  %s│%s\n" \
    "$C_GREEN" "$C_RESET" "$C_GREEN" "$C_RESET" "$C_DIM" "$DONE_MSG" "$C_RESET" "$C_GREEN" "$C_RESET"
printf "%s╰──────────────────────────────────────────────────────────────╯%s\n" "$C_GREEN" "$C_RESET"
printf "  %s%-13s%s %s%s%s (%s)\n" "$C_DIM" "File:" "$C_RESET" "$C_BOLD" "$OUT_NAME" "$C_RESET" "$ENC_SIZE"
printf "  %s%-13s%s %s\n" "$C_DIM" "Saved in:" "$C_RESET" "$LOCAL_DIR"
printf "  %s%-13s%s %s...\n" "$C_DIM" "SQL SHA-256:" "$C_RESET" "$SHORT_HASH"
printf "  %s%-13s%s %d / %d local backups\n" "$C_DIM" "Retained:" "$C_RESET" "$LOCAL_COUNT" "$KEEP_COUNT"
if test $PRUNED_LOCAL -gt 0
    printf "  %s%-13s%s Removed %d old local backup(s)\n" "$C_DIM" "Pruned:" "$C_RESET" "$PRUNED_LOCAL"
end
if test $PRUNED_REMOTE -gt 0
    printf "  %s%-13s%s Removed %d old Google Drive backup(s)\n" "$C_DIM" "Pruned:" "$C_RESET" "$PRUNED_REMOTE"
end
if test $LOCAL_ONLY -eq 1
    printf "  %s%-13s%s %s\n" "$C_DIM" "Drive Folder:" "$C_RESET" "$DRIVE_URL"
end
echo ""
