#!/usr/bin/env bash
# gopanel — fresh-VPS bootstrap (docs/PLAN.md §install)
#
# One command from a clean Ubuntu/Debian/RHEL/Alpine box:
#   curl -fsSL https://raw.githubusercontent.com/jalzae/gopanel/master/install.sh | bash
# or from a clone:
#   sudo ./install.sh --full
#
# What it does:
#   1. installs required + chosen optional packages (apt/dnf/yum/apk)
#   2. fetches the gopanel binary (GitHub release, --bin file, or --from-source)
#   3. installs to /opt/gopanel with data in /var/lib/gopanel
#   4. creates + starts the systemd service (bound to 0.0.0.0)
#   5. opens the firewall port when ufw/firewalld is present
#   6. runs `gopanel doctor` so you can see exactly what else is optional
#
# First visit to http://SERVER_IP:PORT shows the account-setup page —
# the first admin is created there (no default credentials).
set -euo pipefail

INSTALL_DIR="${GOPANEL_INSTALL_DIR:-/opt/gopanel}"
DATA_DIR="/var/lib/gopanel"
PORT=8888
BIND="0.0.0.0"
BIN_FILE=""          # --bin /path/to/gopanel (local binary)
FROM_SOURCE=0
FULL=0               # --full: languages + db clients + mail/dns servers
NO_SYSTEMD=0
NO_USER=0            # --no-user: skip admin creation, use the setup page
PANEL_USER="admin"
PANEL_PASS=""        # --password; generated randomly when empty (printed at the end)
DRY_RUN=0
UNINSTALL=0
# where release tarballs are downloaded from (public dist repo) and where
# --from-source clones (the private source repo)
DOWNLOAD_REPO="${GOPANEL_DOWNLOAD_REPO:-jalzae/gopanel-dist}"
SOURCE_REPO="${GOPANEL_SOURCE_REPO:-jalzae/gopanel}"
VERSION="latest"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m !!\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m xx\033[0m %s\n' "$*" >&2; exit 1; }
run()  { if [ "$DRY_RUN" = 1 ]; then log "[dry-run] $*"; else "$@"; fi; }

usage() {
  cat <<EOF
gopanel installer
  --full          install optional tooling too (languages, db clients, mail/dns)
  --minimal       core deps only (git, openssl, gzip, curl) — default is core+recommended
  --username NAME admin username (default: admin)
  --password PASS admin password (default: randomly generated and printed)
  --no-user       don't create an admin — first web visit shows the setup page instead
  --bin FILE      install this prebuilt binary instead of downloading a release
  --from-source   clone + build (needs go, bun, git)
  --port N        HTTP port (default 8888)
  --bind ADDR     bind address (default 0.0.0.0)
  --data-dir DIR  state dir (default /var/lib/gopanel)
  --version V     release tag (default: latest)
  --no-systemd    install files only, print manual start command
  --uninstall     remove service + files
  --dry-run       print the plan without changing anything
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --full) FULL=1 ;;
    --minimal) FULL=0; SKIP_REC=1 ;;
    --username) PANEL_USER="$2"; shift ;;
    --password) PANEL_PASS="$2"; shift ;;
    --no-user) NO_USER=1 ;;
    --bin) BIN_FILE="$2"; shift ;;
    --from-source) FROM_SOURCE=1 ;;
    --port) PORT="$2"; shift ;;
    --bind) BIND="$2"; shift ;;
    --data-dir) DATA_DIR="$2"; shift ;;
    --version) VERSION="$2"; shift ;;
    --no-systemd) NO_SYSTEMD=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown flag: $1" ;;
  esac
  shift
done

# ── platform ─────────────────────────────────────────────────────────
OS="$(uname -s)"
ARCH="$(uname -m)"
case "$ARCH" in x86_64|amd64) GOARCH=amd64 ;; aarch64|arm64) GOARCH=arm64 ;; *) GOARCH="$ARCH" ;; esac

if [ "$OS" != "Linux" ] && [ "$UNINSTALL" != 1 ] && [ -z "$BIN_FILE" ] && [ "$DRY_RUN" != 1 ]; then
  die "this installer targets Linux servers. On macOS: make build && ./bin/gopanel serve (see README)."
fi

PM=""
# NOTE: do NOT `source /etc/os-release` — it exports VERSION, NAME etc. and
# would clobber the --version release variable used in the download URL.
if command -v apt-get >/dev/null 2>&1; then PM="apt"
elif command -v dnf >/dev/null 2>&1; then PM="dnf"
elif command -v yum >/dev/null 2>&1; then PM="yum"
elif command -v apk >/dev/null 2>&1; then PM="apk"
fi

# privilege helper: root needs nothing; GOPANEL_SUDO overrides (e.g. "" in
# containers/tests); otherwise plain sudo
if [ "$(id -u)" = 0 ]; then SUDO=""
elif [ -n "${GOPANEL_SUDO+x}" ]; then SUDO="$GOPANEL_SUDO"
elif command -v sudo >/dev/null 2>&1; then SUDO="sudo"
else SUDO=""
fi

uninstall() {
  log "stopping gopanel service"
  if command -v systemctl >/dev/null 2>&1; then
    run $SUDO systemctl disable --now gopanel 2>/dev/null || true
    run $SUDO systemctl daemon-reload 2>/dev/null || true
  fi
  log "removing $INSTALL_DIR and $DATA_DIR"
  run $SUDO rm -rf "$INSTALL_DIR" "$DATA_DIR" /etc/systemd/system/gopanel.service
  log "gopanel removed"
  exit 0
}
[ "$UNINSTALL" = 1 ] && uninstall

# ── package sets per package manager ─────────────────────────────────
core_pkgs() {
  case "$PM" in
    apt) echo "git curl gzip openssl ca-certificates" ;;
    dnf|yum) echo "git curl gzip openssl ca-certificates" ;;
    apk) echo "git curl gzip openssl ca-certificates bash" ;;
    *) echo "" ;;
  esac
}
rec_pkgs() {
  case "$PM" in
    apt) echo "nginx podman ufw cron" ;;
    dnf|yum) echo "nginx podman cronie" ;;
    apk) echo "nginx podman crun dcron" ;;
    *) echo "" ;;
  esac
}
full_pkgs() {
  case "$PM" in
    apt) echo "certbot mariadb-client postgresql-client redis-tools bind9-utils bind9-dnsutils postfix nodejs npm python3 python3-pip golang-go php-fpm php-cli default-jdk samba nfs-kernel-server firewalld" ;;
    dnf|yum) echo "certbot mariadb postgresql redis bind samba nfs-utils firewalld nodejs npm go php java-latest-openjdk" ;;
    apk) echo "certbot mariadb-client postgresql-client redis bind postfix nodejs npm py3-pip go php83 openjdk17 samba nfs-utils" ;;
    *) echo "" ;;
  esac
}

install_pkgs() { # list...
  local list="$*"
  [ -z "$list" ] && { warn "unknown package manager ($PM) — install deps manually"; return 0; }
  case "$PM" in
    apt) run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -y && run $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y $list ;;
    dnf) run $SUDO dnf install -y $list ;;
    yum) run $SUDO yum install -y $list ;;
    apk) run $SUDO apk add --no-cache $list ;;
  esac
}

log "gopanel installer — $OS $ARCH · pkg manager: ${PM:-none} · profile: $([ "$FULL" = 1 ] && echo full || { [ "${SKIP_REC:-0}" = 1 ] && echo minimal || echo recommended; })"

# ── 1. dependencies ──────────────────────────────────────────────────
log "installing core dependencies"
install_pkgs "$(core_pkgs)"
if [ "${SKIP_REC:-0}" != 1 ]; then
  log "installing recommended (nginx, podman, cron)"
  install_pkgs "$(rec_pkgs)"
fi
if [ "$FULL" = 1 ]; then
  log "installing full profile (languages, db clients, mail/dns) — this takes a while"
  install_pkgs "$(full_pkgs)"
fi

# ── 2. binary ────────────────────────────────────────────────────────
TMPBIN="$(mktemp /tmp/gopanel.XXXXXX)"
if [ -n "$BIN_FILE" ]; then
  log "using provided binary: $BIN_FILE"
  case "$BIN_FILE" in
    *.tar.gz|*.tgz) run tar -xzf "$BIN_FILE" -O gopanel > "$TMPBIN" ;;
    *) run cp "$BIN_FILE" "$TMPBIN" ;;
  esac
elif [ "$FROM_SOURCE" = 1 ]; then
  log "building from source (needs go ≥1.27 + bun + git)"
  # distro Go is too old on Debian/RHEL — install the official toolchain
  # into /usr/local/go unless a NEW-enough go is already on PATH
  NEEDS_GO=1
  if command -v go >/dev/null 2>&1; then
    GOVER="$(go version | sed -n 's/.*go\([0-9]*\)\..*/\1/p')"
    [ -n "$GOVER" ] && [ "$GOVER" -ge 27 ] 2>/dev/null && NEEDS_GO=0
  fi
  if [ "$NEEDS_GO" = 1 ]; then
    log "installing Go toolchain (distro go is missing or < 1.27)"
    run $SUDO rm -rf /usr/local/go
    run curl -fsSL "https://go.dev/dl/go1.27.4.linux-${GOARCH}.tar.gz" -o /tmp/go.tgz
    run $SUDO tar -C /usr/local -xzf /tmp/go.tgz
    export PATH="/usr/local/go/bin:$PATH"
  fi
  if ! command -v bun >/dev/null 2>&1; then
    log "installing bun (frontend build)"
    run curl -fsSL https://bun.sh/install | bash
    export PATH="$HOME/.bun/bin:$PATH"
  fi
  SRC="$(mktemp -d /tmp/gopanel-src.XXXXXX)"
  run git clone --depth 1 "https://github.com/$SOURCE_REPO.git" "$SRC"
  run bash -c "cd '$SRC' && make build && cp bin/gopanel '$TMPBIN'"
else
  URL="https://github.com/$DOWNLOAD_REPO/releases/${VERSION}/download/gopanel-linux-${GOARCH}.tar.gz"
  log "downloading release: $URL"
  if [ "$DRY_RUN" = 1 ]; then
    log "[dry-run] curl -fL '$URL' | tar -xz -O gopanel > $TMPBIN"
  else
    if ! curl -fsSL "$URL" | tar -xz -O gopanel > "$TMPBIN" 2>/dev/null; then
      die "release asset not found ($URL).
Build your own artifact with:  make release   then pass it with --bin,
or install from source:        ./install.sh --from-source"
    fi
  fi
fi

# ── 3. layout ────────────────────────────────────────────────────────
log "installing to $INSTALL_DIR (data: $DATA_DIR)"
run $SUDO mkdir -p "$INSTALL_DIR" "$DATA_DIR"
run $SUDO chmod 0755 "$TMPBIN"
run $SUDO mv "$TMPBIN" "$INSTALL_DIR/gopanel"
if [ "$DRY_RUN" != 1 ]; then "$INSTALL_DIR/gopanel" version || true; fi

# ── 3b. admin account (webmin-style: ready to log in after install) ──
if [ "$NO_USER" = 1 ]; then
  log "skipping admin creation — first visit to the web UI shows the setup page"
elif [ "$DRY_RUN" = 1 ]; then
  log "[dry-run] $INSTALL_DIR/gopanel user create '$PANEL_USER' -data-dir $DATA_DIR"
else
  log "creating admin account: $PANEL_USER"
  CREATION="$($SUDO "$INSTALL_DIR/gopanel" user create "$PANEL_USER" -data-dir "$DATA_DIR" 2>&1)" ||
    { warn "user create failed:"; echo "$CREATION"; }
  if [ -n "$PANEL_PASS" ]; then
    # explicit password: reset to make sure the chosen one is set even if the
    # user already existed from a previous install
    CREATION="$($SUDO "$INSTALL_DIR/gopanel" user reset "$PANEL_USER" -password "$PANEL_PASS" -data-dir "$DATA_DIR" 2>&1)" ||
      die "could not set password for $PANEL_USER: $CREATION"
  elif printf '%s' "$CREATION" | grep -q "UNIQUE constraint failed"; then
    # re-install with an existing admin and no --password: keep the old one
    log "user '$PANEL_USER' already exists — password unchanged (rerun with --password to set a new one)"
    PANEL_PASS="(unchanged — as you set it before)"
  else
    PANEL_PASS="$(printf '%s\n' "$CREATION" | sed -n 's/^password: //p' | head -1)"
    [ -z "$PANEL_PASS" ] && die "could not read generated password from: $CREATION"
  fi
fi

# ── 4. systemd service ───────────────────────────────────────────────
UNIT="/etc/systemd/system/gopanel.service"
# systemctl existing isn't enough — LXC/containers ship the binary without a
# running bus; /run/systemd/system is the "systemd is actually PID 1" check
if [ "$NO_SYSTEMD" != 1 ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  log "creating systemd service (bind $BIND:$PORT)"
  if [ "$DRY_RUN" = 1 ]; then
    log "[dry-run] write $UNIT: ExecStart=$INSTALL_DIR/gopanel serve -bind $BIND -port $PORT -data-dir $DATA_DIR"
  else
    $SUDO tee "$UNIT" >/dev/null <<UNIT
[Unit]
Description=GoPanel — aaPanel-style control panel (API + UI)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$INSTALL_DIR/gopanel serve -bind $BIND -port $PORT -data-dir $DATA_DIR
Restart=always
RestartSec=3
LimitNOFILE=8192

[Install]
WantedBy=multi-user.target
UNIT
    $SUDO systemctl daemon-reload 2>/dev/null || true
    $SUDO systemctl enable --now gopanel 2>/dev/null || \
      warn "systemctl failed — start manually: sudo systemctl enable --now gopanel"
    sleep 1
    systemctl is-active gopanel >/dev/null 2>&1 && log "service is running" || warn "service did not start — check: journalctl -u gopanel -n 30"
  fi
else
  NO_SYSTEMD=1
fi

# ── 5. firewall ──────────────────────────────────────────────────────
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  log "opening port $PORT in ufw"
  run $SUDO ufw allow "$PORT/tcp"
elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
  log "opening port $PORT in firewalld"
  run $SUDO firewall-cmd --permanent --add-port="$PORT/tcp" && run $SUDO firewall-cmd --reload
fi

# ── 6. doctor + summary ──────────────────────────────────────────────
if [ "$DRY_RUN" != 1 ] && [ -x "$INSTALL_DIR/gopanel" ]; then
  log "dependency check (gopanel doctor)"
  "$INSTALL_DIR/gopanel" doctor || true
fi

# first global IPv4; every probe guarded — `hostname -I` is Linux-only and
# under set -e a failed substitution would abort before the summary prints
IP=""
if command -v hostname >/dev/null 2>&1; then
  IP="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
fi
if [ -z "$IP" ] && command -v ip >/dev/null 2>&1; then
  IP="$(ip -4 addr show scope global 2>/dev/null | awk '/inet /{split($2,a,"/"); print a[1]; exit}' || true)"
fi
if [ -z "$IP" ] && command -v ifconfig >/dev/null 2>&1; then
  IP="$(ifconfig 2>/dev/null | awk '/inet / && $2 !~ /^127\./{print $2; exit}' || true)"
fi
[ -z "$IP" ] && IP="SERVER_IP"
echo
echo "======================================================================"
log "gopanel install complete. You can now log in to"
echo ""
echo "      http://$IP:$PORT"
echo ""
if [ "$NO_USER" = 1 ]; then
  log "first visit shows the account-setup page — create your admin there."
else
  echo "as"
  echo ""
  echo "      username: $PANEL_USER"
  echo "      password: $PANEL_PASS"
  echo ""
  log "keep this output safe — change the password and enable 2FA (Settings) after login."
fi
if [ "$NO_SYSTEMD" = 1 ]; then
  log "started manually? use:  sudo $INSTALL_DIR/gopanel serve -bind $BIND -port $PORT -data-dir $DATA_DIR"
fi
log "more checks anytime:  $INSTALL_DIR/gopanel doctor"
log "to remove:            rerun this installer with --uninstall"
echo "======================================================================"
