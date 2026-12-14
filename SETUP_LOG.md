# FCDS Project — Setup Log & Command Reference

This document summarizes everything completed so far on the CachyOS host following `Instruction.md`: packages installed, ISOs/images downloaded, commands executed, what each step means, remaining tasks, and a clickable [Technical Glossary](#10-technical-glossary) for key terms.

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

## 9. Progress Checklist (`Instruction.md`)
- [x] **Step 1:** Host VM software (`libvirt`, `virt-manager`, `qemu-desktop`) & UFW `virbr0`
- [x] **Step 2:** Virtual networks (`default`, `management`, `dmz`, `dbnet`) & repo configs
- [x] **Step 3A:** Install `pfSense 2.9.2-RELEASE`, detach `pfsense-installer.img`, and boot from `pfSense-Firewall.qcow2`
- [x] **Step 3B:** Assign `em0`–`em3` interfaces and static IPs (`192.168.56.2`, `192.168.20.1`, `192.168.30.1`)
- [x] **Step 3C:** Complete pfSense Web UI Setup Wizard, rename `OPT1`/`OPT2` → `DMZ`/`DBNET`, and apply firewall rules
- [ ] **Step 4:** Complete Ubuntu Server installation on `Database-VM` (`192.168.30.10`) and `Moodle-Web-VM` (`192.168.20.10`) *(next)*
- [ ] **Step 5:** Install & configure MariaDB on `Database-VM`
- [ ] **Step 6:** Install Apache, PHP, and Moodle 5.2 on `Moodle-Web-VM`
- [ ] **Step 7:** Add CachyOS DMZ route (`192.168.20.0/24 via 192.168.56.2`) + `/etc/hosts` and open `http://moodle.school.local`

---

## 10. Technical Glossary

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
