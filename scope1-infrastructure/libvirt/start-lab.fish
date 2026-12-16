#!/usr/bin/env fish
# Starts the 3-VM FCDS Moodle lab, restores CachyOS host routes, and checks Tailscale Serve.

set -l vms pfSense-Firewall Database-VM Moodle-Web-VM

# Wait up to 30 seconds for libvirtd and virbr-mgmt when run at boot
for i in (seq 1 30)
    if ip link show virbr-mgmt >/dev/null 2>&1
        break
    end
    sleep 1
end

for vm in $vms
    set -l state (virsh --connect qemu:///system domstate $vm 2>/dev/null | string trim)
    if test "$state" = "running"
        echo "✓ $vm is already running"
    else
        echo "→ Starting $vm..."
        virsh --connect qemu:///system start $vm
    end
end

echo "→ Restoring CachyOS host routes via pfSense (192.168.56.2)..."
if test (id -u) -eq 0
    ip route replace 192.168.20.0/24 via 192.168.56.2
    ip route replace 192.168.30.0/24 via 192.168.56.2
else
    sudo ip route replace 192.168.20.0/24 via 192.168.56.2
    sudo ip route replace 192.168.30.0/24 via 192.168.56.2
end

if type -q tailscale
    echo ""
    echo "→ Tailscale Serve status:"
    tailscale serve status
end

echo ""
virsh --connect qemu:///system list --all
