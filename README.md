# GoPanel — install & binaries

Public distribution for [GoPanel](https://github.com/jalzae/gopanel) (aaPanel-style control panel in Go — one static binary: API + embedded UI + SQLite). This repo holds the installer and release artifacts only; the source is private.

## Fresh VPS — one command (Debian/Ubuntu/RHEL/Alpine)

```bash
curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel-dist/master/install.sh | bash -s -- --password 'YourSecret123'
```

Webmin-style: the installer installs dependencies (nginx, podman, …), downloads the binary from this repo's releases, creates + starts the systemd service, opens the firewall port, runs `gopanel doctor`, then **prints your admin username + password** — log in at `http://SERVER_IP:8888` right away.

```text
======================================================================
==> gopanel install complete. You can now log in to

      http://203.0.113.10:8888

as

      username: admin
      password: ba0867b65bda152598
======================================================================
```

## Options

| Flag | Meaning |
|---|---|
| `--username NAME` / `--password PASS` | admin credentials (default `admin` + randomly generated, printed) |
| `--no-user` | skip admin creation — first web visit shows the account-setup page |
| `--full` | also install languages, db clients, mail/DNS servers |
| `--minimal` | core deps only |
| `--port N` / `--bind ADDR` | listen address (default `0.0.0.0:8888`) |
| `--data-dir DIR` | state dir (default `/var/lib/gopanel`) |
| `--bin FILE` | install a local tarball/binary instead of downloading |
| `--version vX.Y` | pin a release |
| `--no-systemd` / `--uninstall` / `--dry-run` | service control |

## Verified

Debian 12 (bookworm): default profile (nginx 1.22 + podman 4.3 + ufw + cron via apt), admin creation + live login 200, doctor with apt hints, `--full` package set, idempotent re-install (keeps password unless `--password`).
