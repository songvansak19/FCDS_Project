# FCDS Project — Setup Log & Command Reference

This document summarizes everything completed so far on the CachyOS host following `Instruction.md`: packages installed, ISOs/images downloaded, commands executed, what each step means, remaining tasks, and a clickable [Technical Glossary](#16-technical-glossary) for key terms.

---

## 1. Host Virtualization Setup (CachyOS — `Instruction.md` Step 1)

### Already Present on CachyOS
- **`qemu-desktop`** ([QEMU](#qemu)): Hypervisor/emulator that runs virtual hardware (CPU, RAM, virtual disks, virtual NICs).
- **`dnsmasq`** ([dnsmasq](#dnsmasq)): Lightweight [DNS](#dns)/[DHCP](#dhcp) service used by [`libvirt`](#libvirt-and-virsh) for [NAT](#nat) virtual networks.
- **`edk2-ovmf`** ([UEFI and OVMF](#uefi-and-ovmf)): UEFI firmware for virtual machines.
- **`/dev/kvm`** ([KVM](#kvm)): Linux kernel KVM acceleration so VMs run near native speed.

### Commands Run (`fish`)
```fish
sudo pacman -S libvirt virt-manager
sudo usermod -aG libvirt songvansak
sudo systemctl enable --now libvirtd.socket
sudo mkdir -p /var/lib/libvirt/images
sudo chattr +C /var/lib/libvirt/images
sudo virsh net-autostart default
sudo virsh net-start default
sudo ufw allow in on virbr0
sudo ufw route allow in on virbr0
```

### What Each Command Means
- `pacman -S libvirt virt-manager`: Installs the [`libvirt`](#libvirt-and-virsh) management daemon and [`virt-manager`](#virt-manager-and-virt-install) GUI. *(Skipped `qemu-full` because `qemu-desktop` was already installed.)*
- `usermod -aG libvirt songvansak`: Grants the user permission to manage system VMs (`qemu:///system`) without `sudo`.
- `systemctl enable --now libvirtd.socket`: Enables and starts `libvirtd` on boot.
- `chattr +C /var/lib/libvirt/images`: Disables [Btrfs Copy-on-Write (CoW)](#btrfs-cow) on the VM disk directory so [`.qcow2`](#qcow2) disks stay fast and avoid Btrfs fragmentation.
- `virsh net-autostart default` / `net-start default`: Enables and starts libvirt's built-in **`default`** [NAT](#nat) network (`virbr0`), which provides internet access to [pfSense's](#pfsense) WAN interface.
- `ufw allow in on virbr0` / `ufw route allow in on virbr0`: Allows VM traffic on `virbr0` through the host [UFW](#ufw) firewall.

---

## 2. Downloaded Installers

| File | Current Path | Purpose |
|---|---|---|
| `netgate-installer-v1.2-RELEASE-amd64.img.gz` (`330 MB` → `1.3 GB` extracted) | `/var/lib/libvirt/images/pfsense-installer.img` | **Netgate Installer** (FreeBSD-based bootable image that installs [**pfSense CE**](#pfsense)). Decompressed with `gunzip` and moved into libvirt's image directory. |
| `ubuntu-26.04.1-live-server-amd64.iso` (`2.8 GB`) | `~/Downloads/ubuntu-26.04.1-live-server-amd64.iso` | **Ubuntu Server 26.04.1 LTS** installer ISO used for `Moodle-Web-VM` and `Database-VM`. |

---

## 3. Storage Pool & Virtual Networks (`Instruction.md` Step 2)

### Network & VM Architecture Diagram

![FCDS Project Network Architecture](./diagrams/network_architecture.png)
*(Editable vector source: [`network_architecture.svg`](./diagrams/network_architecture.svg))*

```mermaid
flowchart TB
    INET["Internet"]
    HOST["CachyOS Laptop (Host)\nUFW Firewall + libvirt/KVM\nBrowser + Host Route 192.168.20.0/24 via 192.168.56.2"]
    BR_DEF["virbr0 (default NAT)\n192.168.122.0/24"]
    BR_MGMT["virbr-mgmt (management NAT)\nHost IP: 192.168.56.1/24"]
    PFS["pfSense-Firewall (Router & Firewall)\nem0 WAN: 192.168.122.232/24\nem1 LAN: 192.168.56.2/24\nem2 DMZ: 192.168.20.1/24\nem3 DBNET: 192.168.30.1/24"]
    BR_DMZ["virbr-dmz (dmz Isolated Switch)\nNo host IP or DHCP"]
    BR_DB["virbr-db (dbnet Isolated Switch)\nNo host IP or DHCP"]
    WEB["Moodle-Web-VM (Ubuntu 26.04.1)\nIP: 192.168.20.10/24 | GW: 192.168.20.1\nApache + PHP + Moodle 5.2"]
    DB["Database-VM (Ubuntu 26.04.1)\nIP: 192.168.30.10/24 | GW: 192.168.30.1\nMariaDB (TCP 3306)"]

    INET <-->|"NAT"| HOST
    HOST <-->|"UFW virbr0 allowed"| BR_DEF
    HOST <-->|"UFW virbr-mgmt allowed"| BR_MGMT
    BR_DEF <-->|"em0 (WAN)"| PFS
    BR_MGMT <-->|"em1 (LAN - HTTPS 443 UI + HTTP/HTTPS to DMZ)"| PFS
    PFS <-->|"em2 (DMZ Gateway)"| BR_DMZ
    PFS <-->|"em3 (DBNET Gateway)"| BR_DB
    BR_DMZ <-->|"virtio NIC"| WEB
    BR_DB <-->|"virtio NIC"| DB
    WEB -.->|"Allowed via pfSense: TCP 3306 only"| DB
```

### [Storage Pool](#storage-pool)
```bash
virsh --connect qemu:///system pool-define-as default dir --target /var/lib/libvirt/images
virsh --connect qemu:///system pool-autostart default
virsh --connect qemu:///system pool-start default
```
**What Each Part Means:**
- `--connect qemu:///system`: Connects [`virsh`](#libvirt-and-virsh) to the system-wide `libvirtd` instance (which runs as `root`/`libvirt-qemu` and is shared with [`virt-manager`](#virt-manager-and-virt-install)), rather than a per-user `qemu:///session` instance.
- `pool-define-as default dir --target /var/lib/libvirt/images`: Registers `/var/lib/libvirt/images` as a directory-backed [storage pool](#storage-pool) named `default`. This allows [`virt-install`](#virt-manager-and-virt-install) `--disk pool=default,...` to allocate [`.qcow2`](#qcow2) virtual disks inside `/var/lib/libvirt/images` through `libvirtd` without needing `sudo` or hitting permission issues.
- `pool-autostart default`: Marks the `default` storage pool to start automatically whenever `libvirtd` starts on boot.
- `pool-start default`: Activates the `default` storage pool immediately for the current session.

### Virtual Networks Created
Each custom network was defined from an XML file (`libvirt/networks/<name>.xml`) and activated with:
```bash
virsh --connect qemu:///system net-define libvirt/networks/<name>.xml
virsh --connect qemu:///system net-autostart <name>
virsh --connect qemu:///system net-start <name>
virsh --connect qemu:///system net-list --all
```
**What Each Command & XML Option Means:**
- `net-define <file.xml>`: Imports the XML network definition permanently into `/etc/libvirt/qemu/networks/` (persistent across reboots).
- `net-autostart <name>`: Configures `libvirtd` to bring the [virtual bridge](#virtual-bridge-and-layer-2-switch) up automatically at host boot.
- `net-start <name>`: Creates the virtual Linux [bridge](#virtual-bridge-and-layer-2-switch) interface immediately (`virbr-mgmt`, `virbr-dmz`, `virbr-db`).
- `net-list --all`: Lists all defined networks and verifies they are `active`, `autostart: yes`, and `persistent: yes`.
- **Inside the XMLs:**
  - `<bridge name='virbr-...' stp='on' delay='0'/>`: Names the virtual switch bridge on CachyOS, enables [Spanning Tree Protocol (`stp='on'`)](#stp) to prevent loops, and sets `delay='0'` so VMs get link connectivity immediately without waiting 15–30 seconds.
  - `<forward mode='nat'/>` + `<ip address='192.168.56.1' netmask='255.255.255.0'/>` (used only in `management.xml`): Gives the CachyOS host a `192.168.56.1` [gateway](#gateway) IP on `virbr-mgmt` so your browser can reach [pfSense](#pfsense) at `192.168.56.2`.
  - **Why `dmz.xml` and `dbnet.xml` omit `<forward>` and `<ip>`:** Omitting both turns them into **isolated [Layer-2 virtual switches](#virtual-bridge-and-layer-2-switch)** with no host IP, no [DHCP](#dhcp), and no direct route to the internet — forcing all `dmz` and `dbnet` traffic through `pfSense-Firewall`.

| Network | [Bridge](#virtual-bridge-and-layer-2-switch) | Mode | [Subnet](#subnet-and-cidr) / [Gateway](#gateway) | Role in Lab |
|---|---|---|---|---|
| **`default`** *(built-in)* | `virbr0` | [NAT](#nat) | `192.168.122.0/24` | **WAN** — provides internet to [pfSense](#pfsense) through CachyOS |
| **`management`** | `virbr-mgmt` | [NAT](#nat) | `192.168.56.0/24` (host = `.1`) | Allows CachyOS to access pfSense Web UI (`https://192.168.56.2`) |
| **`dmz`** | `virbr-dmz` | Isolated (no host IP/[DHCP](#dhcp)) | `192.168.20.0/24` *(pfSense = `.1`)* | [**DMZ**](#dmz) — hosts `Moodle-Web-VM` (`192.168.20.10`) behind pfSense |
| **`dbnet`** | `virbr-db` | Isolated (no host IP/[DHCP](#dhcp)) | `192.168.30.0/24` *(pfSense = `.1`)* | **Database zone** — hosts `Database-VM` (`192.168.30.10`), isolated from WAN |

### Reproducible Configs Saved in Repo
- `.gitignore` — excludes binary VM images (`*.qcow2`, `*.img`, `*.iso`, etc.) from Git
- `libvirt/networks/management.xml`, `dmz.xml`, `dbnet.xml` — declarative network XMLs
- `libvirt/setup.fish` — idempotent `fish` script to define, autostart, and start all 3 custom networks

---

## 4. Virtual Machines Created (`Instruction.md` Steps 3 & 4)

```mermaid
flowchart LR
    POOL["Storage Pool: /var/lib/libvirt/images\n(Btrfs NoCoW via chattr +C)"]
    VM1["pfSense-Firewall\n2 GB RAM | 2 vCPUs | FreeBSD 14.2\n4x Intel e1000 NICs"]
    VM2["Moodle-Web-VM\n2 GB RAM | 2 vCPUs | Ubuntu 26.04.1\n1x VirtIO NIC"]
    VM3["Database-VM\n2 GB RAM | 2 vCPUs | Ubuntu 26.04.1\n1x VirtIO NIC"]
    D1["pfSense-Firewall.qcow2 (10 GB)"]
    D2["Moodle-Web-VM.qcow2 (25 GB)"]
    D3["Database-VM.qcow2 (20 GB)"]

    POOL --> D1 --> VM1
    POOL --> D2 --> VM2
    POOL --> D3 --> VM3
```

### `pfSense-Firewall`
```bash
virt-install \
  --connect qemu:///system \
  --name pfSense-Firewall \
  --memory 2048 --vcpus 2 --os-variant freebsd14.2 --import \
  --disk path=/var/lib/libvirt/images/pfsense-installer.img,format=raw,bus=sata,boot.order=1 \
  --disk pool=default,size=10,format=qcow2,bus=sata,boot.order=2 \
  --network network=default,model=e1000 \
  --network network=management,model=e1000 \
  --network network=dmz,model=e1000 \
  --network network=dbnet,model=e1000 \
  --graphics vnc --noautoconsole
```
- **Disks:** `sda` = `pfsense-installer.img` (`1.3 GB` installer) + `sdb` = `pfSense-Firewall.qcow2` (`10 GB` target OS [`.qcow2`](#qcow2) disk).
- **NICs ([Intel `e1000`](#virtio-and-e1000)):** `em0` → `default` (WAN), `em1` → `management`, `em2` → `dmz`, `em3` → `dbnet`.

### `Moodle-Web-VM`
```bash
virt-install \
  --connect qemu:///system \
  --name Moodle-Web-VM \
  --memory 2048 --vcpus 2 --os-variant ubuntu26.04 \
  --cdrom /home/songvansak/Downloads/ubuntu-26.04.1-live-server-amd64.iso \
  --disk pool=default,size=25,format=qcow2,bus=virtio \
  --network network=dmz,model=virtio \
  --graphics vnc --noautoconsole
```
- **Specs:** `2 GB` RAM, `2` vCPUs, `25 GB` [VirtIO](#virtio-and-e1000) [`.qcow2`](#qcow2) disk, attached to `dmz` (planned [Static IP](#static-ip): `192.168.20.10/24`, [gateway](#gateway) `192.168.20.1`, [DNS](#dns) `1.1.1.1`).

### `Database-VM`
```bash
virt-install \
  --connect qemu:///system \
  --name Database-VM \
  --memory 2048 --vcpus 2 --os-variant ubuntu26.04 \
  --cdrom /home/songvansak/Downloads/ubuntu-26.04.1-live-server-amd64.iso \
  --disk pool=default,size=20,format=qcow2,bus=virtio \
  --network network=dbnet,model=virtio \
  --graphics vnc --noautoconsole
```
- **Specs:** `2 GB` RAM, `2` vCPUs, `20 GB` [VirtIO](#virtio-and-e1000) [`.qcow2`](#qcow2) disk, attached to `dbnet` (planned [Static IP](#static-ip): `192.168.30.10/24`, [gateway](#gateway) `192.168.30.1`, [DNS](#dns) `1.1.1.1`).

---

## 5. pfSense CE Installation & Boot Switchover (`Instruction.md` Step 3A)

```mermaid
flowchart LR
    S1["1. Boot Installer\nsda: pfsense-installer.img (1.3 GB)\nboot order = 1"]
    S2["2. Online Install\nem0 DHCP 192.168.122.232\nInstalls pfSense 2.9.2 to sdb (10 GB)"]
    S3["3. Host Switchover\nvirsh destroy + detach-disk sda\nSet sdb boot order = 1"]
    S4["4. Live Firewall\nvirsh start pfSense-Firewall\nBoots directly from sdb (.qcow2)"]

    S1 --> S2 --> S3 --> S4
```

### Netgate Installer Walkthrough (Inside `pfSense-Firewall` Console)
1. **License & Mode:** Accepted the Netgate Copyright & Distribution Notice and selected **Install pfSense**.
2. **WAN Configuration for Online Install:** Selected **`em0`** (`52:54:00:01:36:46`, connected to libvirt `default` [NAT](#nat)) with [**DHCP**](#dhcp) (client) and **VLAN Tagging disabled**.
   - Verified via `virsh --connect qemu:///system net-dhcp-leases default` that the installer received `192.168.122.232/24`.
3. **Package Download & Disk Target:** Netgate Installer reached Netgate's servers, selected [**pfSense Community Edition**](#pfsense) (`pfSense-base 2.9.2`, ~111 MiB), and installed onto the `10 GB` target disk (`pfSense-Firewall.qcow2`, `ada1`), then rebooted.

### Detaching the Installer Disk & Booting the Installed OS (Host Commands)
Because `sda` (`pfsense-installer.img`) originally had `boot order='1'`, rebooting returned to the installer. We powered off the VM, detached the installer disk, set the `10 GB` disk as primary boot, and started pfSense from disk:

```bash
virsh --connect qemu:///system destroy pfSense-Firewall
virsh --connect qemu:///system detach-disk pfSense-Firewall sda --config
virt-xml --connect qemu:///system pfSense-Firewall --edit target=sdb --disk boot.order=1
virsh --connect qemu:///system start pfSense-Firewall
```

**What Each Command Does:**
- `virsh destroy pfSense-Firewall`: Immediately powers off the running installer session so its virtual disk can be safely removed.
- `virsh detach-disk ... sda --config`: Permanently removes `pfsense-installer.img` (`sda`) from the VM's persistent XML configuration.
- `virt-xml ... --edit target=sdb --disk boot.order=1`: Sets `pfSense-Firewall.qcow2` (`sdb`) as the first boot device in the persistent XML.
- `virsh start pfSense-Firewall`: Boots the VM directly from the installed `pfSense 2.9.2-RELEASE` disk.

**Verified Result:**
- `virsh domblklist pfSense-Firewall` confirms only `sdb` (`/var/lib/libvirt/images/pfSense-Firewall.qcow2`) is attached.
- Console booted cleanly to **`pfSense 2.9.2-RELEASE (amd64)`** with **`WAN (wan) -> em0 -> v4/DHCP4: 192.168.122.232/24`**.

---

## 6. pfSense Interface & IP Assignment (`Instruction.md` Step 3B — Completed)

### Layer 1: Virtual Hardware Wiring (`libvirt` → FreeBSD NICs)
When `pfSense-Firewall` was created with `virt-install`, four virtual [**Intel `e1000`**](#virtio-and-e1000) Gigabit (`1000baseT <full-duplex>`) network cards were attached in order so FreeBSD enumerates them as `em0`–`em3`:

1. `em0` (`52:54:00:01:36:46`) → `default` (`virbr0`, [NAT](#nat) `192.168.122.0/24`)
2. `em1` (`52:54:00:08:ec:dc`) → `management` (`virbr-mgmt`, host [bridge](#virtual-bridge-and-layer-2-switch) `192.168.56.1/24`)
3. `em2` (`52:54:00:80:b3:61`) → `dmz` (`virbr-dmz`, isolated [Layer-2 switch](#virtual-bridge-and-layer-2-switch))
4. `em3` (`52:54:00:c1:98:b4`) → `dbnet` (`virbr-db`, isolated [Layer-2 switch](#virtual-bridge-and-layer-2-switch))

### Layer 2: Logical Zone Assignment & Static IPs (`pfSense-Firewall` Console)
Configured inside the `pfSense-Firewall` console using menu option **`1` (Assign Interfaces)** and option **`2` (Set interface(s) IP address)**:

| pfSense Interface | NIC | Libvirt Network | Assigned IPv4 | How & Why |
|---|---|---|---|---|
| **WAN (`wan`)** | `em0` | `default` | `192.168.122.232/24` ([DHCP](#dhcp)) | Gets an IP + default route from libvirt [`dnsmasq`](#dnsmasq) for outbound internet via CachyOS [NAT](#nat). |
| **LAN (`lan`)** | `em1` | `management` | `192.168.56.2/24` ([Static](#static-ip)) | Shares `192.168.56.0/24` with CachyOS (`192.168.56.1`) for Web UI access (`https://192.168.56.2`); DHCP off, no upstream [gateway](#gateway), HTTPS ([443](#common-ports)) kept enabled. |
| **OPT1 (`opt1`)** | `em2` | `dmz` | `192.168.20.1/24` ([Static](#static-ip)) | Default [gateway](#gateway) for `Moodle-Web-VM` (`192.168.20.10`) inside the isolated `dmz` switch; DHCP off, no upstream gateway. |
| **OPT2 (`opt2`)** | `em3` | `dbnet` | `192.168.30.1/24` ([Static](#static-ip)) | Default [gateway](#gateway) for `Database-VM` (`192.168.30.10`) inside the isolated `dbnet` switch; DHCP off, no upstream gateway. |

- **Why "Upstream gateway" is left blank on `LAN`, `OPT1`, and `OPT2`:** Only `WAN` points outward to the internet; internal networks must not have an upstream [gateway](#gateway) configured in pfSense.
- **Security Design:** Because `dmz` and `dbnet` are isolated switches with no direct host/internet link, **100% of traffic** between CachyOS, `Moodle-Web-VM`, `Database-VM`, and the internet is forced through pfSense's firewall rules.

---

## 7. pfSense Web UI Setup Wizard (`Instruction.md` Step 3C Part 1 — Completed)

Accessed `https://192.168.56.2` from CachyOS (verified ICMP ping `0.27 ms`, `admin@192.168.56.1`) and completed the 9-step Setup Wizard:
- **Hostname & Domain:** `pfSense.school.local`
- **[DNS](#dns) Servers:** `1.1.1.1` (primary), `8.8.8.8` / `192.168.122.1` (Override DNS enabled)
- **Time Server & Zone:** `2.pfsense.pool.ntp.org`, `Asia/Phnom_Penh` (`+07`)
- **WAN Interface:** [DHCP](#dhcp), **unchecked *Block [RFC1918](#rfc1918) Private Networks*** (required because WAN sits on `192.168.122.0/24`)
- **LAN Interface:** `192.168.56.2/24`
- **Admin Password:** Changed from default `pfsense` to a custom password

**Verified Dashboard Status:**
- **Version:** `2.9.2-RELEASE (amd64)` on [ZFS](#zfs) (`958M` / `7.0G` used, `13%`)
- **All 4 Interfaces UP (`1000baseT <full-duplex>`):**
  - `WAN`: `192.168.122.232`
  - `LAN`: `192.168.56.2`
  - `OPT1`: `192.168.20.1`
  - `OPT2`: `192.168.30.1`

---

## 8. pfSense Interface Labels & Firewall Rules (`Instruction.md` Step 3C Part 2 — Completed)

### Interface Labels
- Renamed `OPT1` → [**`DMZ`**](#dmz) (`192.168.20.1/24`)
- Renamed `OPT2` → **`DBNET`** (`192.168.30.1/24`)

### Firewall Rules (`Firewall → Rules`)

```mermaid
flowchart LR
    WAN["WAN (Internet / virbr0)"]
    LAN["LAN (CachyOS 192.168.56.1)"]
    DMZ["DMZ (Moodle-Web-VM 192.168.20.10)"]
    DB["DBNET (Database-VM 192.168.30.10)"]

    WAN -- "BLOCKED (no inbound rules, no 3306)" x--x DB
    WAN -- "BLOCKED (default deny inbound)" x--x DMZ
    LAN -->|"Pass IPv4 * (UI 443 + HTTP/HTTPS 80/443)"| DMZ
    DMZ -->|"Pass TCP 3306 (Allow Moodle to MariaDB)"| DB
    DMZ -.->|"TEMP IPv4 * outbound (apt / git)"| WAN
    DB -.->|"TEMP IPv4 * outbound (apt)"| WAN
```

| Tab | Action | Protocol | Source | Destination | Port | Description / Purpose |
|---|---|---|---|---|---|---|
| **WAN** | *(none)* | — | — | — | — | Default deny all inbound; port [`3306`](#common-ports) is never exposed. |
| **LAN** | Pass *(default)* | `IPv4 *` | `LAN subnets` | `*` | `*` | Allows CachyOS management host (`192.168.56.1`) to reach pfSense UI and `DMZ` ([`80`/`443`](#common-ports)). |
| **DMZ** | Pass | `IPv4` [TCP](#tcp-and-udp) | `192.168.20.10` | `192.168.30.10` | [`3306`](#common-ports) | *Allow Moodle to MariaDB* — permits only `Moodle-Web-VM` to query `Database-VM` on MySQL/MariaDB port `3306`. |
| **DMZ** | Pass *(temp)* | `IPv4 *` (`Any`) | `DMZ subnets` | `*` | `*` | *TEMP DMZ outbound* — temporary internet access for `apt` / `git clone` during setup *(must use `Any` so [UDP](#tcp-and-udp) [DNS](#dns) works alongside [TCP](#tcp-and-udp); tighten after setup)*. |
| **DBNET** | Pass *(temp)* | `IPv4 *` (`Any`) | `DBNET subnets` | `*` | `*` | *TEMP DBNET outbound* — temporary internet access for `apt` during MariaDB installation *(tighten after setup)*. |

---

## 9. Ubuntu Server Installation (`Instruction.md` Step 4)

### CDROM Re-attachment & Boot Order Fix (Host)
`virt-install --cdrom` automatically ejects the ISO on shutdown, which caused `"No bootable device"` after an overnight host reboot before installation. Fixed on both VMs with:
```bash
virsh --connect qemu:///system change-media <VM_NAME> sda /home/songvansak/Downloads/ubuntu-26.04.1-live-server-amd64.iso --insert --config
virt-xml --connect qemu:///system <VM_NAME> --edit --boot hd,cdrom
```
Setting `--boot hd,cdrom` makes the VM boot from its virtual hard drive (`hd`) first once installed, falling back to `cdrom` only when the disk is empty — avoiding manual ISO ejection on reboot.

### Verified `Moodle-Web-VM` OS & Network State (`Step 4A` — Completed)
- **OS & Kernel:** Ubuntu `26.04.1 LTS` (`Linux 7.0.0-48-generic x86_64`)
- **Hostname & User:** `moodle-web-vm`, user `songvansak`
- **Network (`enp1s0`):** [Static IP](#static-ip) `192.168.20.10/24`, [Gateway](#gateway) `192.168.20.1`, [DNS](#dns) `1.1.1.1`
- **Disk Layout ([LVM](#lvm)):** `25 GB` virtual disk (`/dev/vda`), `ubuntu-lv` `/` `11.5 GB` (`ext4`), `/boot` `2.0 GB` (`ext4`), `11.5 GB` free in `ubuntu-vg`
- **Remote Access:** `OpenSSH` server installed
- **`Database-VM` (`Step 4B` — Completed):** Ubuntu `26.04.1 LTS`, hostname `database-vm`, user `songvansak`, [Static IP](#static-ip) `192.168.30.10/24` ([Gateway](#gateway) `192.168.30.1`, [DNS](#dns) `1.1.1.1`), `20 GB` virtual disk, `OpenSSH` server installed, verified `ssh songvansak@192.168.30.10`.

### Host Routes & [SSH](#ssh) Access (CachyOS `fish`)
Added routes on CachyOS so the host can reach both isolated subnets through [`pfSense-Firewall`](#pfsense) (`192.168.56.2`), and verified SSH login to `Moodle-Web-VM`:
```fish
sudo ip route replace 192.168.20.0/24 via 192.168.56.2
sudo ip route replace 192.168.30.0/24 via 192.168.56.2
ssh songvansak@192.168.20.10
```

---

## 10. Moodle 5.2 Web Server Setup (`Instruction.md` Step 6 — `Moodle-Web-VM`)

### Commands Run (`bash` on `moodle-web-vm`)
1. **Install Apache, PHP, Git, and Moodle PHP extensions:**
   ```bash
   sudo apt update && sudo apt install -y apache2 git libapache2-mod-php php php-mysql php-xml php-mbstring php-curl php-zip php-gd php-intl php-soap
   ```
   - Verified **PHP `8.5.4`** (`php -v`) and **`sodium` extension enabled** (`php -m | grep -i sodium`).
2. **Clone Moodle 5.2 (`MOODLE_502_STABLE`) and create [`moodledata`](#moodledata):**
   ```bash
   sudo git clone --depth 1 -b MOODLE_502_STABLE https://github.com/moodle/moodle.git /var/www/html/moodle
   sudo mkdir -p /var/moodledata && sudo chown -R www-data:www-data /var/moodledata && sudo chmod 770 /var/moodledata
   ```
   - Checked `/var/www/html/moodle/public/admin/environment.xml`: requires PHP `>= 8.3.0` and MariaDB `>= 10.11.0`.
3. **Update [`php.ini` (`max_input_vars = 5000`)](#php-configuration-phpini):**
   ```bash
   sudo sed -i 's/^;\?\s*max_input_vars\s*=.*/max_input_vars = 5000/' /etc/php/8.5/apache2/php.ini /etc/php/8.5/cli/php.ini
   grep -n '^max_input_vars' /etc/php/8.5/apache2/php.ini /etc/php/8.5/cli/php.ini
   ```
   - Verified `max_input_vars = 5000` at line `421` in both files.
4. **Configure [Apache VirtualHost (`DocumentRoot /var/www/html/moodle/public`)](#apache-virtualhost-and-documentroot):**
   ```bash
   printf '<VirtualHost *:80>\n    ServerName moodle.school.local\n    DocumentRoot /var/www/html/moodle/public\n    <Directory /var/www/html/moodle/public>\n        AllowOverride All\n        Require all granted\n    </Directory>\n    ErrorLog ${APACHE_LOG_DIR}/moodle_error.log\n    CustomLog ${APACHE_LOG_DIR}/moodle_access.log combined\n</VirtualHost>\n' | sudo tee /etc/apache2/sites-available/moodle.conf >/dev/null
   sudo a2enmod rewrite && sudo a2dissite 000-default && sudo a2ensite moodle && sudo apache2ctl configtest && sudo systemctl restart apache2
   ```
   - Verified `apache2ctl configtest` returned `Syntax OK`.
5. **Configure Moodle [Cron](#cron) job (`www-data` crontab):**
   ```bash
   CRON_PATH=$(ls /var/www/html/moodle/public/admin/cli/cron.php /var/www/html/moodle/admin/cli/cron.php 2>/dev/null | head -n 1) && echo "* * * * * /usr/bin/php $CRON_PATH >/dev/null" | sudo crontab -u www-data - && sudo crontab -u www-data -l
   ```
   - Verified `* * * * * /usr/bin/php /var/www/html/moodle/admin/cli/cron.php >/dev/null` is active for `www-data`.

### Moodle Web Server — Data & Configuration Storage Paths
| Component | Path on `Moodle-Web-VM` | Purpose |
|---|---|---|
| **Moodle Codebase** | `/var/www/html/moodle` | Git clone of `MOODLE_502_STABLE` application source |
| **Web Root ([DocumentRoot](#apache-virtualhost-and-documentroot))** | `/var/www/html/moodle/public` | Publicly served directory in Moodle 5.2 |
| **Uploaded & Cached Files ([`moodledata`](#moodledata))** | `/var/moodledata` | Non-webroot data directory (`www-data:www-data`, `770`) |
| **PHP Config ([`php.ini`](#php-configuration-phpini))** | `/etc/php/8.5/apache2/php.ini`, `/etc/php/8.5/cli/php.ini` | PHP runtime settings (`max_input_vars = 5000`) |
| **Apache Site Config** | `/etc/apache2/sites-available/moodle.conf` | [VirtualHost](#apache-virtualhost-and-documentroot) for `moodle.school.local` |
| **Apache Logs** | `/var/log/apache2/moodle_error.log`, `/var/log/apache2/moodle_access.log` | Web server error and access logs |
| **Moodle [Cron](#cron)** | `/var/www/html/moodle/admin/cli/cron.php` (`www-data` crontab) | Runs Moodle background tasks every minute |

---

## 11. MariaDB Database Server Setup (`Instruction.md` Step 5 — `Database-VM`)

### Commands Run (`bash` on `database-vm`)
1. **Install [MariaDB](#mariadb) Server:**
   ```bash
   sudo apt update && sudo apt install -y mariadb-server
   ```
2. **Bind MariaDB to `192.168.30.10` and verify port [`3306`](#common-ports):**
   ```bash
   sudo sed -i 's/^bind-address\s*=.*/bind-address = 192.168.30.10/' /etc/mysql/mariadb.conf.d/50-server.cnf
   sudo systemctl restart mariadb
   grep -n '^bind-address' /etc/mysql/mariadb.conf.d/50-server.cnf
   ss -tlnp | grep 3306
   ```
   - Verified [`bind-address`](#bind-address) `= 192.168.30.10` (line `27`) and `LISTEN 192.168.30.10:3306`.
   - Added `skip-name-resolve` (line `28` of `/etc/mysql/mariadb.conf.d/50-server.cnf`) so MariaDB does not attempt reverse-DNS lookups on `192.168.20.10` when `DBNET` is isolated from DNS/internet — verified drop in `https://zenbook-14.tail8a5773.ts.net` response time from `10.078s` to `0.072s` (`HTTP 303`).
3. **Create the `moodle` database ([`utf8mb4`](#utf8mb4)) and `moodleuser` (restricted to `192.168.20.10`):**
   ```bash
   sudo mariadb -e "CREATE DATABASE IF NOT EXISTS moodle DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; CREATE USER IF NOT EXISTS 'moodleuser'@'192.168.20.10' IDENTIFIED BY '<strong-password>'; GRANT ALL PRIVILEGES ON moodle.* TO 'moodleuser'@'192.168.20.10'; FLUSH PRIVILEGES; SHOW DATABASES; SELECT User, Host FROM mysql.user WHERE User='moodleuser';"
   ```
   - Verified `moodle` database exists and `'moodleuser'@'192.168.20.10'` is authorized only from `Moodle-Web-VM`.

### Database Server — Data & Configuration Storage Paths
| Component | Path on `Database-VM` | Purpose |
|---|---|---|
| **MariaDB Server Config** | `/etc/mysql/mariadb.conf.d/50-server.cnf` | Sets [`bind-address`](#bind-address) `= 192.168.30.10` and server defaults |
| **Moodle Database Data** | `/var/lib/mariadb/moodle` | Stores all Moodle database tables and records (`mdl_*`) |
| **MariaDB Logs** | `/var/log/mysql/` | Database error and diagnostic logs |

---

## 12. Moodle Web Setup, Synthetic Records & Firewall Tightening (`Instruction.md` Step 7 — Completed)

### 1. Host Name Resolution (CachyOS `fish`)
Mapped `moodle.school.local` to `Moodle-Web-VM` (`192.168.20.10`):
```fish
echo "192.168.20.10 moodle.school.local" | sudo tee -a /etc/hosts
```

### 2. PHP 8.5 [PCRE JIT](#pcre-jit) Fix (`Moodle-Web-VM`)
Silenced the Ubuntu 26.04 AppArmor/PCRE JIT memory allocation warning during `install.php`:
```bash
echo "pcre.jit = 0" | sudo tee /etc/php/8.5/apache2/conf.d/99-moodle.ini && sudo systemctl restart apache2
```

### 3. Moodle [`config.php`](#configphp) & Web Installer (`Moodle-Web-VM`)
- Created `/var/www/html/moodle/config.php` (`root:www-data`, `chmod 640`) connecting Moodle (`http://moodle.school.local`, `/var/moodledata`) to MariaDB at `192.168.30.10:3306` (`moodle` DB, `moodleuser`, `mdl_` prefix, `utf8mb4_unicode_ci`).
- Passed all minimum server checks in the web installer, initialized **`490` database tables** on `Database-VM`, and configured the `admin` account and site **`FCDS School Moodle`** (`FCDS-LMS`).

### 4. [Synthetic Data](#synthetic-data) Generation (`Moodle-Web-VM`)
Used Moodle's CLI test course generator (`cfg.php` + `maketestcourse.php`) to populate synthetic courses, users, enrollments, and files in `/var/moodledata/filedir`:
```bash
CFG=$(ls /var/www/html/moodle/admin/cli/cfg.php /var/www/html/moodle/public/admin/cli/cfg.php 2>/dev/null | head -n 1) && GEN=$(ls /var/www/html/moodle/public/admin/tool/generator/cli/maketestcourse.php /var/www/html/moodle/admin/tool/generator/cli/maketestcourse.php 2>/dev/null | head -n 1) && sudo -u www-data php "$CFG" --name=debug --set=32767 && sudo -u www-data php "$GEN" --shortname=FCDS101 --size=XS --fixeddataset && sudo -u www-data php "$GEN" --shortname=NETSEC201 --size=XS --fixeddataset && sudo -u www-data php "$CFG" --name=debug --set=0
```

### 5. Firewall Tightening (`pfSense-Firewall`)
In `https://192.168.56.2` → **Firewall → Rules**:
- Disabled temporary outbound internet rules on both **DMZ** and **DBNET** tabs and clicked **Apply Changes**.
- Added an explicit **`Reject`** (`IPv4 Any`, `DMZ subnets` → `Any`, *Reject DMZ outbound cleanly*) rule at the bottom of the **DMZ** tab (below `Allow Moodle to MariaDB`) so outbound internet remains 100% blocked while Moodle receives an instant rejection (`< 1 ms`) instead of hanging on silent-drop DNS/update timeouts.
- Active cross-zone traffic is strictly limited to **`Allow Moodle to MariaDB`** (`192.168.20.10` → `192.168.30.10`, [TCP](#tcp-and-udp) [`3306`](#common-ports)) on `DMZ`, with zero outbound rules on `DBNET`.

### 6. Verified Evidence (`Database-VM`)
```bash
sudo mariadb moodle -e "SELECT id, shortname, fullname FROM mdl_course; SELECT COUNT(*) AS total_users FROM mdl_user; SELECT COUNT(*) AS total_tables FROM information_schema.tables WHERE table_schema='moodle';" && (ping -c 2 -W 2 1.1.1.1 || echo "DBNET internet BLOCKED as expected!")
```
- **Courses (`mdl_course`):** `4` rows (`FCDS-LMS`, `go on`, `FCDS101`, `NETSEC201`)
- **Users (`mdl_user`):** `3` rows
- **Tables (`moodle` schema):** `490` tables
- **Network Isolation:** `ping 1.1.1.1` from `Database-VM` returned **`100% packet loss`** (`DBNET internet BLOCKED as expected!`), while `http://moodle.school.local` remains reachable from the CachyOS host.

---

## 13. Public User Access (Tailscale Funnel) & Tailscale-Only Admin Access

### Architecture
[Tailscale](#tailscale-and-tailnet) runs on the **CachyOS host** (`zenbook-14`, `100.76.195.76`) using [**Tailscale Funnel**](#tailscale-funnel) (`https://zenbook-14.tail8a5773.ts.net (Funnel on)`) to publish Moodle publicly for normal users/students over HTTPS without requiring Tailscale on their devices. At the same time, Apache on `Moodle-Web-VM` restricts `/admin/*` strictly to authenticated Tailscale users, while SSH (`22`), `pfSense-Firewall` (`443`), and `Database-VM` (`3306`) remain 100% private.

### Commands Run on CachyOS (`fish`)
1. **Install Tailscale, allow `tailscale0` in UFW, and join Tailnet:**
   ```fish
   sudo pacman -S tailscale
   sudo systemctl enable --now tailscaled
   sudo ufw allow in on tailscale0
   sudo tailscale up
   ```
2. **Enable MagicDNS, HTTPS Certificates & Tailscale Funnel** in Tailscale Admin Console (`Network → DNS` and `f/funnel`).
3. **Publish Moodle publicly over HTTPS (`Tailscale Funnel`):**
   ```fish
   sudo tailscale funnel --bg http://192.168.20.10:80
   tailscale funnel status
   ```
   - Verified `https://zenbook-14.tail8a5773.ts.net (Funnel on)` → `proxy http://192.168.20.10:80`.
   - *(To turn off public Funnel anytime and return to Tailnet-only: `sudo tailscale funnel --https=443 off`.)*

### Split Admin/Public Access, 4-Layer Admin Lockdown & Account Lockout
- **Layer 1 — Apache `/admin` & `.git` Guard (`/etc/apache2/sites-available/moodle.conf`):**
  - Added `<LocationMatch "^/admin">` requiring `expr "tolower(%{HTTP:Tailscale-User-Login}) in { 'songvansak19@github', 'kagekishi@github', 'sakvansong059@gmail.com', 'sreuvisal95@gmail.com', 'sarimsereyboth@gmail.com' }"`. Tailscale automatically injects `Tailscale-User-Login` for authenticated Tailnet requests and strips spoofed headers on public Funnel traffic, returning **`403 Forbidden`** to both public users and any unapproved Tailscale accounts on `/admin/*`.
  - Added `<LocationMatch "/\.git">` `Require all denied` to block `.git` exposure.
- **Layer 2 — Moodle Application Guard (`/var/www/html/moodle/admin_guard.php`, `640` `root:www-data`):**
  - Included from `config.php` before `lib/setup.php` (skips CLI scripts).
  - Verifies `REMOTE_ADDR === '192.168.56.1'` AND `HTTP_TAILSCALE_USER_LOGIN` matches the Designated Admin Tailscale allowlist (`songvansak19@github`, `KageKishi@github`, `sakvansong059@gmail.com`, `sreuvisal95@gmail.com`, `sarimsereyboth@gmail.com`).
  - For all non-designated devices: strips `$CFG->siteadmins = '';` across all URLs and **hard-blocks `POST /login/index.php` for `admin` (or any email resolving to `admin` in `mdl_user`) with `HTTP 403 Forbidden`** — preventing admin login even if an attacker knows the exact credentials.
- **Layer 3 — `Database-VM` Host [UFW](#ufw) Firewall:**
  - `ufw default deny incoming`, `allow from 192.168.20.10 to any port 3306 proto tcp`, `allow from 192.168.56.1 to any port 22 proto tcp`.
- **Layer 4 — `pfSense-Firewall` LAN Hardening:**
  - Restricted the `LAN` `IPv4 *` Allow rule from `LAN subnets` to single host **`192.168.56.1`** (CachyOS Admin host only).
- **Moodle [Account Lockout](#account-lockout) & Switchable Helper (`security/toggle-lockout.fish`):**
  - Enabled `lockoutthreshold = 3`, `lockoutwindow = 1800`, `lockoutduration = 1800` via `admin/cli/cfg.php`.
  - Created `security/toggle-lockout.fish` (`on` / `off` / `status`) so lockout can be toggled easily for Scope 2 demos.
- **Verified Live Test Results (`security/verify-admin-lockdown.fish`):**
  - Public [Tailscale Funnel](#tailscale-funnel) (`103.84.155.153`) `POST /login/index.php` (`username=admin`) → **`HTTP 403 Forbidden`** (hard-blocked)
  - Public [Tailscale Funnel](#tailscale-funnel) (`103.84.155.153`) `/admin/` (no header & **spoofed** `Tailscale-User-Login: songvansak19@github`) → **`HTTP 403 Forbidden`** (confirms Tailscale strips untrusted identity headers)
  - `songvansak19@github` (Tailnet) `/admin/` → **`HTTP 303`** (allowed)
  - Direct TCP `192.168.30.10:3306` from CachyOS (`192.168.56.1`) → **BLOCKED** (enforced by `Database-VM` UFW)
  - `/.git/HEAD` → **`HTTP 403 Forbidden`** (`0.004s`)
  - **Defense-in-Depth Note:** Because `/login/index.php` is shared for normal students over public Funnel, always keep a strong private `admin` password and [Account Lockout](#account-lockout) enabled (`security/toggle-lockout.fish on`).

### Update Moodle [`config.php`](#configphp) (`Moodle-Web-VM`)
Updated `$CFG->wwwroot` to the Tailscale HTTPS URL, added [`$CFG->sslproxy = true;`](#sslproxy), and purged Moodle caches:
```bash
sudo sed -i -e "s|http://moodle.school.local|https://zenbook-14.tail8a5773.ts.net|g" -e "/sslproxy/d" -e "/wwwroot/a \$CFG->sslproxy = true;" /var/www/html/moodle/config.php
sudo -u www-data php /var/www/html/moodle/admin/cli/purge_caches.php
```
- Verified `$CFG->wwwroot = 'https://zenbook-14.tail8a5773.ts.net';` and `$CFG->sslproxy = true;`.

### Startup Helper & Teammate Sharing
- **Startup Helper (`libvirt/start-lab.fish` & `libvirt/fcds-lab.service`):** Starts all 3 VMs (`pfSense-Firewall`, `Database-VM`, `Moodle-Web-VM`), waits for `virbr-mgmt` if needed, restores CachyOS routes (`192.168.20.0/24` and `192.168.30.0/24` via `192.168.56.2`), and prints `tailscale serve status`. Can be run manually or enabled on boot via `fcds-lab.service`.
- **Teammate Admin Access:** Shared via **Tailscale Node Sharing** (`zenbook-14` → `...` → `Share...` in Tailscale Admin Console) so all 4 team members can access `/admin/*` on Tailscale's free plan without exposing other host devices.

### Internal Security Hardening (4 Upgrades — Completed)
1. **SSH Key-Only Auth & Hardening (`Moodle-Web-VM` & `Database-VM`):**
   - Generated `ed25519` keypair on CachyOS (`~/.ssh/id_ed25519`) and deployed via `ssh-copy-id` to both VMs.
   - Verified passwordless `BatchMode=yes` login, then locked `/etc/ssh/sshd_config.d/99-hardening.conf` (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin no`, `MaxAuthTries 3`, `LoginGraceTime 30`).
2. **`Moodle-Web-VM` Host [UFW](#ufw) Firewall:**
   - Enabled `ufw default deny incoming`, allowing **only** TCP `80` and TCP `22` from `192.168.56.1` (matching `Database-VM` UFW).
3. **Apache Security Headers, PHP Banner Hiding & Slowloris Protection:**
   - Enabled `mod_headers` and `mod_reqtimeout` via `/etc/apache2/conf-available/99-security-hardening.conf` (`ServerTokens Prod`, `ServerSignature Off`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, `Referrer-Policy: strict-origin-when-cross-origin`, `Permissions-Policy`, `RequestReadTimeout header=10-20,MinRate=500 body=20,MinRate=500`) and `expose_php = Off` in `99-moodle.ini`.
4. **Internal TLS 1.3 Encryption on [MariaDB](#mariadb) (`3306`):**
   - Generated private CA & server certificate on `Database-VM` (`/etc/mysql/ssl/{ca,server-cert,server-key}.pem` with SAN `IP:192.168.30.10`), enabled `/etc/mysql/mariadb.conf.d/60-tls.cnf` (`have_ssl = YES`, `require_secure_transport = ON`), and enforced `ALTER USER 'moodleuser'@'192.168.20.10' REQUIRE SSL;`.
   - Installed `/etc/ssl/certs/moodle-db-ca.pem` on `Moodle-Web-VM` and configured `'ssl' => 'require'` / `'sslca'` in `config.php` + TLS in `admin_guard.php`.
   - **Verified Live:** Cipher **`TLS_AES_256_GCM_SHA384`** active on port `3306`, and Moodle HTTPS responds `HTTP 200` (`0.293s`) / `/admin/` `HTTP 303` (`0.363s`).
5. **MariaDB Data-at-Rest Encryption (InnoDB AES-256 on `Database-VM`):**
   - Generated encrypted AES-256 keyfile (`/etc/mysql/encryption/keyfile.enc` + `keyfile.key`, `chmod 400`, `mysql:mysql`).
   - Enabled `file_key_management` plugin with `innodb_encrypt_tables = ON`, `innodb_encrypt_log = ON`, and `innodb_encryption_threads = 2` in `/etc/mysql/mariadb.conf.d/70-encryption.cnf`.
   - **Verified Live:** `INNODB_TABLESPACES_ENCRYPTION` confirmed all **`509` tablespaces** encrypted (`ENCRYPTION_SCHEME = 1`), zero plaintext found in `/var/lib/mariadb/moodle/mdl_user.ibd`, and Moodle HTTPS responds `HTTP 200` (`0.274s`).
   - *(Note: Losing `/etc/mysql/encryption/` makes encrypted `.ibd` files permanently unreadable.)*
6. **DBeaver Visual Admin Access (SSH `ed25519` Tunnel + TLS 1.3):**
   - Created least-privilege `'dbadmin'@'192.168.30.10'` (`REQUIRE SSL`, `moodle.*` only) so DBeaver on CachyOS manages `moodle` visually through the existing SSH tunnel without opening any new firewall ports.

### Password Hashing vs. MariaDB AES-256 Encryption Flow

![Password Hashing and MariaDB AES-256 Encryption Flow](./diagrams/password_encryption_flow.png)
*(Editable vector source: [`password_encryption_flow.svg`](./diagrams/password_encryption_flow.svg))*

- **Flow 1 — Storing a Password (Write Path):**
  1. The browser submits the password over **HTTPS (TLS 1.3)**.
  2. **Moodle (PHP)** inside `/var/www/html/moodle/public/lib/moodlelib.php` (`hash_internal_user_password()`) immediately performs **one-way SHA-512 hashing** (`$6$rounds=10000$<salt>$<hash>`) and discards the plaintext password.
  3. Moodle sends **only the hash** to `Database-VM` over **MariaDB TLS 1.3 (`TCP 3306`)** — MariaDB never sees the plaintext password.
  4. **MariaDB's C++ engine** (`file_key_management` in `/etc/mysql/mariadb.conf.d/70-encryption.cnf`) encrypts the entire `.ibd` table file with **two-way AES-256** using `/etc/mysql/encryption/keyfile.enc` before writing to `/var/lib/mariadb/moodle/mdl_user.ibd`.
- **Flow 2 — Verifying a Login (Read & Compare Path):**
  1. When a user logs in, MariaDB decrypts `mdl_user.ibd` in RAM with `keyfile.enc` and returns the **stored hash** over TLS 1.3.
  2. **Moodle** (`validate_internal_user_password()` / PHP `password_verify()`) extracts the same salt from the stored hash, re-hashes the typed password (`SHA-512 × 10,000` rounds), and compares both hashes in constant time.
  3. **Match** → authenticated session created; **Mismatch** → login rejected (`3` failed attempts → `30 min` [Account Lockout](#account-lockout)).

### 6-Layer Defense-in-Depth Security Summary

| Layer | Component | What It Enforces | What It Stops |
|---|---|---|---|
| **1. Edge & Transport** | [Tailscale Funnel](#tailscale-funnel) + [Tailnet](#tailscale-and-tailnet) | Public **HTTPS (TLS 1.3 + Let's Encrypt)**; **WireGuard** VPN for Designated Admins; strips spoofed `Tailscale-User-Login` headers. | Wi-Fi/ISP sniffing, DNS spoofing, and HTTP header spoofing. |
| **2. Network Gateway** | [`pfSense-Firewall`](#pfsense) + Isolated L2 Switches (`virbr-dmz`, `virbr-db`) | 4 segmented zones (`WAN`, `LAN`, `DMZ`, `DBNET`); `WAN` default deny; `LAN` restricted to `192.168.56.1`; `DMZ → DBNET` **TCP `3306` only**; outbound internet blocked/rejected. | External scans, direct DB exposure, lateral movement (`ping`/SSH between VMs), and reverse shells / data exfiltration. |
| **3. Host Endpoint** | Dual [UFW](#ufw) + Hardened [SSH](#ssh) (`Moodle-Web-VM` & `Database-VM`) | Per-VM `UFW` (`80`/`22` on Web, `3306`/`22` on DB) + **SSH `ed25519` key-only** (`PasswordAuthentication no`, `PermitRootLogin no`). | SSH password brute-force and unauthorized local-network connections. |
| **4. Web Server** | Apache 2 + PHP 8.5 (`Moodle-Web-VM`) | `/admin/*` restricted to 5 allowlisted Tailscale logins (`403`), `/.git` denied (`403`), `expose_php = Off`, security headers (`nosniff`, `SAMEORIGIN`, `Referrer-Policy`, `Permissions-Policy`), Slowloris `mod_reqtimeout`. | Unauthorized `/admin/*` access, `.git` leaks, clickjacking/MIME sniffing, and Slowloris DoS. |
| **5. Application** | Moodle 5.2 + `admin_guard.php` | Hard-blocks `admin` login (username or email) with `403` and strips `$CFG->siteadmins` on non-designated devices; [Account Lockout](#account-lockout) (`3` tries → `30 min`); [`/var/moodledata`](#moodledata) outside webroot (`770`); [`config.php`](#configphp) (`640`); prepared statements. | Unauthorized admin login even with leaked credentials, brute-force, SQL injection, and direct upload access. |
| **6. Database & Crypto** | [MariaDB](#mariadb) `11.8.6` (`Database-VM`) | Least-privilege `'moodleuser'@'192.168.20.10'` & `'dbadmin'@'192.168.30.10'` (`moodle.*` only); **TLS 1.3** (`TLS_AES_256_GCM_SHA384`, `REQUIRE SSL`); **InnoDB AES-256** at rest (`509` tables); **SHA-512** password hashes. | Internal SQL sniffing, unauthorized DB clients, stolen-disk data leaks, and password recovery from DB dumps. |

---

## 14. Data & Configuration Storage Summary (Moodle & Database Lead)

| Machine | Component | Exact Path | Permissions / Owner | What Is Stored |
|---|---|---|---|---|
| **Moodle-Web-VM** | Moodle Codebase | `/var/www/html/moodle` | `root:root` (`755`) | `MOODLE_502_STABLE` PHP source files |
| **Moodle-Web-VM** | Web Root ([DocumentRoot](#apache-virtualhost-and-documentroot)) | `/var/www/html/moodle/public` | `root:root` (`755`) | Public web entrypoints served by Apache |
| **Moodle-Web-VM** | Moodle Config ([`config.php`](#configphp)) | `/var/www/html/moodle/config.php`, `admin_guard.php` | `root:www-data` (`640`) | DB host (`192.168.30.10`), credentials, `wwwroot` (`https://zenbook-14.tail8a5773.ts.net`), [`sslproxy = true`](#sslproxy), `disableupdatenotifications`, Tailscale Admin Guard |
| **Moodle-Web-VM** | Moodle Data ([`moodledata`](#moodledata)) | `/var/moodledata` (`filedir/`) | `www-data:www-data` (`770`) | Uploaded course files, caches, and sessions (outside webroot) |
| **Moodle-Web-VM** | Apache VirtualHost | `/etc/apache2/sites-available/moodle.conf` | `root:root` (`644`) | `moodle.school.local` HTTP config, `/admin` Tailscale-only guard, & `.git` deny |
| **Moodle-Web-VM** | PHP Config ([`php.ini`](#php-configuration-phpini)) | `/etc/php/8.5/apache2/php.ini`, `conf.d/99-moodle.ini` | `root:root` (`644`) | `max_input_vars = 5000`, `pcre.jit = 0`, OPcache (`256 MB`, `30000` files, `validate_timestamps = 0`) |
| **Moodle-Web-VM** | Moodle [Cron](#cron) | `www-data` crontab (`/var/www/html/moodle/admin/cli/cron.php`) | `www-data` | Scheduled background tasks running every minute |
| **Database-VM** | MariaDB Config & [UFW](#ufw) | `/etc/mysql/mariadb.conf.d/{50-server,60-tls,70-encryption}.cnf`, `/etc/mysql/encryption/`, `ufw` | `root:root` / `mysql:mysql` (`400`) | [`bind-address`](#bind-address) `= 192.168.30.10`, `skip-name-resolve`, TLS 1.3 (`REQUIRE SSL`), AES-256 keyfile, & UFW (`3306` from `.20.10`, `22` from `.56.1`) |
| **Database-VM** | Moodle Database Data | `/var/lib/mariadb/moodle` | `mysql:mysql` | All `490` Moodle tables (`mdl_course`, `mdl_user`, etc.) |
| **Database-VM** | MariaDB Logs | `/var/log/mysql/` | `mysql:adm` | Database error and diagnostic logs |
| **CachyOS Host** | Local DNS Mapping | `/etc/hosts` | `root:root` (`644`) | `192.168.20.10 moodle.school.local` |
| **CachyOS Host** | VM Disks & Networks | `/var/lib/libvirt/images/*.qcow2`, `libvirt/networks/*.xml` | `libvirt-qemu` / repo | Thin-provisioned VM disks & reproducible network XMLs |
| **CachyOS Host** | Lab Startup Script & Tailscale | `libvirt/start-lab.fish`, `libvirt/fcds-lab.service`, `security/toggle-lockout.fish`, `security/verify-admin-lockdown.fish`, [`tailscale serve`](#tailscale-serve) | `songvansak` / `systemd` / `tailscaled` | Auto-start/manual VM & route startup, lockout toggle, lockdown verifier, & `https://zenbook-14.tail8a5773.ts.net` Funnel proxy |

### Project Folder Skeleton & File Guide (Organized by Scope)

```text
FCDS_Project/
├── .gitignore
├── AGENTS.md
├── Instruction.md
├── README.md
├── docs/
│   ├── SETUP_LOG.md
│   └── diagrams/
│       ├── network_architecture.png
│       ├── network_architecture.svg
│       ├── password_encryption_flow.png
│       └── password_encryption_flow.svg
├── scope1-infrastructure/
│   ├── backup/
│   │   ├── backup-db-to-gdrive.fish
│   │   ├── fcds-db-backup.service
│   │   ├── fcds-db-backup.timer
│   │   └── restore-db-from-backup.fish
│   └── libvirt/
│       ├── fcds-lab.service
│       ├── setup.fish
│       ├── start-lab.fish
│       └── networks/
│           ├── dbnet.xml
│           ├── dmz.xml
│           └── management.xml
└── scope2-security/
    ├── ATTACK_STRATEGIES.md
    ├── admin_guard.php
    ├── toggle-lockout.fish
    └── verify-admin-lockdown.fish
```

| File | Scope | What It Does |
|---|---|---|
| `.gitignore` | Root | Excludes huge binary VM images (`*.qcow2`, `*.img`, `*.iso`) so Git stays lightweight and clean. |
| `AGENTS.md` | Root | Project rule instructing the AI assistant to keep `docs/SETUP_LOG.md` updated automatically after every milestone. |
| `Instruction.md` | Root | Original project specification, architecture requirements, and team role assignments. |
| `README.md` | Root | Main GitHub landing page linking all Scope 1 & Scope 2 files, diagrams, and quick-start commands. |
| `docs/SETUP_LOG.md` | Docs | This complete step-by-step build log, 6-layer security summary, data/config storage reference, and clickable [Technical Glossary](#16-technical-glossary). |
| `docs/diagrams/network_architecture.png` / `.svg` | Docs | High-res architecture diagram (`PNG`) and editable vector source (`SVG`) of all 4 zones, VMs, and firewall rules. |
| `docs/diagrams/password_encryption_flow.png` / `.svg` | Docs | Visual diagram (`PNG` / `SVG`) explaining Moodle SHA-512 password hashing vs. MariaDB AES-256 disk encryption and login verification. |
| `scope1-infrastructure/backup/backup-db-to-gdrive.fish` | Scope 1 | Smart encrypted backup script: dumps `moodle` over SSH + TLS (`--skip-dump-date`), skips if SHA-256 unchanged, AES-256-CBC encrypts (`~/.config/fcds-backup/backup.key`), uploads to Google Drive via `rclone`, and retains the last 7 snapshots. |
| `scope1-infrastructure/backup/restore-db-from-backup.fish` | Scope 1 | Interactive helper to decrypt (`.sql.gz.enc`), decompress, and restore a backup directly into `Database-VM` over SSH + TLS. |
| `scope1-infrastructure/backup/fcds-db-backup.service` / `.timer` | Scope 1 | `systemd` user service and daily `12:00 PM` (`Persistent=true`) timer installed in `~/.config/systemd/user/` for unattended CachyOS backups. |
| `scope1-infrastructure/libvirt/fcds-lab.service` | Scope 1 | `systemd` service unit that runs `start-lab.fish` automatically when your laptop boots. |
| `scope1-infrastructure/libvirt/setup.fish` | Scope 1 | Idempotent `fish` script to define, autostart, and start the 3 custom virtual switches from XML. |
| `scope1-infrastructure/libvirt/start-lab.fish` | Scope 1 | Starts all 3 VMs, restores CachyOS host routes (`192.168.20.0/24` & `.30.0/24`), and prints `tailscale serve status`. |
| `scope1-infrastructure/libvirt/networks/management.xml` | Scope 1 | Defines `virbr-mgmt` (`192.168.56.0/24`, host `.1`, [NAT](#nat)) for admin browser, [SSH](#ssh), and [Tailscale](#tailscale-and-tailnet). |
| `scope1-infrastructure/libvirt/networks/dmz.xml` | Scope 1 | Defines `virbr-dmz` as an isolated [Layer-2 switch](#virtual-bridge-and-layer-2-switch) (no host IP/[DHCP](#dhcp)) for `Moodle-Web-VM`. |
| `scope1-infrastructure/libvirt/networks/dbnet.xml` | Scope 1 | Defines `virbr-db` as an isolated [Layer-2 switch](#virtual-bridge-and-layer-2-switch) (no host IP/[DHCP](#dhcp)) for `Database-VM`. |
| `scope2-security/ATTACK_STRATEGIES.md` | Scope 2 | Scope 2 plan covering candidate attacks, the brute-force playbook, layered mitigations, and Before/After table. |
| `scope2-security/admin_guard.php` | Scope 2 | Deployed to `/var/www/html/moodle/admin_guard.php`; hard-blocks `admin` login (username or email) with `403` and strips `$CFG->siteadmins` for any non-designated device. |
| `scope2-security/toggle-lockout.fish` | Scope 2 | Switches Moodle [Account Lockout](#account-lockout) `on`, `off`, or checks `status` over SSH for Scope 2 demos. |
| `scope2-security/verify-admin-lockdown.fish` | Scope 2 | Automated 5-point live checker testing public student access, `admin` hard-block, header anti-spoofing, Tailscale Admin access, and [MariaDB](#mariadb) `3306` isolation. |

---

## 15. Progress Checklist (`Instruction.md`)
- [x] **Step 1:** Host VM software (`libvirt`, `virt-manager`, `qemu-desktop`) & UFW `virbr0`
- [x] **Step 2:** Virtual networks (`default`, `management`, `dmz`, `dbnet`) & repo configs
- [x] **Step 3A:** Install `pfSense 2.9.2-RELEASE`, detach `pfsense-installer.img`, and boot from `pfSense-Firewall.qcow2`
- [x] **Step 3B:** Assign `em0`–`em3` interfaces and static IPs (`192.168.56.2`, `192.168.20.1`, `192.168.30.1`)
- [x] **Step 3C:** Complete pfSense Web UI Setup Wizard, rename `OPT1`/`OPT2` → `DMZ`/`DBNET`, and apply firewall rules
- [x] **Step 4:** Ubuntu Server `26.04.1 LTS` installed on `Moodle-Web-VM` (`192.168.20.10`) and `Database-VM` (`192.168.30.10`)
- [x] **Step 5:** MariaDB installed and configured on `Database-VM` (`moodle` DB + `'moodleuser'@'192.168.20.10'`)
- [x] **Step 6:** Apache, PHP `8.5.4`, Moodle `5.2`, and cron job configured on `Moodle-Web-VM`
- [x] **Step 7:** Web installer completed (`490` tables), synthetic records generated (`FCDS101`, `NETSEC201`), pfSense outbound rules tightened, and DBNET isolation verified
- [x] **Tailscale Funnel (Public Users) + Tailscale-Only `/admin/*` Guard + Switchable Account Lockout:** `https://zenbook-14.tail8a5773.ts.net` public for students, `403` on `/admin/*` for non-Tailnet users, and `security/toggle-lockout.fish` ready
- [x] **Internal Hardening (5 Upgrades):** SSH key-only auth (`ed25519`), `Moodle-Web-VM` UFW, Apache security headers & Slowloris `mod_reqtimeout`, MariaDB `3306` TLS 1.3 (`TLS_AES_256_GCM_SHA384` + `REQUIRE SSL`), and MariaDB InnoDB AES-256 Data-at-Rest Encryption
- [x] **Off-Site Encrypted Database Backup to Google Drive:** Initial compressed backup uploaded to private `FCDS_Database_Backups` folder (`moodle-backup-20261217.sql.gz`), plus automated smart daily backup pipeline (`scope1-infrastructure/backup/backup-db-to-gdrive.fish`, `restore-db-from-backup.fish`, `fcds-db-backup.{service,timer}` installed in `~/.config/systemd/user/` for daily `12:00 PM` with `Persistent=true`, SHA-256 change-detection, `openssl` AES-256-CBC PBKDF2 encryption using `~/.config/fcds-backup/backup.key`, and 7-backup retention via `rclone`).

---

## 16. Technical Glossary

### QEMU
**Quick Emulator** — the core open-source emulator/hypervisor that creates virtual hardware (virtual CPUs, memory, disk controllers, and network cards) for each VM.

### KVM
**Kernel-based Virtual Machine** — a Linux kernel module (`/dev/kvm`) that lets QEMU run VM instructions directly on your physical Intel CPU instead of emulating every instruction in software, giving near-native speed.

### libvirt and virsh
- **`libvirt`**: The background management daemon (`libvirtd`) that starts, stops, and wires VMs, storage pools, and virtual networks together.
- **`virsh`**: The official command-line tool for talking to `libvirtd` (used in `virsh net-start`, `virsh destroy`, `virsh detach-disk`, etc.).

### virt-manager and virt-install
- **`virt-manager`**: The graphical desktop app (**Virtual Machine Manager**) for viewing VM screens and managing hardware.
- **`virt-install`**: The CLI tool used to create new VMs from scripts/commands instead of clicking through the wizard.

### dnsmasq
A lightweight DNS forwarder and [DHCP](#dhcp) server that `libvirt` automatically runs on `NAT` networks (like `default` / `virbr0`) so VMs get an IP address and resolve domain names.

### UEFI and OVMF
- **UEFI**: Modern replacement for legacy BIOS firmware used to boot operating systems.
- **OVMF** (`edk2-ovmf`): Open-source UEFI firmware packaged for QEMU/KVM virtual machines.

### Btrfs CoW
**Copy-on-Write** — Btrfs's default behavior of writing modified data blocks to new locations instead of overwriting in place. Great for snapshots, but slow and fragmented for large, constantly changing VM disk files — which is why we disabled CoW on `/var/lib/libvirt/images` using `chattr +C`.

### qcow2
**QEMU Copy-On-Write v2** — the standard QEMU virtual hard-drive file format. It is **thin-provisioned** (a `25 GB` virtual disk only uses as much real disk space on your laptop as the data actually inside it) and supports VM snapshots.

### Storage Pool
A directory or disk location registered with `libvirt` (here `/var/lib/libvirt/images` as the `default` pool) where `libvirtd` is authorized to create and manage VM disk files.

### Virtual Bridge and Layer-2 Switch
A software-based network switch inside Linux (`virbr0`, `virbr-mgmt`, `virbr-dmz`, `virbr-db`). Just like a physical Ethernet switch, VMs plug their virtual network cables into a bridge to talk at Layer 2 (MAC addresses).

### STP
**Spanning Tree Protocol** — a network loop-prevention protocol (`stp='on'`). Setting `delay='0'` tells the virtual bridge to start forwarding packets immediately instead of pausing 15–30 seconds on link-up.

### NAT
**Network Address Translation** — translates private internal IPs (like `192.168.122.232`) into your laptop's IP so VMs can reach the internet outbound, while blocking unsolicited incoming connections from the outside.

### DMZ
**Demilitarized Zone** — a separated network segment (`192.168.20.0/24`) sitting between the untrusted outside network and your sensitive internal database network (`dbnet`). Even if a web server in the DMZ is compromised, firewall rules still limit what it can touch.

### pfSense
An open-source FreeBSD-based **router and firewall** distribution. In this lab, `pfSense-Firewall` routes traffic between all four networks (`WAN`, `LAN`, `DMZ`, `DBNET`) and enforces every firewall rule.

### UFW
**Uncomplicated Firewall** — the host firewall running on your CachyOS laptop. We added rules for `virbr0` and `virbr-mgmt` so UFW wouldn't block VM internet or your browser reaching `https://192.168.56.2`.

### DHCP
**Dynamic Host Configuration Protocol** — automatically hands out IP addresses, subnet masks, gateways, and DNS servers to devices when they join a network (used by `pfSense` `WAN` on `default`).

### Static IP
A manually assigned, permanent IP address that never changes (e.g., `192.168.20.10` for `Moodle-Web-VM`, `192.168.30.10` for `Database-VM`), so firewall rules and database configs always point to the exact right machine.

### Subnet and CIDR
- **Subnet**: A logical subdivision of an IP network (e.g., `192.168.20.0`).
- **CIDR (`/24`)**: Shorthand for the subnet mask (`255.255.255.0`), meaning the first 3 numbers (`192.168.20.x`) identify the network and `.1`–`.254` are usable host addresses.

### Gateway
The router IP address (`192.168.20.1` for `DMZ`, `192.168.30.1` for `DBNET`) that a VM sends traffic to whenever the destination is outside its own local subnet.

### DNS
**Domain Name System** — translates human-readable domain names (like `ubuntu.com` or `moodle.school.local`) into IP addresses (using `1.1.1.1` / `8.8.8.8`).

### RFC1918
The internet standard defining **private IPv4 address ranges** (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`). pfSense blocks RFC1918 addresses on WAN by default assuming WAN is a public internet IP — we unchecked it because our lab WAN is `192.168.122.232`.

### VirtIO and e1000
- **`VirtIO`**: High-speed paravirtualized disk/network driver built for Linux VMs (`Moodle-Web-VM`, `Database-VM`).
- **`e1000`**: Emulated Intel Gigabit Ethernet card — slightly slower than VirtIO, but rock-solid and universally supported by FreeBSD/pfSense out of the box.

### ZFS
An advanced filesystem and volume manager used by pfSense (`pfSense-Firewall` installed onto a `7.0 GB` ZFS root pool) known for data integrity checksumming and snapshots.

### TCP and UDP
The two main transport protocols over IP:
- **TCP**: Reliable, connection-oriented (used by web traffic `HTTP`/`HTTPS` and database connections `MariaDB`).
- **UDP**: Fast, connectionless (used by most **DNS** lookups — which is why temporary outbound `apt` rules need `Any` instead of `TCP` only).

### Common Ports
Numbers identifying which service/app receives network traffic on an IP:
- **`80`**: HTTP (unencrypted web traffic, e.g., initial Moodle setup).
- **`443`**: HTTPS (encrypted web traffic, e.g., pfSense Web UI).
- **`3306`**: MySQL / MariaDB database port (opened *only* from `192.168.20.10` → `192.168.30.10`).

### SSH
**Secure Shell** — encrypted remote terminal protocol (TCP port `22`) used to connect from your CachyOS terminal into `Moodle-Web-VM` (`192.168.20.10`) and `Database-VM` (`192.168.30.10`) for easy copy-paste administration.

### LVM
**Logical Volume Manager** — Ubuntu Server's default disk layer (`ubuntu-vg` volume group, `ubuntu-lv` logical volume) that allows resizing `/` later without reformatting the disk.

### Apache VirtualHost and DocumentRoot
- **VirtualHost**: An Apache configuration block (`/etc/apache2/sites-available/moodle.conf`) that maps a domain name (`moodle.school.local`) to a specific directory and log files.
- **DocumentRoot**: The folder Apache serves over HTTP (`/var/www/html/moodle/public` in Moodle 5.2).

### moodledata
Moodle's dedicated data directory (`/var/moodledata`) stored **outside** the Apache `DocumentRoot` so uploaded course files, caches, and sessions cannot be fetched directly via URL.

### PHP Configuration (php.ini)
- **`php.ini`**: PHP's main configuration file (separate files for Apache `apache2/php.ini` and command-line `cli/php.ini`).
- **`max_input_vars`**: Maximum number of form fields PHP accepts in a single request; Moodle 5.2 requires `5000` or higher for large admin/course forms.

### www-data
The unprivileged Linux service user and group that Apache (`apache2`) runs as on Ubuntu. Giving `www-data` ownership of `/var/moodledata` (`770`) lets Moodle read/write uploads without running as `root`.

### MariaDB
An open-source relational database management system (fork of MySQL) running on `Database-VM` (`192.168.30.10:3306`) that stores Moodle's structured data (users, courses, grades, and settings).

### bind-address
A MariaDB/MySQL setting in `/etc/mysql/mariadb.conf.d/50-server.cnf` that controls which network IP the database listens on. Changing it from `127.0.0.1` to `192.168.30.10` allows `Moodle-Web-VM` to connect over `dbnet`.

### utf8mb4
Full 4-byte UTF-8 character encoding (`utf8mb4_unicode_ci`) required by Moodle so the database can store all international characters, math symbols, and emojis cleanly.

### Cron
A Linux scheduled-task runner (`crontab`) that executes `/var/www/html/moodle/admin/cli/cron.php` every minute as `www-data` to handle Moodle notifications, cleanups, and background jobs.

### config.php
Moodle's core configuration file (`/var/www/html/moodle/config.php`) storing the database connection (`dbhost`, `dbname`, `dbuser`, `dbpass`), `wwwroot` URL, and `dataroot` (`/var/moodledata`). Locked to `root:www-data` (`640`) so non-privileged users cannot read database credentials.

### PCRE JIT
**Perl-Compatible Regular Expressions Just-In-Time** compiler in PHP. Disabling it (`pcre.jit = 0` in `99-moodle.ini`) avoids memory-allocation warnings under stricter Linux security profiles on Ubuntu 26.04.

### Synthetic Data
Fake/test records (courses like `FCDS101` and `NETSEC201`, dummy users, activities, and generated files) created purely for lab testing and security demonstrations so no real student or personal data is ever exposed.

### Tailscale and Tailnet
**Tailscale** is a zero-config WireGuard mesh VPN; a **Tailnet** is your private encrypted network connecting only your authorized devices and teammates invited via **Node Sharing**.

### tailscale serve
A built-in Tailscale reverse proxy that provides automatic HTTPS certificates (`https://zenbook-14.tail8a5773.ts.net`) inside your private Tailnet and forwards traffic to an internal HTTP port (`http://192.168.20.10:80`).

### sslproxy
A Moodle `config.php` setting (`$CFG->sslproxy = true;`) telling Moodle that HTTPS is terminated at an upstream reverse proxy (`tailscale serve`), so Moodle generates `https://` links without causing redirect loops.

### Tailscale Funnel
A Tailscale feature (`tailscale funnel`) that exposes a local service (`http://192.168.20.10:80`) to the public internet over HTTPS (`https://zenbook-14.tail8a5773.ts.net`) without port forwarding, while automatically stripping any spoofed `Tailscale-User-Login` headers from public traffic.

### Account Lockout
A Moodle security policy (`lockoutthreshold = 3`, `lockoutwindow = 1800`, `lockoutduration = 1800`) that temporarily locks a user account for 30 minutes after 3 failed login attempts to defend against brute-force password guessing.
