#!/usr/bin/env fish
# Toggle Moodle Account Lockout on/off or check status on Moodle-Web-VM (192.168.20.10).

set -l action $argv[1]
if test -z "$action"
    set action status
end

set -l cfg "/var/www/html/moodle/admin/cli/cfg.php"

switch $action
    case on
        echo "→ Enabling Moodle Account Lockout (3 failed attempts → 30 min lock)..."
        ssh -t songvansak@192.168.20.10 "sudo -u www-data php $cfg --name=lockoutthreshold --set=3 && sudo -u www-data php $cfg --name=lockoutwindow --set=1800 && sudo -u www-data php $cfg --name=lockoutduration --set=1800 && echo '✓ Account Lockout ON (threshold=3)'"
    case off
        echo "→ Disabling Moodle Account Lockout (for Scope 2 'Before' vulnerable demo)..."
        ssh -t songvansak@192.168.20.10 "sudo -u www-data php $cfg --name=lockoutthreshold --set=0 && echo '✓ Account Lockout OFF (threshold=0)'"
    case status
        echo "→ Current Moodle Account Lockout settings:"
        ssh -t songvansak@192.168.20.10 "echo -n 'lockoutthreshold: '; sudo -u www-data php $cfg --name=lockoutthreshold; echo -n 'lockoutwindow:    '; sudo -u www-data php $cfg --name=lockoutwindow; echo -n 'lockoutduration:  '; sudo -u www-data php $cfg --name=lockoutduration"
    case '*'
        echo "Usage: ~/School/FCDS_Project/scope2-security/toggle-lockout.fish [on|off|status]"
        exit 1
end
