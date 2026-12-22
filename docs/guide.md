# Running your own CList services server

This guide sets up your own copy of CList and its account server (kvstore) on
a VPS, at `https://clist.<your-domain>` and `https://kvstore.<your-domain>`.
People who use your CList keep their encrypted account data on your server
instead of someone else's.

Expect about an hour, most of it in part 2 (preparing the VPS).

**Contents**

1. [What you need](#1-what-you-need)
2. [Prepare and secure the VPS](#2-prepare-and-secure-the-vps)
3. [Install Docker](#3-install-docker)
4. [Install CList services](#4-install-clist-services)
5. [First login](#5-first-login)
6. [Upgrading](#6-upgrading)
7. [Backups](#7-backups)
8. [Troubleshooting](#8-troubleshooting)

---

## 1. What you need

- **A VPS** running Ubuntu 24.04 LTS. 1 CPU, 1 GB RAM and 20 GB of disk are enough for
  the core services. You need root or sudo access over SSH.
- **A domain name** you control, and access to its DNS settings.
- **An SSH key** on the computer you work from. If you don't have one, create it
  with `ssh-keygen -t ed25519` on your own computer (not on the VPS).

### DNS records

Create these records at your DNS provider, pointing at the VPS's public IP address:

| Type | Name      | Value            |
|------|-----------|------------------|
| A    | `clist`   | your VPS IPv4    |
| A    | `kvstore` | your VPS IPv4    |

If your VPS also has an IPv6 address, add matching `AAAA` records. **Don't add
`AAAA` records unless the server really answers on IPv6.** Let's Encrypt prefers
IPv6, and a wrong `AAAA` record makes certificate requests fail.

DNS changes can take a while to take effect. Check with `getent hosts clist.<your-domain>`.

---

## 2. Prepare and secure the VPS

A new VPS is reachable by the whole internet from the moment it starts, and
automated scanners will find it within minutes. Do these steps before installing
anything.

### 2.1 Log in and update

```bash
ssh root@<vps-ip>          # or the user your provider gave you
apt update && apt full-upgrade -y
reboot                     # if a new kernel was installed
```

### 2.2 Create your own user

Work as an ordinary user with `sudo`, not as root. Skip this step if your
provider already gave you a non-root sudo user (often called `ubuntu`).

```bash
adduser alice              # choose your own name
usermod -aG sudo alice
```

### 2.3 SSH keys only

From **your own computer**, copy your public key to the new user:

```bash
ssh-copy-id alice@<vps-ip>
```

Then check that `ssh alice@<vps-ip>` logs in without asking for a password.

Now turn off password logins and direct root logins. On the VPS:

```bash
sudo tee /etc/ssh/sshd_config.d/99-hardening.conf >/dev/null <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
sudo sshd -t && sudo systemctl reload ssh
```

**Keep your current SSH session open**, and test a *new* login from another
terminal before you log out. If something is wrong, you can still fix it from
the session that is already open.

### 2.4 Firewall

Allow only SSH and web traffic in:

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow OpenSSH         # allow SSH *before* enabling, or you lock yourself out
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 443/udp         # HTTP/3
sudo ufw enable
sudo ufw status verbose
```

Many providers also have their own firewall in their control panel ("security
group" or "cloud firewall"). If yours does, open the same ports there: TCP 22,
80 and 443, and UDP 443.

> **Docker and ufw.** Docker writes its own firewall rules. Any container port
> published in a Compose file (`ports:`) is reachable from the internet **even if
> ufw would block it**. This installer publishes only Caddy's ports 80 and 443;
> every other service is reachable only through Caddy. If you add a service
> yourself, don't give it a `ports:` entry. If you must, bind it to the server
> itself only, like this: `"127.0.0.1:8080:8080"`.

### 2.5 Automatic security updates

Ubuntu installs security updates automatically through `unattended-upgrades`.
Check that it is on:

```bash
systemctl status unattended-upgrades --no-pager
```

If it isn't installed: `sudo apt install unattended-upgrades && sudo dpkg-reconfigure -plow unattended-upgrades`.

Some updates need a reboot. When you log in, Ubuntu tells you if a restart is
required (or check whether the file `/var/run/reboot-required` exists).

### 2.6 Optional: fail2ban

With password logins turned off, SSH scanners can't get in, but they still fill
your logs. `fail2ban` blocks addresses that keep trying:

```bash
sudo apt install fail2ban      # its default settings protect SSH
```

---

## 3. Install Docker

Use Docker's own packages; Ubuntu's `docker.io` package is often out of date.
These are the steps from
[docs.docker.com/engine/install/ubuntu](https://docs.docker.com/engine/install/ubuntu/).
Check that page in case they have changed.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git rsync
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] \
https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

To run Docker without typing `sudo` each time, add yourself to the `docker`
group, then log out and back in:

```bash
sudo usermod -aG docker $USER
```

Being in the `docker` group is effectively root access to the machine, so add
only users you would trust with `sudo`.

---

## 4. Install CList services

```bash
git clone https://github.com/Downes/clist_services.git
cd clist_services
./setup.sh
```

`setup.sh` asks three things:

- **Base domain**, for example `example.org`. CList will be at `clist.example.org`
  and kvstore at `kvstore.example.org`.
- **Admin username(s)**: the account names that may change server settings in
  CList. You register these accounts yourself after setup (see part 5).
- **An email address**, which Let's Encrypt uses only to warn you about expiring
  certificates.

It then checks your DNS, downloads CList, builds kvstore, starts everything and
waits until kvstore answers over HTTPS.

**There are no passwords or keys to manage.** kvstore creates its own secret key
on first start and keeps it in its data volume.

The files `setup.sh` writes (`site.conf`, `compose.override.yml`, `Caddyfile`) are
specific to your server. To change your answers later, run `./setup.sh` again.

---

## 5. First login

1. Open `https://clist.<your-domain>`.
2. Choose to log in. Click **Change** next to the account server, choose
   `kvstore.<your-domain>`, and close the panel.
3. **Register** an account using one of the admin usernames you gave `setup.sh`.

Your password never leaves your browser. kvstore receives only a value derived
from it, so **nobody can recover a lost password, including you as the server
operator**. Write it down somewhere safe.

As an admin, the App Settings panel (under your account menu) lets you set
which add-on services your CList uses.

> **Registration is open.** Anyone who can reach your kvstore can register an
> account on it; it allows 5 registrations per hour from one address. Each account
> stores only its own encrypted data, but bear it in mind when choosing who you
> give the address to.

---

## 6. Upgrading

`versions.env` pins the exact versions of CList and kvstore you run. Updating
this repository (`git pull`) brings in new pinned versions that have been
tested together. Then:

```bash
git pull
./update-clist.sh                  # new CList files
docker compose up -d --build       # rebuilds kvstore if its version changed
```

Your accounts and settings live in Docker volumes and are not affected.

---

## 7. Backups

Everything that matters is in the `kvstore_data` volume: user accounts,
encrypted data, admin settings and kvstore's signing key. If you lose the signing
key, everyone has to log in again. If you lose the volume, every account is gone.

Back it up with:

```bash
docker run --rm -v clist_services_kvstore_data:/data:ro -v "$PWD":/backup alpine \
  tar czf /backup/kvstore-$(date +%F).tar.gz -C /data .
```

Copy the file somewhere off the server. The volume name begins with the folder
you cloned into (`clist_services`); check it with `docker volume ls`.

Account data is encrypted in users' browsers before it reaches kvstore, but the
backup still holds usernames and kvstore's secret key. Keep it private.

---

## 8. Troubleshooting

| Symptom | Check |
|---------|-------|
| `setup.sh` warns about DNS | `getent hosts kvstore.<your-domain>` should print your VPS address. Wait for DNS, then re-run. |
| Browser warns about the certificate | `docker compose logs caddy`. The usual causes are DNS not pointing here yet, ports 80/443 closed in the provider's firewall, or a wrong `AAAA` record. |
| CList can't log in / "network error" | `docker compose logs kvstore`; check that `https://kvstore.<your-domain>/.well-known/jwks.json` opens in a browser. |
| No App Settings in the account menu | Make sure you're logged in with a username listed in `site.conf` (`ADMIN_USERNAMES`). |

Status of everything: `docker compose ps`.
