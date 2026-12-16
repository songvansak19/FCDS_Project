#!/usr/bin/env fish
# Idempotently define, autostart, and start the FCDS_Project libvirt virtual networks.

set -l script_dir (status dirname)
set -l nets management dmz dbnet
set -l existing (virsh --connect qemu:///system net-list --all --name)
set -l active (virsh --connect qemu:///system net-list --name)

for net in $nets
    if not contains -- $net $existing
        virsh --connect qemu:///system net-define "$script_dir/networks/$net.xml"
    end
    virsh --connect qemu:///system net-autostart $net
    if not contains -- $net $active
        virsh --connect qemu:///system net-start $net
    end
end

echo ""
echo "Libvirt networks ready:"
virsh --connect qemu:///system net-list --all

echo ""
echo "Host reminders (run with sudo when needed):"
echo "  One-time UFW rule:  sudo ufw allow in on virbr-mgmt; and sudo ufw route allow in on virbr-mgmt"
echo "  DMZ route (per boot): sudo ip route replace 192.168.20.0/24 via 192.168.56.2"
