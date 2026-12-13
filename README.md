# GoPanel

aaPanel-style hosting control panel written in Go: **one static binary** containing the API, the web UI, and a SQLite database. Deploy apps from git (build → release → activate), manage servers, databases, containers, and orchestrate with Kubernetes.

This public repo carries the **installer + release binaries**. The application source lives in the private `jalzae/gopanel` repo.

---

## Installation Tutorial — from zero to running panel in ~2 minutes

### 1. Requirements

| | |
|---|---|
| OS | Debian 12 / Ubuntu 22.04+ / RHEL-family / Alpine (apt, dnf, yum, apk supported) |
| Access | `root`, or a user with `sudo` |
| Hardware | 1 vCPU / 1 GB RAM minimum (2 vCPU / 4 GB comfortable) |
| Network | outbound access to your distro mirror and `github.com`; port `8888` free |
| Arch | x86_64 (amd64) or aarch64 (arm64) |

### 2. Install

**Debian / Ubuntu — package install (recommended).** The `.deb` carries the panel binary, the systemd unit, and declares every core dependency — apt pulls them all in one transaction:

```bash
curl -fsSL -o gopanel.deb https://github.com/jalzae/gopanel-dist/releases/latest/download/gopanel_0.1.4_amd64.deb   # arm64: gopanel_0.1.4_arm64.deb
apt install -y ./gopanel.deb
# panel is running at http://SERVER_IP:8888 — set the admin password:
gopanel user create admin -password 'YourSecret123'
```

`Depends:` covers git, curl, openssl, gzip, ca-certificates, nginx, podman, cron — installed automatically. `Suggests:` lists certbot, ufw, kubectl.

**Any distro — one command installer** (installs deps via your package manager, downloads the binary, creates the systemd service, prints Webmin-style credentials):

```bash
curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel-dist/master/install.sh | bash -s -- --password 'YourSecret123'
```

> Tip: always pass `--password` (or `--username` + `--password`) for fixed credentials. Without `--password` the installer generates a random one and prints it.

**What the installer does:**

1. Installs dependencies — core (git, openssl, gzip, curl) + recommended (nginx, podman, cron, ufw) via your package manager
2. Downloads the latest release binary from this repo (`gopanel-linux-<arch>.tar.gz`)
3. Installs to `/opt/gopanel` with state in `/var/lib/gopanel`
4. Creates your **admin account** (Webmin-style)
5. Creates + starts the **systemd service** (`gopanel.service`, `Restart=always` — survives reboots and crashes)
6. Opens port 8888 in ufw/firewalld if they are active
7. Runs `gopanel doctor` — a dependency audit showing what else is optional, with exact install commands
8. Prints your **credentials box**:

```text
======================================================================
==> gopanel install complete. You can now log in to

      http://203.0.113.10:8888

as

      username: admin
      password: ba0867b65bda152598

==> keep this output safe — change the password and enable 2FA (Settings) after login.
======================================================================
```

### 3. First login

1. Open `http://YOUR_SERVER_IP:8888`
2. Solve the simple math captcha, enter the username + password from the box
3. Go to **Settings** → change your password
4. Enable **2FA** (TOTP) — the login form has an OTP field once enabled

### 4. Installer options

| Flag | Meaning |
|---|---|
| `--username NAME` | admin username (default `admin`) |
| `--password PASS` | admin password (default: random, printed at the end) |
| `--no-user` | skip admin creation — first web visit shows the account-setup page instead |
| `--full` | also install languages (node, python, go, php, ruby, rust, java), database clients, mail/DNS servers |
| `--minimal` | core dependencies only |
| `--port N` | HTTP port (default `8888`) |
| `--bind ADDR` | bind address (default `0.0.0.0`) |
| `--data-dir DIR` | state directory (default `/var/lib/gopanel`) |
| `--bin FILE` | install a local tarball/binary instead of downloading (offline VPSes) |
| `--version vX.Y` | pin a specific release |
| `--no-systemd` | install files only; prints the manual start command (containers, LXC) |
| `--uninstall` | stop the service and remove everything |
| `--dry-run` | print the plan without changing anything |

Examples:

```bash
# everything + custom credentials on port 8000
curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel-dist/master/install.sh | bash -s -- --full --username ops --password 'S3cret!pass' --port 8000

# minimal footprint, then add what you need via the panel's Doctor tab
curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel-dist/master/install.sh | bash -s -- --minimal
```

### 5. After installation

**Check dependencies** — `gopanel doctor` (human table with install hints) or `gopanel doctor --json`; in the web UI: **Server → Doctor**. Missing tools show their exact install command and which panel feature needs them (certbot → Let's Encrypt, mongosh → Document DB, kubectl → Kubernetes deploys, …). Nothing is required beyond core.

**Deploy your first app** — Projects → Create: repo URL, branch, stack (auto-detected), deploy mode:

- `process` — supervised process with auto-restart
- `podman` — container image per release
- `kube` — Kubernetes: `podman kube play` locally or `kubectl apply` to a cluster

Push to your branch or hit **Deploy** — watch the 9-stage pipeline log live (fetch → build → release → activate → verify). Then attach a domain and issue SSL (**Domains → SSL**: Let's Encrypt or self-signed).

### 6. Service management

```bash
systemctl status gopanel        # running?
journalctl -u gopanel -n 50     # last 50 log lines
sudo systemctl restart gopanel
sudo systemctl stop gopanel
```

Panel data (SQLite DB, app releases, logs) lives in `/var/lib/gopanel` — back that directory up.

### 7. Upgrade

Re-run the installer — it replaces the binary and keeps your data:

```bash
curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel-dist/master/install.sh | bash
```

Pin a version with `--version v0.1.5`. Your admin password is **kept** on upgrade; pass `--password` to rotate it in the same step.

### 8. Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel-dist/master/install.sh | bash -s -- --uninstall
```

Stops + disables the service, removes `/opt/gopanel`, `/var/lib/gopanel`, and the unit file.

### 9. Troubleshooting

| Symptom | Fix |
|---|---|
| Can't reach `http://SERVER_IP:8888` | Check the cloud firewall/security group — open TCP 8888; `systemctl status gopanel`; bound to 0.0.0.0? (reinstall with `--bind 0.0.0.0`) |
| Installer says `service did not start` | `journalctl -u gopanel -n 30` — usually port 8888 busy (`ss -ltnp \| grep 8888`); rerun with `--port 9000` |
| Login says wrong password | Re-run the installer with `--password 'NewPass'` — it resets the admin password |
| LXC/container (no systemd) | The installer detects it and prints the manual start command; or use `--no-systemd` |
| A panel feature says "not found" | Run `gopanel doctor` — it names the missing tool and its install command |
| Forgot to save the password | Re-run with `--password` (resets admin) or `gopanel user reset admin -password 'NewPass'` |

### 10. Security notes

- The panel binds `0.0.0.0:8888` by default — put it behind nginx TLS for public exposure, or bind to `127.0.0.1` and reach it via SSH tunnel: `ssh -L 8888:127.0.0.1:8888 user@server`
- A security entrance path, login rate limiting, RBAC, audit log, and optional TOTP 2FA are built in (Settings)
- Enable 2FA right after your first login
