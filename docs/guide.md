# Running your own CList services server

This guide sets up your own copy of CList, its account server (kvstore) and its
add-on services on a VPS, at `https://clist.<your-domain>`,
`https://kvstore.<your-domain>` and so on. People who use your CList keep their
encrypted account data on your server instead of someone else's.

Expect about an hour, most of it in part 2 (preparing the VPS).

**What this installs:** CList, kvstore, and the add-on services for annotations,
collaborative editing, the Discord bridge, chat (Discussions), LaTeX to PDF,
RSS reading (LocalRSS), pastebin, the web proxy (Proxyp) and surveys. See
[What gets installed](#41-what-gets-installed).

**Contents**

0. [How to read this guide](#0-how-to-read-this-guide)
1. [Before you start](#1-before-you-start)
2. [Prepare and secure the VPS](#2-prepare-and-secure-the-vps)
3. [Install Docker](#3-install-docker)
4. [Install CList services](#4-install-clist-services)
5. [First login](#5-first-login)
6. [Upgrading](#6-upgrading)
7. [Backups](#7-backups)
8. [Troubleshooting](#8-troubleshooting)

---

## 0. How to read this guide

- **Two computers are involved.** *Your computer* is the one in front of you.
  *The VPS* is the server you rent. Each block of commands says where it runs.
  You reach the VPS by typing `ssh ...` on your computer. After that, the
  commands you type run on the VPS until you type `exit`.
- **On Windows**, use PowerShell for the "your computer" commands. Windows 10 and
  11 include `ssh`. On macOS or Linux, use Terminal.
- **Replace anything in angle brackets**, like `<vps-ip>`, with your own value,
  without the brackets. For example, `ssh ubuntu@<vps-ip>` becomes
  `ssh ubuntu@203.0.113.7`.
- **Text after `#`** on a command line is a comment. You can paste it; the shell
  ignores it.
- **`sudo`** runs one command as the administrator (root). On the VPS you work as
  an ordinary user, so any command that changes the system needs `sudo` in front.
  It applies to **that one command only**: in `sudo apt update && sudo apt upgrade`,
  `&&` starts a second command, which needs its own `sudo`. The first time, `sudo`
  asks for *your user's* password (not root's).

---

## 1. Before you start

You need:

- **A VPS** running **Ubuntu 24.04 LTS**, with at least 2 GB RAM and 40 GB of
  disk (1 CPU is enough). The services together use about 1 GB of memory when
  idle, and building them takes about 5 GB of disk. This guide uses OVHcloud
  as its example, but any provider works.
- **A domain name** you control, and access to its DNS settings.
- **An SSH key** on your computer (next section).

### 1.1 Your SSH key

An SSH key is a pair of files: a **private key**, which never leaves your
computer, and a **public key** (ending in `.pub`), which you give to servers. The
server then lets in whoever holds the matching private key, with no password.

**On your computer**, check whether you already have one:

```powershell
# Windows (PowerShell)
Get-ChildItem "$env:USERPROFILE\.ssh\*.pub"
```

```bash
# macOS / Linux
ls ~/.ssh/*.pub
```

If nothing is listed, create one. Press Enter to accept the default file name. A
passphrase is optional but recommended:

```bash
ssh-keygen -t ed25519
```

Copy the **public** key so you can paste it into your provider's form:

```powershell
# Windows (PowerShell)
Get-Content "$env:USERPROFILE\.ssh\id_ed25519.pub" | Set-Clipboard
```

```bash
# macOS
pbcopy < ~/.ssh/id_ed25519.pub
# Linux: print it, then select and copy the line
cat ~/.ssh/id_ed25519.pub
```

It is one line starting with `ssh-ed25519`. **Only ever give out the `.pub`
file.** The file without `.pub` is your private key.

### 1.2 Create the VPS

When you order or reinstall the VPS, choose **Ubuntu 24.04**, and paste your public
key into the **SSH key** field. The provider then installs it for the server's
first user.

Note the VPS's **IPv4 address** and the **username** to log in with. On OVHcloud
and most Ubuntu images it is `ubuntu`; a few providers use `root`. The
provider's email or control panel says which.

### 1.3 DNS records

Each service gets its own name under your domain: `clist.<your-domain>`,
`kvstore.<your-domain>`, and one per add-on service (`pastebin.`, `collab.`
and so on, eleven names in all). Separate names keep each service in its own browser security zone,
so a bug in one can't reach CList's logins.

At your DNS provider, choose **one** of these, pointing at the VPS's IPv4 address.

**Option A: one wildcard record (recommended).** It covers every name, including
services added later, so you never need to come back here:

| Type | Name | Value         |
|------|------|---------------|
| A    | `*`  | your VPS IPv4 |

Records you already have, such as `www` or `mail`, still win over the wildcard,
so they keep working. Any *other* name under your domain now reaches the VPS,
where Caddy answers only the names it serves.

If the domain is already in use for other things and you would rather keep the
wildcard out of it, put the services one level down: create `*.apps` (for
example), and give `setup.sh` `apps.<your-domain>` as the base domain. CList is
then at `clist.apps.<your-domain>`.

**Option B: one record per name.** Create an `A` record pointing at your VPS
IPv4 address for each of these names:

`clist`, `kvstore`, `annotations`, `collab`, `discord`, `discussions`,
`texcompile`, `localrss`, `pastebin`, `proxyp`, `survey`

| Type | Name      | Value         |
|------|-----------|---------------|
| A    | `clist`   | your VPS IPv4 |
| A    | `kvstore` | your VPS IPv4 |
| ...  | (and so on for the rest) | your VPS IPv4 |

If your VPS also has an IPv6 address, you can add matching `AAAA` records (`*` for
option A), but **don't add `AAAA` records unless the server really answers on IPv6.** Let's
Encrypt prefers IPv6, and a wrong `AAAA` record makes certificate requests fail.

DNS changes can take a while to take effect. `setup.sh` checks them for you later.

---

## 2. Prepare and secure the VPS

A new VPS is reachable by the whole internet from the moment it starts, and
automated scanners will find it within minutes. Do these steps before installing
anything.

### 2.1 Log in

**On your computer:**

```bash
ssh ubuntu@<vps-ip>
```

If your key isn't in the default place, name it: `ssh -i <path-to-private-key> ubuntu@<vps-ip>`.

What you may see the first time:

- **"The authenticity of host ... can't be established"** with a fingerprint.
  This is normal on a first connection. Type `yes`.
- **"WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!"** This appears if you
  reinstalled the VPS (it got new server keys) and your computer remembers the old
  ones. If you did just reinstall, remove the old entry **on your computer** and
  connect again:
  ```bash
  ssh-keygen -R <vps-ip>
  ```
  If you did *not* reinstall, stop and ask your provider. It can mean someone
  is intercepting the connection.
- **"You are required to change your password immediately"**. Some providers
  (OVHcloud among them) create the user with an expired, unknown password. Your
  key still logs you in, but you need a password for `sudo`. OVHcloud emails a
  link to a temporary password when the installation finishes. Enter that as
  the current password, then choose a new one. Keep it somewhere safe.

When you see a prompt like `ubuntu@vps-...:~$`, you are on the VPS.

### 2.2 Update the system

**On the VPS:**

```bash
sudo apt update && sudo apt full-upgrade -y
```

If an update needs a restart, the file `/var/run/reboot-required` exists. Check
and restart if needed:

```bash
ls /var/run/reboot-required && sudo reboot
```

A reboot closes your connection. Wait a minute, then `ssh` in again.

### 2.3 Only if you logged in as `root`

Skip this if you log in as `ubuntu` (or another non-root user your provider
created). Otherwise, create your own user to work as. **On the VPS:**

```bash
adduser alice              # choose your own name; it asks for a password
usermod -aG sudo alice
```

Then **on your computer**, copy your key to it and log in as that user from now on:

```bash
ssh-copy-id alice@<vps-ip>     # on Windows, see note below
ssh alice@<vps-ip>
```

Windows has no `ssh-copy-id`. Instead, as root on the VPS, copy root's key across:
`mkdir -p /home/alice/.ssh && cp /root/.ssh/authorized_keys /home/alice/.ssh/ && chown -R alice: /home/alice/.ssh`.

### 2.4 SSH keys only

Turn off password logins and direct root logins, so only your key gets in.
**On the VPS:**

```bash
sudo tee /etc/ssh/sshd_config.d/99-hardening.conf >/dev/null <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
sudo sshd -t && sudo systemctl reload ssh
```

`sshd -t` checks the settings first; if it prints an error, nothing changes.

**Keep your current SSH session open**, and test a *new* login from a second
window on your computer before you log out. If something is wrong, you can still
fix it from the session that is already open.

Your user's password still works for `sudo`. It just can't be used to log in.

### 2.5 Firewalls

There are two firewalls, and you should set up both:

1. **Your provider's firewall**, in its control panel. It filters traffic before
   it reaches the VPS.
2. **ufw**, Ubuntu's own firewall, on the VPS itself.

Both should let in only SSH (TCP 22) and web traffic (TCP 80 and 443, and UDP 443).

#### ufw (on the VPS)

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow OpenSSH         # allow SSH *before* enabling, or you lock yourself out
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 443/udp         # HTTP/3 (optional; browsers fall back to TCP)
sudo ufw enable                # answer y
sudo ufw status verbose
```

#### Provider firewall: example for OVHcloud's Edge Network Firewall

Other providers call theirs a "cloud firewall" or "security group" and work in a
similar way. OVHcloud's menus change from time to time. As of December 2026: in
the control panel, open your VPS, click the **IP** link under *Resources*, click
your IPv4 address, and open the **Edge Firewall** tab.

Rules are checked **in sequence order, and the first rule that matches decides**.
Later rules are never consulted for that packet. So you list what to allow first,
and end with a rule that denies everything else. Add these rules, leaving every
field not mentioned blank, and wait for each to stop showing "pending":

| Sequence | Action | Protocol | Port | Why |
|---------:|--------|----------|------|-----|
| 0  | PERMIT | TCP, option **ESTABLISHED** | (none) | Replies to connections the VPS itself opened (updates, downloads) |
| 1  | PERMIT | TCP  | destination **22**  | SSH |
| 2  | PERMIT | TCP  | destination **80**  | HTTP (Let's Encrypt uses it too) |
| 3  | PERMIT | TCP  | destination **443** | HTTPS |
| 4  | PERMIT | UDP  | **source** 53       | Replies from DNS servers |
| 5  | PERMIT | ICMP | (none)              | Ping and network error messages |
| 6  | PERMIT | UDP  | **source** 123      | Replies from time servers |
| 7  | PERMIT | UDP  | destination **443** | HTTP/3 (optional) |
| 19 | DENY   | IPv4 | (none)              | Everything else |

Then **enable** the firewall, and test a new SSH login from a second window
while keeping your current one open.

Why rules 0, 4 and 6 exist: OVHcloud's firewall is *stateless*. It doesn't
remember which connections the VPS started, so replies coming back would hit the
final DENY rule unless a rule lets them through. It also filters IPv4 only, which
is one reason to keep ufw on as well.

> **Docker and ufw.** Docker writes its own firewall rules. Any container port
> published in a Compose file (`ports:`) is reachable from the internet **even if
> ufw would block it**. This installer publishes only Caddy's ports 80 and 443;
> every other service is reachable only through Caddy. If you add a service
> yourself, don't give it a `ports:` entry. If you must, bind it to the server
> itself only, like this: `"127.0.0.1:8080:8080"`.

### 2.6 Automatic security updates

Ubuntu installs security updates automatically through `unattended-upgrades`.
Check that it is on (**on the VPS**):

```bash
systemctl status unattended-upgrades --no-pager      # look for "active (running)"
```

If it isn't installed: `sudo apt install unattended-upgrades && sudo dpkg-reconfigure -plow unattended-upgrades`.

Some updates need a reboot. When you log in, Ubuntu tells you if a restart is
required (see 2.2).

### 2.7 Optional: fail2ban

With password logins off, SSH scanners can't get in, but they still fill your
logs. `fail2ban` temporarily blocks addresses that keep failing to log in.

It counts **failed SSH logins per IP address**. Web traffic doesn't count, however
much of it there is. If you share an internet connection, everyone on it shares
your count.

Its defaults (5 failures in 10 minutes, then a 10-minute block) can lock *you*
out while you work. These settings are more forgiving. **On the VPS:**

```bash
sudo apt install -y fail2ban
sudo tee /etc/fail2ban/jail.d/sshd-tolerance.local >/dev/null <<'EOF'
[sshd]
maxretry = 20
findtime = 5m
bantime = 5m
EOF
sudo systemctl restart fail2ban
sudo fail2ban-client get sshd maxretry     # should print 20
```

If you do get blocked, wait five minutes, or from another connection run
`sudo fail2ban-client set sshd unbanip <your-ip>`.

---

## 3. Install Docker

Docker runs kvstore and the web server (Caddy) in containers. Use Docker's own
packages; Ubuntu's `docker.io` package is often out of date.

### 3.1 Install

These are the steps from
[docs.docker.com/engine/install/ubuntu](https://docs.docker.com/engine/install/ubuntu/);
check that page in case they have changed. **On the VPS:**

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

### 3.2 Let your user run Docker

```bash
sudo usermod -aG docker $USER
```

**This doesn't take effect in the session you are in.** Log out with `exit`, then
`ssh` in again. Check that it worked:

```bash
docker ps
```

It should print a header line (`CONTAINER ID   IMAGE ...`) and no "permission
denied" error. (Instead of logging out, `newgrp docker` applies it to the
current session only.)

Being in the `docker` group is effectively root access to the machine, so add
only users you would trust with `sudo`.

---

## 4. Install CList services

Everything goes under `/srv`, one folder per part:

| Folder | What it holds |
|--------|---------------|
| `/srv/proxy` | Caddy, the web server in front of everything |
| `/srv/apps/kvstore` | kvstore, the account server |
| `/srv/apps/<service>` | Each add-on service, such as `/srv/apps/collab` |
| `/srv/www/clist.<your-domain>` | CList's web files |
| `/srv/shared/clist_services` | This installer |

**On the VPS**, give your user ownership of `/srv` (it is empty on a new Ubuntu
server), then download the installer and run it:

```bash
sudo chown "$USER": /srv
mkdir -p /srv/shared
git clone https://github.com/Downes/clist_services.git /srv/shared/clist_services
cd /srv/shared/clist_services
./setup.sh
```

`setup.sh` asks three things:

- **Base domain**, for example `example.org`. CList will be at `clist.example.org`
  and kvstore at `kvstore.example.org`.
- **Admin username(s)**: the account names that may change server settings in
  CList. You register these accounts yourself after setup (see part 5).
- **An email address**, which Let's Encrypt uses only to warn you about expiring
  certificates.

It then checks your DNS, downloads CList, builds kvstore and each service from
GitHub, starts everything and waits until kvstore answers over HTTPS. The first
run takes a while, about 15 to 30 minutes depending on the VPS. Later runs are
quick, because only a service whose version changed is rebuilt. If one service
fails to start, `setup.sh` carries on with the others and names it at the end. It finishes
with **"Done. Open https://clist.<your-domain> ..."** and a list of where
everything is.

**There are no passwords or keys to manage.** kvstore creates its own secret key
on first start and keeps it in its data folder.

To change your answers later, run `./setup.sh` again from
`/srv/shared/clist_services`. It offers your previous answers and never touches
your data.

If `/srv/proxy` or `/srv/apps/kvstore` already holds files that this installer
didn't write (for example, a server that already runs other sites), `setup.sh`
stops rather than overwrite them.

### 4.1 What gets installed

| Part | What it is | Where people reach it |
|------|------------|-----------------------|
| **CList** | The app itself: web pages and scripts that run in the browser | `https://clist.<your-domain>` |
| **kvstore** | Accounts and encrypted storage of each user's service logins | `https://kvstore.<your-domain>` |
| **Annotations** | Saves and shares annotations on web pages | `https://annotations.<your-domain>` |
| **Collab** | Collaborative editing, and share links for documents | `https://collab.<your-domain>` |
| **Discord bridge** | Posts to and reads from Discord; idle until an admin gives it a Discord bot token; that first bot claims it (part 5) | `https://discord.<your-domain>` |
| **Discussions** | Finds chat partners for CList's peer-to-peer chat | `https://discussions.<your-domain>` |
| **LaTeX compiler** | Turns LaTeX documents into PDFs | `https://texcompile.<your-domain>` |
| **LocalRSS** | Collects RSS feeds for CList's reader, and public feed collections | `https://localrss.<your-domain>` |
| **Pastebin** | Shares text and documents by link | `https://pastebin.<your-domain>` |
| **Proxyp** | Fetches web pages that block direct requests from the browser, for logged-in users | `https://proxyp.<your-domain>` |
| **Survey** | Builds surveys anyone with the link can answer | `https://survey.<your-domain>` |
| **Caddy** | The web server in front of all of them; gets HTTPS certificates automatically | ports 80 and 443 |

Not installed: **PWS** and **Server Status**. CList hides those features on a
server that doesn't offer them.

Your CList uses your own services, not anyone else's. Their addresses are under
**Admin** → **KVStore** (part 5). A new LocalRSS starts empty, so the public feed
collections some CList servers offer (such as the CList changelog) aren't there
until you add your own.

### 4.2 What's where

| Path | What it holds |
|------|---------------|
| `/srv/proxy/compose.yml` | How the Caddy container runs |
| `/srv/proxy/Caddyfile` | Web server configuration: which domain goes where |
| `/srv/proxy/data/` | HTTPS certificates |
| `/srv/apps/kvstore/compose.yml` | How the kvstore container runs |
| `/srv/apps/kvstore/compose.override.yml` | Settings for your server: domain, admins, kvstore version |
| `/srv/apps/kvstore/data/` | **Accounts, encrypted data, admin settings and keys. Back this up** (part 7). Files are owned by root; read them with `sudo`. |
| `/srv/apps/<service>/` | The same three things for each add-on service: `compose.yml`, `compose.override.yml`, and `data/` with that service's saved content (annotations, documents, pastes, surveys, feeds...). **Back these up too.** |
| `/srv/www/clist.<your-domain>/` | CList's web files, as served to browsers |
| `/srv/shared/clist_services/site.conf` | Your answers to `setup.sh` |
| `/srv/shared/clist_services/versions.env` | The exact versions of CList and each service in use |

`setup.sh` writes the files in `/srv/proxy` and `/srv/apps/*`, and each
starts with a "Managed by clist_services setup.sh" line. Edits you make to them
are overwritten the next time `setup.sh` runs. To make a change stick, change the
matching file in the installer (`/srv/shared/clist_services/proxy/` or
`.../apps/<service>/`) instead.

### 4.3 Checking on it

`docker ps` lists every running container, from any folder. Each service
(`kvstore`, `collab`, `survey` and so on, plus `discord_bridge_bot` and
`proxy-caddy-1`) should show "Up".

Commands for one app start with `docker compose`, and work only **from that
app's folder**, because they look for `compose.yml` in the current folder:

```bash
cd /srv/apps/kvstore
docker compose logs --tail=50        # kvstore's recent log
docker compose restart

cd /srv/proxy
docker compose logs --tail=50        # Caddy's recent log
docker compose restart
```

The containers start again by themselves after a reboot.

---

## 5. First login

1. Open `https://clist.<your-domain>` in your browser.
2. Choose to log in. Click **Change** next to the account server, choose
   `kvstore.<your-domain>`, and close the panel.
3. **Register** an account using one of the admin usernames you gave `setup.sh`.

Your password never leaves your browser. kvstore receives only a value derived
from it, so **nobody can recover a lost password, including you as the server
operator**. Write it down somewhere safe.

As an admin, your account panel has an **Admin** tile. It lists the apps whose
settings you can change. Under **KVStore** are the addresses of the add-on
services your CList uses ("Default Pastebin", "Default Collab" and so on). They
start out pointing at the services on your own server; PWS and Server Status
start blank. The other entries in the list hold each service's own settings,
such as whether it is enabled.

> **Claim the Discord bridge.** The first working Discord bot token the bridge
> is given becomes its admin, and only that bot's tokens are accepted
> afterwards. Only an admin can give that first token: log in to CList as one
> of the admin usernames you gave `setup.sh`, then set up your bot in CList's
> Discord settings.

You can point an address at someone else's service instead, if they have agreed
to let your CList use it. Their service has to accept requests from your
CList's address, or the feature will fail. Clearing an address puts back the
one `setup.sh` set; to turn a service off, use its own **Enabled** setting.

### 5.1 Host agreements

Under **Admin → Host agreements** you can ask other CList servers to let
your users use their services, and decide whose users may use yours.
Agreements are one-way: accepting another server doesn't mean it accepts
you, though you can offer to. The panel suggests a few servers to ask
(kvstore.mooc.ca, kvstore.downes.ca and kvstore.fallacies.ca); nothing is
sent to any of them until you ask. Change the suggestions under
**Admin → KVStore** ("Suggested hosts"). Accepting another server's users
never gives them admin rights on yours.

> **Registration is open.** Anyone who can reach your kvstore can register an
> account on it; it allows 5 registrations per hour from one address. Each account
> stores only its own encrypted data, but bear it in mind when choosing who you
> give the address to.

---

## 6. Upgrading

`versions.env` pins the exact versions of CList and each service you run. Updating
this installer (`git pull`) brings in new versions that have been tested
together. **On the VPS:**

```bash
cd /srv/shared/clist_services
git pull
./setup.sh                         # press Enter to keep each answer
```

`setup.sh` updates CList's files, rebuilds each service whose version changed,
and reloads Caddy. The `data/` folders (accounts, settings and everything users
have saved) are not affected.

---

## 7. Backups

Everything that matters is in the `data/` folders under `/srv/apps`.
The most important is `/srv/apps/kvstore/data/`: user accounts, encrypted data,
admin settings and kvstore's signing key. If you lose the signing key, everyone
has to log in again. If you lose the folder, every account is gone. The other
services' `data/` folders hold what users saved there: annotations, documents,
pastes, surveys and their answers, feeds.

**On the VPS**, make one backup file of them all in your home folder. This
stops the services for a few seconds, so nothing changes while they are copied:

```bash
cd /srv/apps
for d in */; do (cd "$d" && docker compose stop); done
sudo tar czf ~/clist-services-$(date +%F).tar.gz */data
sudo chown "$USER": ~/clist-services-*.tar.gz
for d in */; do (cd "$d" && docker compose start); done
```

Then **on your computer**, copy it off the server:

```bash
scp ubuntu@<vps-ip>:'clist-services-*.tar.gz' .
```

To restore, on the VPS: stop the services as above, then
`cd /srv/apps && sudo tar xzf ~/clist-services-<date>.tar.gz`, then start them
again.

Account data is encrypted in users' browsers before it reaches kvstore, but the
backup still holds usernames, kvstore's secret key, and other services' content
that isn't encrypted (such as pastes and survey answers). Keep it private.

---

## 8. Troubleshooting

| Symptom | Check |
|---------|-------|
| `Permission denied` / `are you root?` | The command needs `sudo` in front. In a line with `&&`, each command needs its own `sudo` (part 0). |
| SSH: `REMOTE HOST IDENTIFICATION HAS CHANGED` | After a reinstall, run `ssh-keygen -R <vps-ip>` on your computer (part 2.1). |
| SSH suddenly refuses or times out | fail2ban may have blocked you after failed logins: wait five minutes (part 2.7). Also check the provider firewall still allows TCP 22. |
| `setup.sh`: "Cannot talk to Docker" | You were just added to the `docker` group: log out and back in (part 3.2). |
| `docker compose`: "no configuration file provided" | Run it from the app's folder, such as `/srv/apps/kvstore` or `/srv/proxy` (part 4.3). |
| `setup.sh`: "... did not start" | `cd /srv/apps/<service> && docker compose logs`. A build that ran out of memory or disk is the usual cause (part 1); free some up and re-run `setup.sh`. |
| `setup.sh`: "You can't write to /srv" | Run `sudo chown "$USER": /srv` (part 4). |
| `setup.sh`: "... was not written by this installer" | That folder already holds someone else's files. Move them aside or merge by hand (part 4). |
| `setup.sh` warns about DNS | `getent hosts kvstore.<your-domain>` should print your VPS address. Wait for DNS, then re-run. |
| Browser warns about the certificate | `cd /srv/proxy && docker compose logs`. The usual causes are DNS not pointing here yet, ports 80/443 closed in the provider's firewall, or a wrong `AAAA` record. |
| CList can't log in / "network error" | `cd /srv/apps/kvstore && docker compose logs`; check that `https://kvstore.<your-domain>/.well-known/jwks.json` opens in a browser. |
| No **Admin** tile in your account panel | Make sure you're logged in with a username listed in `/srv/shared/clist_services/site.conf` (`ADMIN_USERNAMES`). |
| A feature (chat, collaborative editing, annotations…) fails | Check that service's log (`cd /srv/apps/<service> && docker compose logs`) and its address under **Admin** → **KVStore** (part 5). |
