# FCDS Project — Scope 2 Attack Strategies & Endpoint Security Plan

This document plans **Scope 2** of the FCDS lab: simulating a realistic security attack against our isolated 3-VM Moodle infrastructure and implementing layered **endpoint (OS + application)** and **network (gateway firewall)** defenses.

> **Safety Rule:** All tests run strictly inside the isolated virtual lab using dummy accounts (`demo_victim`, `teststudent`) and a tiny dummy wordlist. No external systems or real credentials are ever targeted.

---

## 1. Scope 2 Objective & Lab Topology

- **Goal:** Endpoint security covering both **network security** (`pfSense-Firewall` rules) and **system/application security** (`Moodle-Web-VM` OS + Moodle 5.2 app hardening).
- **Flow:** **Sarim Sereyboth's Attacker Laptop** (separate physical device) connects over **Tailscale** (`https://zenbook-14.tail8a5773.ts.net`) to simulate a remote Moodle Web Login Brute-Force attack against `Moodle-Web-VM` (`192.168.20.10`), while SSH/DB isolation checks run locally against `pfSense-Firewall` and `Moodle-Web-VM`.

```mermaid
flowchart LR
    ATK["Teammate Attacker Laptop (Sarim)\nSeparate Device via Tailscale\nPython / curl Brute-Force"]
    ADM["CachyOS Host (zenbook-14)\nTailscale Serve HTTPS Proxy\n192.168.56.1/24"]
    PFS["pfSense-Firewall\nem1 LAN: 192.168.56.2/24\nem2 DMZ: 192.168.20.1/24\nem3 DBNET: 192.168.30.1/24"]
    WEB["Moodle-Web-VM\nIP: 192.168.20.10/24\nFail2Ban + SSH Hardening + Moodle Lockout"]
    DB["Database-VM\nIP: 192.168.30.10/24\nMariaDB TCP 3306 Only"]

    ATK -->|"Simulated Web Brute-Force (HTTPS 443)"| ADM
    ADM -->|"Proxy HTTP 80 & Admin SSH 22"| PFS
    PFS -->|"DMZ Rules Enforced"| WEB
    WEB -->|"TCP 3306 Only"| DB
```

---

## 2. Candidate Attack Strategies Evaluated

| # | Attack Strategy | Target & Weakness Exploited | Endpoint + Network Mitigations | Status |
|---|---|---|---|---|
| **1** | **SSH & Moodle Brute-Force** | Unlimited login retries on SSH (`22`) and Moodle web login (`80`) with a weak dummy password | `Fail2Ban` + `sshd` hardening + Moodle Account Lockout + `pfSense` SSH IP allowlist | **Selected** |
| **2** | **Cleartext HTTP Credential Sniffing** | Unencrypted HTTP (`80`) login form captured via `tcpdump`/Wireshark | Enforce HTTPS (`tailscale serve` / TLS) + HTTP→HTTPS redirect | Covered in Scope 1 (`Tailscale HTTPS`) |
| **3** | **Network Recon & Direct DB (`3306`) Attack** | Port scanning (`nmap`) and attempting direct MariaDB connection to `192.168.30.10:3306` | `pfSense` `DMZ`/`DBNET` segmentation + MariaDB host binding (`'moodleuser'@'192.168.20.10'`) | Included in automated checker |
| **4** | **HTTP DoS / Slowloris Flood** | Exhausting Apache worker connections to deny service | `pfSense` connection rate-limiting + Apache `mod_reqtimeout` | Alternative |
| **5** | **Web Misconfiguration / `.git` & File Exposure** | Checking if `.git/`, directory listings, or `config.php` are exposed via HTTP | Apache `DocumentRoot /public`, `config.php` (`640`), `/var/moodledata` outside webroot | Included in automated checker |

**Why Attack #1 was chosen:** It clearly demonstrates **both** halves of the Scope 2 goal — **system/application endpoint security** (`Fail2Ban` + Moodle lockout + `sshd` hardening) and **network endpoint security** (`pfSense` blocking unauthorized SSH from `192.168.56.50`) — with an easy-to-follow live **Before vs. After** demo.

---

## 3. Selected Attack Playbook (SSH & Moodle Brute-Force)

### Phase A: Attacker Client Setup (Teammate Laptop via Tailscale)
- **Client:** Separate physical laptop (Sarim Sereyboth) connected to Tailscale (`zenbook-14` Node Sharing)
- **Target URL:** `https://zenbook-14.tail8a5773.ts.net` (proxied to `192.168.20.10:80` through `pfSense-Firewall`)
- **Tools:** `python3`, `curl`, `nmap` (no extra local VM needed)

### Phase B: Vulnerable Baseline ("Before" Demo)
1. Use a dummy Moodle test account (`teststudent`) with a weak password on `Moodle-Web-VM`.
2. From the teammate's laptop over Tailscale:
   - **Moodle Web Brute-Force:** Run a small `python3` script sending repeated `POST /login/index.php` requests to `https://zenbook-14.tail8a5773.ts.net` to show unlimited login attempts are accepted before lockout is enabled.
3. From the local host/lab check:
   - **Recon & SSH Check:** Verify `Database-VM` (`192.168.30.10:3306`) is unreachable from outside `DMZ` and demonstrate SSH hardening + `Fail2Ban` on `Moodle-Web-VM`.

### Phase C: Layered Mitigations ("Solution")
1. **Endpoint OS Hardening (`Moodle-Web-VM`):**
   - Remove the temporary `demo_victim` account.
   - Install & enable **`Fail2Ban`** (`sshd` jail: `maxretry = 3`, `findtime = 10m`, `bantime = 10m`, `ignoreip = 127.0.0.1/8 192.168.56.1`).
   - Harden `/etc/ssh/sshd_config.d/99-hardening.conf` (`PermitRootLogin no`, `MaxAuthTries 3`, `LoginGraceTime 30`).
2. **Endpoint Application Hardening (`Moodle 5.2`):**
   - Enable **Account Lockout** in **Site administration → Security → Site policies**:
     - `lockoutthreshold = 3` failed attempts
     - `lockoutwindow = 30 mins`
     - `lockoutduration = 30 mins`
3. **Network Gateway Hardening (`pfSense-Firewall`):**
   - Add a **Block** rule on `LAN` (placed *above* the default Allow-All rule): block `192.168.56.50` (`Attacker-VM`) from reaching `DMZ` or `DBNET` on TCP `22` (SSH), while keeping TCP `22` allowed for the Admin host (`192.168.56.1`).

### Phase D: Automated Verification ("After" Demo)
Create and run `security/check-protections.sh` to verify all protections automatically:
1. `Fail2Ban` service is **active** with `sshd` jail loaded on `Moodle-Web-VM`.
2. Moodle `lockoutthreshold` is set to **`3`** (`30 min` lockout).
3. `pfSense` blocks unauthorized SSH (`22`) and `DBNET` (`3306`) access from outside `DMZ`.
4. Legitimate Moodle service (`https://zenbook-14.tail8a5773.ts.net`) still responds cleanly (`HTTP 303` / `200`).

---

## 4. Before vs. After Evidence Table *(To Be Filled During Demo)*

| Test Case | "Before" (Vulnerable) | Mitigation Applied | "After" (Protected) |
|---|---|---|---|
| **SSH Brute-Force (`hydra` from `.56.50`)** | *Pending demo* | `Fail2Ban` + `sshd` hardening + `pfSense` SSH block | *Pending verification* |
| **Moodle Web Login Brute-Force** | *Pending demo* | Moodle `lockoutthreshold = 3` (`30 min` lock) | *Pending verification* |
| **Direct DB (`192.168.30.10:3306`) Recon** | *Pending demo* | `pfSense` `DMZ`/`DBNET` rules + MariaDB host binding | *Pending verification* |
| **Legitimate Admin & Student Access** | Working (`0.072s`) | `ignoreip = 192.168.56.1` + Tailscale HTTPS | *Pending verification* |

---

## 5. Team Responsibilities Mapping

| Team Member | Role | Scope 2 Contribution |
|---|---|---|
| **Sreu Visal** | Project coordinator & report editor | Organizes Before/After screenshots, timeline, and final report |
| **Lor Hengleap** | Network & gateway lead | Configures & documents `pfSense` `LAN → DMZ` SSH restriction rules |
| **Song Vansak** | Moodle & database lead | Configures Moodle Account Lockout, `Fail2Ban`/`sshd` hardening, and dummy test accounts |
| **Sarim Sereyboth** | Security simulation & checker lead | Runs `Attacker-VM` brute-force demo and implements automated verification script |
