#!/usr/bin/env bash
# Installs, upgrades or removes Adekio CMDB as a systemd service, or a remote collector.
#
#   sudo ./install.sh [--binary PATH] [--port 8080] [--database-url URL]
#   sudo ./install.sh --collector --server-url URL --token TOKEN [--ca-file PEM] [--allow-http]
#   sudo ./install.sh [--collector] --uninstall [--purge]
#
# Re-running the script upgrades the binary and keeps the existing configuration (a collector
# gets its new server address and token when they are given). The database URL and the token may
# come from ADEKIO_DATABASE_URL and ADEKIO_COLLECTOR_TOKEN instead (kept out of the shell history).
set -euo pipefail

readonly HEALTH_TIMEOUT_S=90

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
readonly SCRIPT_DIR

binary=""
port=8080
database_url="${ADEKIO_DATABASE_URL:-}"
collector=false
server_url=""
token="${ADEKIO_COLLECTOR_TOKEN:-}"
ca_file=""
allow_http=false
uninstall=false
purge=false

usage() {
  sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
  echo "error: $*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary) binary=${2:?--binary needs a path}; shift 2 ;;
    --port) port=${2:?--port needs a value}; shift 2 ;;
    --database-url) database_url=${2:?--database-url needs a value}; shift 2 ;;
    --collector) collector=true; shift ;;
    --server-url) server_url=${2:?--server-url needs a value}; shift 2 ;;
    --token) token=${2:?--token needs a value}; shift 2 ;;
    --ca-file) ca_file=${2:?--ca-file needs a path}; shift 2 ;;
    --allow-http) allow_http=true; shift ;;
    --uninstall) uninstall=true; shift ;;
    --purge) purge=true; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

# The server and a collector may live on the same host: each has its own service, account and
# directories.
if $collector; then
  SERVICE=adekio-collector
  UNIT_TEMPLATE=adekio-collector.service
  LABEL="Adekio collector"
else
  SERVICE=adekio
  UNIT_TEMPLATE=adekio.service
  LABEL="Adekio"
fi
readonly SERVICE UNIT_TEMPLATE LABEL
readonly SERVICE_USER=$SERVICE
readonly INSTALL_DIR=/opt/$SERVICE
readonly BIN_DIR=$INSTALL_DIR/bin
readonly CONF_DIR=/etc/$SERVICE
readonly CONF_FILE=$CONF_DIR/config.yaml
readonly DATA_DIR=/var/lib/$SERVICE
readonly UNIT_FILE=/etc/systemd/system/$SERVICE.service
# Updater: installs a version requested from the console (Settings > Update), as root.
readonly UPDATE_UNIT=/etc/systemd/system/$SERVICE-update.service
readonly UPDATE_PATH=/etc/systemd/system/$SERVICE-update.path

[[ $EUID -eq 0 ]] || die "must run as root (sudo)"
command -v systemctl >/dev/null || die "systemd is required"

if $uninstall; then
  systemctl disable --now "$SERVICE-update.path" 2>/dev/null || true
  systemctl disable --now "$SERVICE" 2>/dev/null || true
  rm -f "$UNIT_FILE" "$UPDATE_UNIT" "$UPDATE_PATH"
  systemctl daemon-reload
  rm -rf "$INSTALL_DIR"
  if $purge; then
    rm -rf "$CONF_DIR" "$DATA_DIR"
    userdel "$SERVICE_USER" 2>/dev/null || true
    echo "$LABEL removed, including configuration and data."
  else
    echo "$LABEL removed. Kept $CONF_DIR and $DATA_DIR (use --purge to delete them)."
  fi
  exit 0
fi

# Binary: explicit path, next to this script, release archive root, or repository build.
if [[ -z $binary ]]; then
  for candidate in "$SCRIPT_DIR/adekio" "$SCRIPT_DIR/../../adekio" "$SCRIPT_DIR/../../bin/adekio"; do
    if [[ -f $candidate ]]; then
      binary=$candidate
      break
    fi
  done
fi
[[ -n $binary && -f $binary ]] || die "adekio binary not found (use --binary PATH)"
if $collector; then
  if [[ ! -f $CONF_FILE || -n $token || -n $server_url ]]; then
    [[ -n $server_url && -n $token ]] || die "--server-url and --token are required (Settings > Collectors on the server)"
  fi
  [[ -z $ca_file || -f $ca_file ]] || die "CA file not found: $ca_file"
elif [[ ! $port =~ ^[0-9]+$ ]] || ((port < 1 || port > 65535)); then
  die "invalid port: $port"
fi
[[ -f $SCRIPT_DIR/$UNIT_TEMPLATE ]] || die "$UNIT_TEMPLATE not found next to this script"

# 1. System account without login.
if ! id "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --no-create-home --home-dir "$DATA_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
  echo "Created system user $SERVICE_USER"
fi

# 2. Binary, replaced atomically (safe while the service runs).
install -d -m 0755 "$BIN_DIR"
install -m 0755 "$binary" "$BIN_DIR/adekio.new"
mv -f "$BIN_DIR/adekio.new" "$BIN_DIR/adekio"
echo "Installed $("$BIN_DIR/adekio" version)"

# 3. Configuration, readable by the service only: created once and never overwritten, except the
#    connection of a collector given again (new token).
install -d -m 0750 -o root -g "$SERVICE_USER" "$CONF_DIR"
write_config() {
  (
    umask 027
    cat >"$CONF_FILE"
  )
  chown root:"$SERVICE_USER" "$CONF_FILE"
}
if $collector && [[ -n $token ]]; then
  ca_line=""
  if [[ -n $ca_file ]]; then
    install -m 0640 -o root -g "$SERVICE_USER" "$ca_file" "$CONF_DIR/ca.pem"
    ca_line="  ca_file: $CONF_DIR/ca.pem"
  fi
  if [[ -f $CONF_FILE ]]; then
    echo "Replacing the connection in $CONF_FILE"
  else
    echo "Created $CONF_FILE"
  fi
  write_config <<EOF
# Adekio remote collector. ADEKIO_* environment variables override these values.
collector:
  server_url: "$server_url"
  token: "$token"
  allow_http: $allow_http
$ca_line
data_dir: $DATA_DIR
log:
  level: info
  format: text
EOF
elif [[ ! -f $CONF_FILE ]]; then
  write_config <<EOF
# Adekio CMDB configuration. ADEKIO_* environment variables override these values.
# Reference: config.example.yaml in the release archive.
server:
  address: ":$port"
database:
  url: "$database_url"
data_dir: $DATA_DIR
log:
  level: info
  format: text
EOF
  echo "Created $CONF_FILE"
else
  echo "Keeping existing $CONF_FILE"
fi

# 4. Validate the configuration as the service user before (re)starting.
if $collector; then
  runuser -u "$SERVICE_USER" -- "$BIN_DIR/adekio" collector --check --config "$CONF_FILE" ||
    die "configuration check failed: fix $CONF_FILE and re-run"
else
  runuser -u "$SERVICE_USER" -- "$BIN_DIR/adekio" check --config "$CONF_FILE" ||
    die "configuration check failed: fix $CONF_FILE and re-run"
fi

# 5. systemd units: the service, and its updater. The updater runs as root apart from the service
#    (which cannot write its own program): when the service asks for a version from the console,
#    it checks the signed release, replaces the program, restarts the service and puts the
#    previous program back if the new one does not start.
install -m 0644 "$SCRIPT_DIR/$UNIT_TEMPLATE" "$UNIT_FILE"
start_wait=15m
$collector && start_wait=5m
"$BIN_DIR/adekio" update setup --service "$SERVICE" --data-dir "$DATA_DIR" --wait "$start_wait" >/dev/null
cat >"$UPDATE_UNIT" <<EOF
[Unit]
Description=$LABEL update (installs a version requested from the console)

[Service]
Type=oneshot
ExecStart=$BIN_DIR/adekio update apply
TimeoutStartSec=40min
NoNewPrivileges=true
ProtectHome=true
PrivateTmp=true
EOF
cat >"$UPDATE_PATH" <<EOF
[Unit]
Description=$LABEL update request

[Path]
PathExists=$DATA_DIR/update/request.json
Unit=$SERVICE-update.service

[Install]
WantedBy=multi-user.target
EOF
chmod 0644 "$UPDATE_UNIT" "$UPDATE_PATH"
systemctl daemon-reload
systemctl enable "$SERVICE" >/dev/null
systemctl enable --now "$SERVICE-update.path" >/dev/null
started=$(date '+%Y-%m-%d %H:%M:%S')
systemctl restart "$SERVICE"

# 6. Wait until the server answers, or the collector reaches its server.
deadline=$((SECONDS + HEALTH_TIMEOUT_S))
if $collector; then
  while ((SECONDS < deadline)); do
    if journalctl -u "$SERVICE" --since "$started" --no-pager -q 2>/dev/null | grep -q "connected to the server"; then
      echo "Adekio collector is running and connected to its server."
      exit 0
    fi
    systemctl is-active --quiet "$SERVICE" || die "service stopped; see: journalctl -u $SERVICE -n 50"
    sleep 2
  done
  echo "warning: the collector runs but has not reached its server yet; see: journalctl -u $SERVICE -n 50" >&2
  exit 0
fi
listen_port=$(sed -n 's/^  address: *"\{0,1\}[^:]*:\([0-9]*\)"\{0,1\}.*/\1/p' "$CONF_FILE" | head -n 1)
while ((SECONDS < deadline)); do
  if "$BIN_DIR/adekio" healthcheck --config "$CONF_FILE" >/dev/null 2>&1; then
    echo "Adekio is running: http://$(hostname -f 2>/dev/null || hostname):${listen_port:-$port}"
    if [[ -f "$DATA_DIR/initial-admin-password.txt" ]]; then
      echo "First sign-in: user admin, temporary password in $DATA_DIR/initial-admin-password.txt"
      echo "(readable by root only; to change at the first sign-in, then the file is deleted)"
    fi
    exit 0
  fi
  sleep 2
done
die "service not healthy after ${HEALTH_TIMEOUT_S}s; see: journalctl -u $SERVICE -n 50"
