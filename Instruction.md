Yes. For CachyOS, use \*\*QEMU/KVM with virt-manager\*\* as the VM software. The VMs will run \*\*pfSense\*\*, \*\*Ubuntu Server for Moodle\*\*, and \*\*Ubuntu Server for the database\*\*. The commands below are for that setup; run the Ubuntu commands inside the Ubuntu VMs.



The attached plan pins Moodle 4.4, which is out of security support. This guide uses Moodle 5.2 with Ubuntu 24.04’s PHP 8.3 and MariaDB 10.11 packages, which meet Moodle 5.2’s listed requirements. (\[Moodle release support](https://moodledev.io/general/releases), \[Moodle 5.2 requirements](https://moodledev.io/general/releases/5.2))



\## 1. Install the VM software on CachyOS



Open a terminal in CachyOS:



```bash

sudo pacman -S qemu-full virt-manager

sudo usermod -aG libvirt "$USER"

sudo systemctl enable --now libvirtd.socket

sudo virsh net-autostart default

```



Log out of CachyOS and log back in so the new group access takes effect. CachyOS’s \[QEMU and virt-manager guide](https://wiki.cachyos.org/virtualization/qemu\_and\_vmm\_setup/) has additional network settings if the default VM network doesn’t work.



\## 2. Create the virtual networks



Open \*\*Virtual Machine Manager\*\* and connect to \*\*QEMU/KVM system\*\*. In \*\*Edit → Connection Details → Virtual Networks\*\*, make sure the `default` network is active; it will provide internet access to pfSense’s WAN interface.



Create three more networks:



| Name | Mode | Use |

|---|---|---|

| `management` | NAT, subnet `192.168.56.0/24`; host bridge `192.168.56.1` | CachyOS laptop manages pfSense |

| `dmz` | Isolated, DHCP off | Moodle web server network |

| `dbnet` | Isolated, DHCP off | Database network |



The DMZ and database networks should have no host gateway address. pfSense will be the gateway for those networks.



\## 3. Create and configure the pfSense VM



Create a VM named `pfSense-Firewall`, with \*\*1 GB RAM, 1 CPU, and a 10 GB disk\*\*. Attach the pfSense ISO. Add four network adapters in this order:



1\. `default` network — WAN

2\. `management` network — management

3\. `dmz` network — Moodle server

4\. `dbnet` network — database server



For pfSense adapters, choose the \*\*E1000\*\* network model if virt-manager offers it. Install pfSense, then assign the adapters by their network names/order:



\- WAN: `default`

\- Management: `management`, address `192.168.56.2/24`

\- DMZ: `dmz`, address `192.168.20.1/24`

\- Database: `dbnet`, address `192.168.30.1/24`



From CachyOS, open `https://192.168.56.2` in a browser. Complete the setup and change the default password.



In pfSense firewall rules:



\- Allow the management network to reach the Moodle web server on ports 80 and 443.

\- Allow the Moodle server, `192.168.20.10`, to reach the database server, `192.168.30.10`, on TCP port 3306.

\- Temporarily allow the DMZ and database networks outbound access so the Ubuntu VMs can download updates. Tighten those rules after setup.

\- Do not create a WAN rule exposing database port 3306.



\## 4. Create the two Ubuntu Server VMs



Download the Ubuntu Server 24.04 ISO. Create:



\- `Moodle-Web-VM`: \*\*2 GB RAM, 2 CPUs, 25 GB disk\*\*, connected to `dmz`.

\- `Database-VM`: \*\*2 GB RAM, 2 CPUs, 20 GB disk\*\*, connected to `dbnet`.



During each Ubuntu installation, set the network address manually:



\- \*\*Moodle VM:\*\* `192.168.20.10/24`, gateway `192.168.20.1`

\- \*\*Database VM:\*\* `192.168.30.10/24`, gateway `192.168.30.1`



Use `1.1.1.1` as the DNS server during setup. Install OpenSSH only if you want to administer the VMs remotely; you can also use their VM consoles.



\## 5. Set up the database VM



On `Database-VM`, install MariaDB:



```bash

sudo apt update

sudo apt install -y mariadb-server

```



Edit `/etc/mysql/mariadb.conf.d/50-server.cnf` and set:



```ini

bind-address = 192.168.30.10

```



Restart MariaDB and create Moodle’s database and account:



```bash

sudo systemctl restart mariadb

sudo mysql

```



At the MariaDB prompt, enter these commands, replacing the example password with a strong password of your own:



```sql

CREATE DATABASE moodle DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4\_unicode\_ci;

CREATE USER 'moodleuser'@'192.168.20.10' IDENTIFIED BY 'replace-with-a-strong-password';

GRANT ALL PRIVILEGES ON moodle.\* TO 'moodleuser'@'192.168.20.10';

FLUSH PRIVILEGES;

EXIT;

```



\## 6. Install Moodle on the web VM



On `Moodle-Web-VM`, install Apache, PHP, Git, and Moodle’s PHP extensions:



```bash

sudo apt update

sudo apt install -y apache2 git libapache2-mod-php php php-mysql php-xml php-mbstring php-curl php-zip php-gd php-intl php-soap

php -v

php -m | grep -i sodium

```



Download the Moodle 5.2 stable branch:



```bash

sudo git clone -b MOODLE\_502\_STABLE https://github.com/moodle/moodle.git /var/www/html/moodle

```



Create Moodle’s data folder outside the website directory:



```bash

sudo mkdir -p /var/moodledata

sudo chown www-data:www-data /var/moodledata

sudo chmod 770 /var/moodledata

```



Edit `/etc/php/8.3/apache2/php.ini` and set `max\_input\_vars = 5000`. Moodle 5.2 requires this setting and the PHP Sodium extension. \[Moodle’s installation guide](https://docs.moodle.org/502/en/Installing\_Moodle) says the web root should be Moodle’s `public` directory and the data folder should be outside the web-accessible area.



Create the Apache site configuration:



```bash

sudo nano /etc/apache2/sites-available/moodle.conf

```



Add:



```apache

<VirtualHost \*:80>

&#x20;   ServerName moodle.school.local

&#x20;   DocumentRoot /var/www/html/moodle/public



&#x20;   <Directory /var/www/html/moodle/public>

&#x20;       AllowOverride All

&#x20;       Require all granted

&#x20;   </Directory>

</VirtualHost>

```



Enable it and restart Apache:



```bash

sudo a2enmod rewrite

sudo a2dissite 000-default

sudo a2ensite moodle

sudo systemctl restart apache2

```



\## 7. Open the site from CachyOS



Add a route on CachyOS so your laptop reaches the DMZ through pfSense:



```bash

sudo ip route add 192.168.20.0/24 via 192.168.56.2

```



Add this line to `/etc/hosts` on CachyOS:



```text

192.168.20.10 moodle.school.local

```



Then open `http://moodle.school.local`. In Moodle’s installer, enter:



\- Data directory: `/var/moodledata`

\- Database host: `192.168.30.10`

\- Database name: `moodle`

\- Database user: `moodleuser`

\- Database password: the password you created



Create your Moodle administrator account. If the installer asks you to save `config.php`, put it in `/var/www/html/moodle/`.



After the basic site works, add the project’s HTTPS configuration, Moodle cron task, and database backups. Keep the laptop awake while the VMs are running.

