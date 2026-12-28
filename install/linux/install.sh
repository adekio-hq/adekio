#!/usr/bin/env bash
# Installs, updates, modifies or removes Adekio CMDB as a systemd service, or a remote collector.
#
#   sudo ./install.sh                     guided installation: detects what is installed and offers
#                                         to install, update, modify or uninstall (FR / EN / ES)
#   sudo ./install.sh [--binary PATH] [--port 8080] [--database-url URL] [--open-firewall]
#   sudo ./install.sh --collector --server-url URL --token TOKEN [--ca-file PEM] [--allow-http]
#   sudo ./install.sh [--collector] --uninstall [--purge]
#   sudo ./install.sh --yes               upgrade without questions, configuration kept
#
# With options (other than --lang alone), the script runs without questions. Re-running it upgrades the binary and keeps
# the existing configuration (a port, a database URL, or the server address and token of a
# collector replace the old ones when they are given); an older version than the installed one is refused unless --allow-downgrade is given.
# The database URL and the token may come from ADEKIO_DATABASE_URL and ADEKIO_COLLECTOR_TOKEN
# instead (kept out of the shell history).
set -euo pipefail

readonly HEALTH_TIMEOUT_S=90

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
readonly SCRIPT_DIR
readonly ADMIN_CMD=/usr/local/sbin/adekio-admin

binary=""
port=8080
port_given=false
database_url="${ADEKIO_DATABASE_URL:-}"
collector=false
server_url=""
token="${ADEKIO_COLLECTOR_TOKEN:-}"
ca_file=""
allow_http=false
uninstall=false
purge=false
allow_downgrade=false
open_firewall=false
mail_host="" mail_from="" mail_admin=""
interactive=false
ui_lang=""

usage() {
  sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
  echo "error: $*" >&2
  if $interactive && [[ -z ${IN_STEP-} ]]; then
    printf '\n  %s%s%s\n' "${RED-}" "$*" "${RESET-}" >&3
    [[ -n ${LOG-} ]] && printf '  %s\n' "$(t log_at "$LOG")" >&3
  fi
  exit 1
}

if [[ ($# -eq 0 || ($# -eq 2 && $1 == --lang)) && -t 0 && -t 1 ]]; then
  interactive=true
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary) binary=${2:?--binary needs a path}; shift 2 ;;
    --port) port=${2:?--port needs a value}; port_given=true; shift 2 ;;
    --database-url) database_url=${2:?--database-url needs a value}; shift 2 ;;
    --collector) collector=true; shift ;;
    --server-url) server_url=${2:?--server-url needs a value}; shift 2 ;;
    --token) token=${2:?--token needs a value}; shift 2 ;;
    --ca-file) ca_file=${2:?--ca-file needs a path}; shift 2 ;;
    --allow-http) allow_http=true; shift ;;
    --uninstall) uninstall=true; shift ;;
    --purge) purge=true; shift ;;
    --allow-downgrade) allow_downgrade=true; shift ;;
    --open-firewall) open_firewall=true; shift ;;
    -i | --interactive) interactive=true; shift ;;
    -y | --yes) shift ;; # without questions (any option does it): upgrade keeping the configuration
    --lang) ui_lang=${2:?--lang needs fr, en or es}; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

# An option that would be ignored is refused: --purge alone would update instead of removing.
if $purge && ! $uninstall; then die "--purge goes with --uninstall"; fi
if $collector; then
  if $port_given || $open_firewall || [[ $database_url != "${ADEKIO_DATABASE_URL:-}" ]]; then
    die "--port, --open-firewall and --database-url are for the server, not for a collector"
  fi
elif [[ -n $server_url || -n $ca_file || $token != "${ADEKIO_COLLECTOR_TOKEN:-}" ]] || $allow_http; then
  die "--server-url, --token, --ca-file and --allow-http go with --collector"
fi

# ---- Components ------------------------------------------------------------------------------
# The server and a collector may live on the same host: each has its own service, account and
# directories. use_component sets the names of one of them.
use_component() {
  if [[ $1 == collector ]]; then
    collector=true
    SERVICE=adekio-collector
    UNIT_TEMPLATE=adekio-collector.service
    LABEL="Adekio collector"
  else
    collector=false
    SERVICE=adekio
    UNIT_TEMPLATE=adekio.service
    LABEL="Adekio"
  fi
  SERVICE_USER=$SERVICE
  INSTALL_DIR=/opt/$SERVICE
  BIN_DIR=$INSTALL_DIR/bin
  CONF_DIR=/etc/$SERVICE
  CONF_FILE=$CONF_DIR/config.yaml
  DATA_DIR=/var/lib/$SERVICE
  UNIT_FILE=/etc/systemd/system/$SERVICE.service
  # Updater: installs a version requested from the console (Settings > Update), as root.
  UPDATE_UNIT=/etc/systemd/system/$SERVICE-update.service
  UPDATE_PATH=/etc/systemd/system/$SERVICE-update.path
}

if $collector; then use_component collector; else use_component server; fi

[[ $EUID -eq 0 ]] || die "must run as root (sudo)"
command -v systemctl >/dev/null || die "systemd is required"

# Version printed by an adekio program ("adekio 1.9.1 (commit …)"), empty if unknown.
program_version() {
  local out
  out=$("$1" version 2>/dev/null) || return 0
  # shellcheck disable=SC2086 # split into words
  set -- $out
  [[ ${1-} == adekio ]] && echo "${2-}"
  return 0
}

# Orders two release versions (1.9.1, 1.9.1-rc.2): prints -1, 0 or 1. A version that does not
# parse (development build) compares equal.
compare_versions() {
  local re='^v?([0-9]+)\.([0-9]+)\.([0-9]+)(-([0-9A-Za-z.]+))?$' a b i x y pa pb
  [[ $1 =~ $re ]] || { echo 0; return; }
  a=("${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"); pa=${BASH_REMATCH[5]}
  [[ $2 =~ $re ]] || { echo 0; return; }
  b=("${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"); pb=${BASH_REMATCH[5]}
  for i in 0 1 2; do
    x=$((10#${a[i]})); y=$((10#${b[i]}))
    ((x < y)) && { echo -1; return; }
    ((x > y)) && { echo 1; return; }
  done
  [[ $pa == "$pb" ]] && { echo 0; return; }
  [[ -z $pa ]] && { echo 1; return; }
  [[ -z $pb ]] && { echo -1; return; }
  local IFS=. ia ib n
  read -ra ia <<<"$pa"; read -ra ib <<<"$pb"
  n=${#ia[@]}; ((${#ib[@]} < n)) && n=${#ib[@]}
  for ((i = 0; i < n; i++)); do
    x=${ia[i]}; y=${ib[i]}
    if [[ $x =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]]; then
      ((10#$x < 10#$y)) && { echo -1; return; }
      ((10#$x > 10#$y)) && { echo 1; return; }
    elif [[ $x =~ ^[0-9]+$ ]]; then echo -1; return
    elif [[ $y =~ ^[0-9]+$ ]]; then echo 1; return
    elif [[ $x < $y ]]; then echo -1; return
    elif [[ $x > $y ]]; then echo 1; return
    fi
  done
  ((${#ia[@]} < ${#ib[@]})) && { echo -1; return; }
  ((${#ia[@]} > ${#ib[@]})) && { echo 1; return; }
  echo 0
}

find_binary() {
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
}

# ---- Steps of an installation (also run by the guided installation) ------------------------

step_account() {
  if ! id "$SERVICE_USER" >/dev/null 2>&1; then
    useradd --system --no-create-home --home-dir "$DATA_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
    echo "Created system user $SERVICE_USER"
  fi
}

step_binary() {
  # An older version than the installed one may not suit the database, already updated by the
  # newer one: refused unless asked for.
  if [[ -x $BIN_DIR/adekio ]]; then
    local new old
    new=$(program_version "$binary")
    old=$(program_version "$BIN_DIR/adekio")
    if [[ -n $new && -n $old && $(compare_versions "$new" "$old") == -1 ]]; then
      $allow_downgrade || die "version $new is older than the installed version $old (the database may no longer suit it): use --allow-downgrade to install it anyway"
      echo "warning: installing version $new over the newer version $old (--allow-downgrade)" >&2
    fi
  fi
  # Replaced atomically (safe while the service runs), once the copy is complete: on a full disk
  # the installed program stays.
  install -d -m 0755 "$BIN_DIR"
  if ! install -m 0755 "$binary" "$BIN_DIR/adekio.new" || ! cmp -s "$binary" "$BIN_DIR/adekio.new"; then
    rm -f "$BIN_DIR/adekio.new"
    die "copying the program to $BIN_DIR failed (disk full?): the installed program was not changed"
  fi
  mv -f "$BIN_DIR/adekio.new" "$BIN_DIR/adekio"
  echo "Installed $("$BIN_DIR/adekio" version)"
}

# Written beside, then put in place: a full disk never leaves a truncated configuration.
write_config() {
  if ! (umask 027 && cat >"$CONF_FILE.new") || ! chown root:"$SERVICE_USER" "$CONF_FILE.new"; then
    rm -f "$CONF_FILE.new"
    die "writing $CONF_FILE failed (disk full?)"
  fi
  mv -f "$CONF_FILE.new" "$CONF_FILE"
}

# update_config: writes the choices given for a server into the configuration already there, so
# that it never keeps the address of another database than the one just prepared.
update_config() {
  local sets=() address
  [[ -n $database_url ]] && sets+=("database.url=$database_url")
  if $port_given; then
    address=$("$BIN_DIR/adekio" config get --file "$CONF_FILE" server.address 2>/dev/null) || address=""
    [[ $address == *:* ]] || address=:
    sets+=("server.address=${address%:*}:$port")
  fi
  [[ -n ${ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL-} ]] && sets+=("security.initial_admin_email=$ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL")
  if [[ -n ${ADEKIO_NOTIFICATIONS_SMTP_HOST-} ]]; then
    "$BIN_DIR/adekio" config set --file "$CONF_FILE" "notifications.smtp.port=${ADEKIO_NOTIFICATIONS_SMTP_PORT:-25}" || die "cannot change $CONF_FILE"
    sets+=("notifications.language=${ADEKIO_NOTIFICATIONS_LANGUAGE:-fr}" "notifications.smtp.host=$ADEKIO_NOTIFICATIONS_SMTP_HOST"
      "notifications.smtp.security=${ADEKIO_NOTIFICATIONS_SMTP_SECURITY:-starttls}" "notifications.smtp.username=${ADEKIO_NOTIFICATIONS_SMTP_USERNAME-}"
      "notifications.smtp.password=${ADEKIO_NOTIFICATIONS_SMTP_PASSWORD-}" "notifications.smtp.from=${ADEKIO_NOTIFICATIONS_SMTP_FROM-}")
  fi
  ((${#sets[@]})) || return 0
  set_config "$BIN_DIR/adekio" "${sets[@]}" || die "cannot change $CONF_FILE"
  echo "Changed in $CONF_FILE: $(printf '%s\n' "${sets[@]%%=*}" | paste -sd ' ')"
}

# set_config program key=value…: writes texts to the configuration, given through the standard
# input (an argument is readable by every account of the machine).
set_config() {
  local program=$1
  shift
  printf '%s\n' "$@" | "$program" config set --file "$CONF_FILE" --string -
}

# Configuration, readable by the service only: created once and never overwritten, except what is
# given again (port and database of a server, connection of a collector).
step_config() {
  install -d -m 0750 -o root -g "$SERVICE_USER" "$CONF_DIR"
  if $collector && [[ -n $token ]]; then
    local ca_line=""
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
$(mail_config)
EOF
    echo "Created $CONF_FILE"
  else
    echo "Keeping existing $CONF_FILE"
    $collector || update_config
  fi
}

# yaml_text value: a single-quoted YAML string (only the quote is doubled).
yaml_text() {
  local q="'"
  printf "'%s'" "${1//$q/$q$q}"
}

# mail_config: the address of admin and the mail server of a new configuration, from
# ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL and ADEKIO_NOTIFICATIONS_SMTP_* (the server copies the mail
# server to Settings > Notifications at its first start, then removes the password from the file).
mail_config() {
  if [[ -n ${ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL-} ]]; then
    printf 'security:\n  initial_admin_email: %s\n' "$(yaml_text "$ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL")"
  fi
  [[ -n ${ADEKIO_NOTIFICATIONS_SMTP_HOST-} ]] || return 0
  local smtp_port=${ADEKIO_NOTIFICATIONS_SMTP_PORT:-25}
  [[ $smtp_port =~ ^[0-9]+$ ]] || die "ADEKIO_NOTIFICATIONS_SMTP_PORT is not a number"
  printf 'notifications:\n  language: %s\n  smtp:\n' "$(yaml_text "${ADEKIO_NOTIFICATIONS_LANGUAGE:-fr}")"
  printf '    host: %s\n    port: %s\n    security: %s\n' "$(yaml_text "$ADEKIO_NOTIFICATIONS_SMTP_HOST")" "$smtp_port" \
    "$(yaml_text "${ADEKIO_NOTIFICATIONS_SMTP_SECURITY:-starttls}")"
  printf '    username: %s\n    password: %s\n    from: %s\n' "$(yaml_text "${ADEKIO_NOTIFICATIONS_SMTP_USERNAME-}")" \
    "$(yaml_text "${ADEKIO_NOTIFICATIONS_SMTP_PASSWORD-}")" "$(yaml_text "${ADEKIO_NOTIFICATIONS_SMTP_FROM-}")"
}

# Validate the configuration as the service user before (re)starting.
step_check() {
  if $collector; then
    runuser -u "$SERVICE_USER" -- "$BIN_DIR/adekio" collector --check --config "$CONF_FILE" ||
      die "configuration check failed: fix $CONF_FILE and re-run"
  else
    runuser -u "$SERVICE_USER" -- "$BIN_DIR/adekio" check --config "$CONF_FILE" ||
      die "configuration check failed: fix $CONF_FILE and re-run"
  fi
}

# systemd units: the service, and its updater. The updater runs as root apart from the service
# (which cannot write its own program): when the service asks for a version from the console, it
# checks the signed release, replaces the program, restarts the service and puts the previous
# program back if the new one does not start.
step_units() {
  [[ -f $SCRIPT_DIR/$UNIT_TEMPLATE ]] || die "$UNIT_TEMPLATE not found next to this script"
  install -m 0644 "$SCRIPT_DIR/$UNIT_TEMPLATE" "$UNIT_FILE"
  local start_wait=15m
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
  # Administration view of the machine: sudo adekio-admin (adekio admin of the installed program).
  cat >"$ADMIN_CMD" <<'EOF'
#!/bin/sh
# Administration view of Adekio (written by install.sh): services, console, disk, backups, log.
for p in /opt/adekio/bin/adekio /opt/adekio-collector/bin/adekio; do
  [ -x "$p" ] && exec "$p" admin "$@"
done
echo "Adekio is not installed on this machine" >&2
exit 1
EOF
  chmod 0755 "$ADMIN_CMD"
  systemctl daemon-reload
  systemctl enable "$SERVICE" >/dev/null
  systemctl enable --now "$SERVICE-update.path" >/dev/null
}

# Firewall: ufw or firewalld, when asked (--open-firewall or the guided installation).
step_firewall() {
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    ufw allow "$port/tcp" >/dev/null
    echo "Firewall (ufw): TCP $port open"
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --quiet --permanent --add-port="$port/tcp"
    firewall-cmd --quiet --reload
    echo "Firewall (firewalld): TCP $port open"
  else
    echo "No active firewall (ufw, firewalld): nothing to open"
  fi
}

step_start() {
  STARTED=$(date '+%Y-%m-%d %H:%M:%S')
  systemctl restart "$SERVICE"
}

# Wait until the server answers, or the collector reaches its server.
step_wait() {
  local deadline=$((SECONDS + HEALTH_TIMEOUT_S))
  if $collector; then
    while ((SECONDS < deadline)); do
      if journalctl -u "$SERVICE" --since "$STARTED" --no-pager -q 2>/dev/null | grep -q "connected to the server"; then
        echo "Adekio collector is running and connected to its server."
        return 0
      fi
      systemctl is-active --quiet "$SERVICE" || die "service stopped; see: journalctl -u $SERVICE -n 50"
      sleep 2
    done
    echo "warning: the collector runs but has not reached its server yet; see: journalctl -u $SERVICE -n 50" >&2
    return 0
  fi
  LISTEN_PORT=$(sed -n 's/^  address: *"\{0,1\}[^:]*:\([0-9]*\)"\{0,1\}.*/\1/p' "$CONF_FILE" | head -n 1)
  LISTEN_PORT=${LISTEN_PORT:-$port}
  while ((SECONDS < deadline)); do
    if "$BIN_DIR/adekio" healthcheck --config "$CONF_FILE" >/dev/null 2>&1; then
      echo "Adekio is running: $(console_url "$BIN_DIR/adekio" "$LISTEN_PORT")"
      if [[ -f "$DATA_DIR/initial-admin-password.txt" ]]; then
        echo "First sign-in: user admin, temporary password in $DATA_DIR/initial-admin-password.txt"
        echo "(readable by root only; to change at the first sign-in, then the file is deleted)"
      fi
      echo "Administration of this machine: sudo adekio-admin"
      return 0
    fi
    # No database yet (not installed, stopped, account refused): systemd restarts the service
    # until it answers, so the installation is done and says so.
    if (($(journalctl -u "$SERVICE" --since "$STARTED" --no-pager -q 2>/dev/null | grep -c "database not reachable yet") >= 4)); then
      echo "warning: Adekio is installed, but its database does not answer yet (or refuses the account):" >&2
      echo "the service starts by itself once it answers; see: journalctl -u $SERVICE -n 50" >&2
      return 0
    fi
    sleep 2
  done
  die "service not healthy after ${HEALTH_TIMEOUT_S}s; see: journalctl -u $SERVICE -n 50"
}

# console_url program port: the address of the console, https:// when its configuration has a
# certificate.
console_url() {
  local scheme=http
  if [[ -f $CONF_FILE && -n $("$1" config get --file "$CONF_FILE" server.tls.cert_file 2>/dev/null) ]]; then scheme=https; fi
  printf '%s://%s:%s' "$scheme" "$(host_name)" "$2"
}

host_name() {
  hostname -f 2>/dev/null || hostname
}

do_uninstall() {
  systemctl disable --now "$SERVICE-update.path" 2>/dev/null || true
  systemctl disable --now "$SERVICE" 2>/dev/null || true
  rm -f "$UNIT_FILE" "$UPDATE_UNIT" "$UPDATE_PATH"
  systemctl daemon-reload
  rm -rf "$INSTALL_DIR"
  [[ -d /opt/adekio || -d /opt/adekio-collector ]] || rm -f "$ADMIN_CMD"
  if $purge; then
    rm -rf "$CONF_DIR" "$DATA_DIR"
    userdel "$SERVICE_USER" 2>/dev/null || true
    echo "$LABEL removed, including configuration and data."
  else
    echo "$LABEL removed. Kept $CONF_DIR and $DATA_DIR (use --purge to delete them)."
  fi
}

# ---- Without questions -------------------------------------------------------------------------
if ! $interactive; then
  if $uninstall; then
    do_uninstall
    exit 0
  fi
  find_binary
  if $collector; then
    if [[ ! -f $CONF_FILE || -n $token || -n $server_url ]]; then
      [[ -n $server_url && -n $token ]] || die "--server-url and --token are required (Settings > Collectors on the server)"
    fi
    [[ -z $ca_file || -f $ca_file ]] || die "CA file not found: $ca_file"
  elif [[ ! $port =~ ^[0-9]+$ ]] || ((port < 1 || port > 65535)); then
    die "invalid port: $port"
  fi
  [[ -f $SCRIPT_DIR/$UNIT_TEMPLATE ]] || die "$UNIT_TEMPLATE not found next to this script"
  step_account
  step_binary
  step_config
  step_check
  step_units
  if $open_firewall && ! $collector; then
    $port_given || port=$(sed -n 's/^  address: *"\{0,1\}[^:]*:\([0-9]*\)"\{0,1\}.*/\1/p' "$CONF_FILE" | head -n 1)
    step_firewall
  fi
  step_start
  step_wait
  exit 0
fi

# ==== Guided installation ======================================================================
# Questions in French, English or Spanish (language of the system, or --lang), one screen per step.

[[ -t 0 ]] || die "the guided installation needs a terminal: give options (see --help)"
exec 3>&1

if [[ -z $ui_lang ]]; then
  case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in
    fr*) ui_lang=fr ;;
    es*) ui_lang=es ;;
    *) ui_lang=en ;;
  esac
fi
[[ $ui_lang == fr || $ui_lang == en || $ui_lang == es ]] || die "--lang: fr, en or es"

# Colours and symbols, when the terminal allows them (NO_COLOR turns the colours off).
BOLD="" DIM="" RED="" GREEN="" YELLOW="" BLUE="" RESET=""
if [[ -z ${NO_COLOR-} ]] && command -v tput >/dev/null && (($(tput colors 2>/dev/null || echo 0) >= 8)); then
  BOLD=$(tput bold) DIM=$(tput dim) RED=$(tput setaf 1) GREEN=$(tput setaf 2) YELLOW=$(tput setaf 3)
  BLUE=$(tput setaf 4) RESET=$(tput sgr0)
fi
OK="OK" KO="X" DOT="-" LINE="-" TO="->"
# UTF-8 symbols when bash itself reads UTF-8 (one character, not three bytes).
utf8_probe="─"
if [[ ${#utf8_probe} == 1 ]]; then
  OK="✓" KO="✗" DOT="·" LINE="─" TO="→"
fi

declare -A FR EN ES
FR=(
  [title]="assistant d’installation"
  [here]="Sur cette machine"
  [server]="Serveur Adekio"
  [collector]="Collecteur distant"
  [none]="non installé"
  [active]="service démarré"
  [inactive]="service arrêté"
  [broken]="installation incomplète"
  [question]="Que voulez-vous faire ?"
  [m_install]="Installer Adekio %s"
  [m_update]="Mettre à jour vers %s"
  [m_update_same]="Mettre à jour : indisponible, la version %s est déjà installée"
  [m_update_older]="Mettre à jour : indisponible, ce paquet contient la version %s, plus ancienne que la version installée (%s)"
  [m_modify]="Modifier (port, base de données, collecteur…)"
  [m_uninstall]="Désinstaller"
  [m_quit]="Quitter"
  [choice]="Votre choix"
  [bad_choice]="Choix invalide."
  [unavailable]="Ce choix n’est pas disponible."
  [yes_no]="o/n"
  [yes]="o"
  [no]="n"
  [lic_title]="Licence"
  [lic_text]="Adekio s’utilise selon sa licence (LICENSE.md, en français puis en anglais)."
  [lic_ask]="Lire la licence (l), l’accepter (o) ou refuser (n) ?"
  [lic_refused]="Licence refusée : rien n’a été installé."
  [comp_title]="Composants"
  [comp_server]="Le serveur : console web, inventaire, supervision (le plus courant)"
  [comp_collector]="Un collecteur distant, pour un réseau isolé d’un serveur Adekio"
  [comp_both]="Les deux"
  [db_title]="Base de données"
  [db_text]="Le serveur enregistre l’inventaire et sa configuration dans PostgreSQL (conseillé), MariaDB / MySQL ou SQL Server, sur cette machine ou ailleurs."
  [db_kind]="Type de base"
  [db_pg]="PostgreSQL (conseillé)"
  [db_maria]="MariaDB / MySQL"
  [db_mssql]="Microsoft SQL Server"
  [db_host]="Serveur"
  [db_port]="Port"
  [db_name]="Nom de la base"
  [db_user]="Compte"
  [db_pass]="Mot de passe"
  [db_pass_gen]="Mot de passe (Entrée : en générer un)"
  [db_pass_keep]="Mot de passe (Entrée : inchangé)"
  [db_local_pg]="PostgreSQL est installé sur cette machine : créer le compte %s et la base %s ?"
  [db_no_pg]="PostgreSQL n’est pas installé sur cette machine (sudo apt install postgresql, ou dnf install postgresql-server) : voir le guide d’installation."
  [db_testing]="Test de la connexion…"
  [db_ok]="Connexion réussie"
  [db_fail]="Connexion impossible : %s"
  [db_retry]="Ressaisir (r), continuer quand même (c) ou quitter (q) ?"
  [db_err_refused]="aucune base ne répond sur %s (service arrêté, autre port ou pare-feu)."
  [db_err_auth]="compte ou mot de passe refusé par la base."
  [db_err_nodb]="la base « %s » n’existe pas sur ce serveur."
  [db_err_host]="serveur « %s » introuvable."
  [db_err_timeout]="%s ne répond pas (délai dépassé)."
  [db_later]="La base sera créée pendant l’installation."
  [kept_title]="Installation précédente"
  [kept_text]="Cette machine garde la configuration d’une installation précédente (%s), avec la base %s."
  [kept_ask]="La reprendre telle quelle ? (Non : répondre aux questions, elle sera modifiée)"
  [kept_anyway]="La reprendre quand même ? (Non : répondre aux questions)"
  [net_title]="Console web"
  [net_port]="Port HTTP de la console"
  [net_busy]="Le port %s est déjà utilisé sur cette machine."
  [net_bad]="Un port est un nombre entre 1 et 65535."
  [net_fw]="Ouvrir le port %s dans le pare-feu (%s) ?"
  [mail_title]="Messagerie"
  [mail_text]="Adekio envoie les alertes par e-mail et avertit l’adresse du compte admin si quelqu’un change son mot de passe depuis cette machine (sudo adekio-admin). Le réglage passe dans la console (Paramètres > Notifications) au premier démarrage avec la base."
  [mail_admin]="E-mail du compte admin (responsable ou liste de diffusion ; Entrée : aucun)"
  [mail_host]="Serveur SMTP (Entrée : aucun)"
  [mail_none]="Sans serveur de messagerie, personne ne recevra les alertes par e-mail ni l’avertissement d’un nouveau mot de passe d’admin donné depuis cette machine : seul le journal d’audit le notera. Vous pourrez le régler plus tard dans la console (Paramètres > Notifications)."
  [mail_none_ok]="Continuer sans messagerie ?"
  [mail_port]="Port"
  [mail_security]="Sécurité"
  [mail_sec_none]="Aucune"
  [mail_user]="Compte (Entrée : sans authentification)"
  [mail_pass]="Mot de passe du compte"
  [mail_from]="Expéditeur (adresse e-mail)"
  [mail_bad_host]="Un nom ou une adresse IP, sans port (le port est demandé ensuite)."
  [mail_bad_address]="Ce n’est pas une adresse e-mail."
  [mail_test]="Envoyer un e-mail de test à %s ?"
  [mail_sent]="E-mail envoyé à %s : vérifiez qu’il arrive."
  [mail_failed]="Échec : %s"
  [mail_keep]="Garder ce serveur quand même ? (Non : le ressaisir)"
  [coll_title]="Collecteur distant"
  [coll_text]="Sur le serveur : Paramètres > Collecteurs, créez un collecteur, puis copiez son adresse et son jeton."
  [coll_url]="Adresse du serveur (https://…)"
  [coll_token]="Jeton (adkc_…)"
  [coll_token_keep]="Jeton (Entrée : inchangé)"
  [coll_ca]="Autorité de certification, fichier .pem (Entrée : aucune)"
  [coll_http]="Autoriser cette adresse http:// non chiffrée (laboratoire seulement) ?"
  [coll_bad_url]="L’adresse doit commencer par https:// (ou http://)."
  [coll_bad_token]="Le jeton d’un collecteur commence par adkc_."
  [coll_no_ca]="Fichier introuvable."
  [sum_title]="Récapitulatif"
  [sum_prog]="Programme"
  [sum_conf]="Configuration"
  [sum_data]="Données"
  [sum_db]="Base"
  [sum_console]="Console"
  [sum_mail]="Messagerie"
  [sum_mail_none]="aucune (à régler dans la console)"
  [sum_admin]="E-mail de l’admin"
  [sum_fw]="Pare-feu"
  [sum_fw_open]="port %s ouvert (%s)"
  [sum_fw_none]="inchangé"
  [sum_server_url]="Serveur"
  [sum_token]="Jeton"
  [sum_go]="Lancer l’installation ?"
  [cancelled]="Rien n’a été changé."
  [s_pgdb]="Compte et base PostgreSQL"
  [s_account]="Compte système %s"
  [s_binary]="Programme"
  [s_config]="Configuration"
  [s_check]="Vérification de la configuration"
  [s_units]="Services systemd"
  [s_firewall]="Pare-feu"
  [s_start]="Démarrage du service"
  [s_wait]="Attente de la réponse"
  [s_stop]="Retrait : %s"
  [s_restart]="Redémarrage du service"
  [done_install]="Adekio est installé et démarré."
  [done_update]="Adekio est à jour."
  [done_modify]="Modification appliquée."
  [done_uninstall]="Adekio est désinstallé."
  [console_at]="Console"
  [first_login]="Première connexion"
  [first_login_text]="compte admin, mot de passe provisoire : %s"
  [first_login_note]="À changer à la première connexion ; le fichier %s est alors supprimé."
  [https_note]="Sans certificat (HTTPS), mots de passe et sessions circulent en clair : activez HTTPS avant d’ouvrir la console au-delà de ce réseau (guide, section HTTPS)."
  [logs]="Journal"
  [admin]="Administration"
  [coll_connected]="Le collecteur est connecté à son serveur."
  [coll_waiting]="Le collecteur tourne mais n’a pas encore joint son serveur : vérifiez l’adresse, le jeton et le pare-feu (journalctl -u adekio-collector -n 50)."
  [upd_confirm]="Le service redémarre (une à quelques minutes). La configuration et les données sont gardées ; le serveur met à jour le schéma de la base à son démarrage."
  [upd_backup]="Conseil : sauvegardez avant : sudo -u adekio %s backup --config %s"
  [mod_title]="Modifier"
  [mod_port]="Changer le port de la console (actuel : %s)"
  [mod_db]="Changer la base de données (actuelle : %s)"
  [mod_coll]="Changer la connexion du collecteur (serveur : %s)"
  [mod_add_coll]="Ajouter un collecteur distant"
  [mod_add_server]="Ajouter le serveur"
  [mod_rem_coll]="Retirer le collecteur (configuration et données gardées)"
  [mod_rem_server]="Retirer le serveur (configuration et données gardées)"
  [mod_back]="Retour"
  [mod_confirm]="Appliquer ?"
  [un_title]="Désinstaller"
  [un_list]="Seront retirés : services, programme (%s)."
  [un_db]="La base de données n’est jamais touchée."
  [un_purge]="Supprimer aussi la configuration et les données (%s) ?"
  [un_purge_warn]="Suppression définitive : configuration, clé secret.key, mesures, journaux. Sans la clé, les identifiants enregistrés dans la base ne se déchiffrent plus."
  [un_confirm]="Désinstaller ?"
  [un_kept]="Gardés : %s"
  [log_at]="Détails : %s"
  [failed]="L’opération n’a pas abouti."
)
EN=(
  [title]="setup"
  [here]="On this machine"
  [server]="Adekio server"
  [collector]="Remote collector"
  [none]="not installed"
  [active]="service running"
  [inactive]="service stopped"
  [broken]="incomplete installation"
  [question]="What do you want to do?"
  [m_install]="Install Adekio %s"
  [m_update]="Update to %s"
  [m_update_same]="Update: unavailable, version %s is already installed"
  [m_update_older]="Update: unavailable, this package carries version %s, older than the installed version (%s)"
  [m_modify]="Modify (port, database, collector…)"
  [m_uninstall]="Uninstall"
  [m_quit]="Quit"
  [choice]="Your choice"
  [bad_choice]="Invalid choice."
  [unavailable]="This choice is not available."
  [yes_no]="y/n"
  [yes]="y"
  [no]="n"
  [lic_title]="Licence"
  [lic_text]="Adekio is used under its licence (LICENSE.md, in French then in English)."
  [lic_ask]="Read the licence (l), accept it (y) or refuse (n)?"
  [lic_refused]="Licence refused: nothing was installed."
  [comp_title]="Components"
  [comp_server]="The server: web console, inventory, monitoring (the usual choice)"
  [comp_collector]="A remote collector, for an isolated network of an Adekio server"
  [comp_both]="Both"
  [db_title]="Database"
  [db_text]="The server stores the inventory and its configuration in PostgreSQL (recommended), MariaDB / MySQL or SQL Server, on this machine or elsewhere."
  [db_kind]="Kind of database"
  [db_pg]="PostgreSQL (recommended)"
  [db_maria]="MariaDB / MySQL"
  [db_mssql]="Microsoft SQL Server"
  [db_host]="Server"
  [db_port]="Port"
  [db_name]="Database name"
  [db_user]="Account"
  [db_pass]="Password"
  [db_pass_gen]="Password (Enter: generate one)"
  [db_pass_keep]="Password (Enter: unchanged)"
  [db_local_pg]="PostgreSQL is installed on this machine: create the account %s and the database %s?"
  [db_no_pg]="PostgreSQL is not installed on this machine (sudo apt install postgresql, or dnf install postgresql-server): see the installation guide."
  [db_testing]="Testing the connection…"
  [db_ok]="Connected"
  [db_fail]="Cannot connect: %s"
  [db_retry]="Enter again (r), continue anyway (c) or quit (q)?"
  [db_err_refused]="no database answers on %s (service stopped, other port or firewall)."
  [db_err_auth]="account or password refused by the database."
  [db_err_nodb]="database \"%s\" does not exist on this server."
  [db_err_host]="server \"%s\" not found."
  [db_err_timeout]="%s does not answer (timeout)."
  [db_later]="The database will be created during the installation."
  [kept_title]="Previous installation"
  [kept_text]="This machine kept the configuration of a previous installation (%s), with the database %s."
  [kept_ask]="Use it again as it is? (No: answer the questions, it will be changed)"
  [kept_anyway]="Use it anyway? (No: answer the questions)"
  [net_title]="Web console"
  [net_port]="HTTP port of the console"
  [net_busy]="Port %s is already used on this machine."
  [net_bad]="A port is a number between 1 and 65535."
  [net_fw]="Open port %s in the firewall (%s)?"
  [mail_title]="Mail server"
  [mail_text]="Adekio sends the alerts by e-mail and warns the address of the admin account when someone changes its password from this machine (sudo adekio-admin). The setting moves to the console (Settings > Notifications) at the first start with the database."
  [mail_admin]="E-mail of the admin account (person in charge or mailing list; Enter: none)"
  [mail_host]="SMTP server (Enter: none)"
  [mail_none]="Without a mail server, nobody will get the alerts by e-mail nor the warning of a new admin password given from this machine: only the audit log will record it. You can set it later in the console (Settings > Notifications)."
  [mail_none_ok]="Continue without a mail server?"
  [mail_port]="Port"
  [mail_security]="Security"
  [mail_sec_none]="None"
  [mail_user]="Account (Enter: no authentication)"
  [mail_pass]="Password of the account"
  [mail_from]="Sender (e-mail address)"
  [mail_bad_host]="A name or an IP address, without port (the port is asked next)."
  [mail_bad_address]="This is not an e-mail address."
  [mail_test]="Send a test e-mail to %s?"
  [mail_sent]="E-mail sent to %s: check that it arrives."
  [mail_failed]="Failed: %s"
  [mail_keep]="Keep this server anyway? (No: enter it again)"
  [coll_title]="Remote collector"
  [coll_text]="On the server: Settings > Collectors, create a collector, then copy its address and its token."
  [coll_url]="Server address (https://…)"
  [coll_token]="Token (adkc_…)"
  [coll_token_keep]="Token (Enter: unchanged)"
  [coll_ca]="Certificate authority, .pem file (Enter: none)"
  [coll_http]="Allow this unencrypted http:// address (lab only)?"
  [coll_bad_url]="The address must start with https:// (or http://)."
  [coll_bad_token]="The token of a collector starts with adkc_."
  [coll_no_ca]="File not found."
  [sum_title]="Summary"
  [sum_prog]="Program"
  [sum_conf]="Configuration"
  [sum_data]="Data"
  [sum_db]="Database"
  [sum_console]="Console"
  [sum_mail]="Mail server"
  [sum_mail_none]="none (set it in the console)"
  [sum_admin]="Admin e-mail"
  [sum_fw]="Firewall"
  [sum_fw_open]="port %s open (%s)"
  [sum_fw_none]="unchanged"
  [sum_server_url]="Server"
  [sum_token]="Token"
  [sum_go]="Start the installation?"
  [cancelled]="Nothing was changed."
  [s_pgdb]="PostgreSQL account and database"
  [s_account]="System account %s"
  [s_binary]="Program"
  [s_config]="Configuration"
  [s_check]="Checking the configuration"
  [s_units]="systemd services"
  [s_firewall]="Firewall"
  [s_start]="Starting the service"
  [s_wait]="Waiting for it to answer"
  [s_stop]="Removing: %s"
  [s_restart]="Restarting the service"
  [done_install]="Adekio is installed and running."
  [done_update]="Adekio is up to date."
  [done_modify]="Change applied."
  [done_uninstall]="Adekio is uninstalled."
  [console_at]="Console"
  [first_login]="First sign-in"
  [first_login_text]="account admin, temporary password: %s"
  [first_login_note]="To change at the first sign-in; the file %s is then deleted."
  [https_note]="Without a certificate (HTTPS), passwords and sessions travel in clear text: turn on HTTPS before opening the console beyond this network (guide, HTTPS section)."
  [logs]="Log"
  [admin]="Administration"
  [coll_connected]="The collector is connected to its server."
  [coll_waiting]="The collector runs but has not reached its server yet: check the address, the token and the firewall (journalctl -u adekio-collector -n 50)."
  [upd_confirm]="The service restarts (one to a few minutes). The configuration and the data are kept; the server updates the database schema when it starts."
  [upd_backup]="Advice: back up first: sudo -u adekio %s backup --config %s"
  [mod_title]="Modify"
  [mod_port]="Change the port of the console (now: %s)"
  [mod_db]="Change the database (now: %s)"
  [mod_coll]="Change the connection of the collector (server: %s)"
  [mod_add_coll]="Add a remote collector"
  [mod_add_server]="Add the server"
  [mod_rem_coll]="Remove the collector (configuration and data kept)"
  [mod_rem_server]="Remove the server (configuration and data kept)"
  [mod_back]="Back"
  [mod_confirm]="Apply?"
  [un_title]="Uninstall"
  [un_list]="To be removed: services, program (%s)."
  [un_db]="The database is never touched."
  [un_purge]="Also delete the configuration and the data (%s)?"
  [un_purge_warn]="Deleted for good: configuration, secret.key key, measurements, logs. Without the key, the credentials stored in the database can no longer be decrypted."
  [un_confirm]="Uninstall?"
  [un_kept]="Kept: %s"
  [log_at]="Details: %s"
  [failed]="The operation did not succeed."
)
ES=(
  [title]="asistente de instalación"
  [here]="En esta máquina"
  [server]="Servidor Adekio"
  [collector]="Recolector remoto"
  [none]="no instalado"
  [active]="servicio iniciado"
  [inactive]="servicio detenido"
  [broken]="instalación incompleta"
  [question]="¿Qué quiere hacer?"
  [m_install]="Instalar Adekio %s"
  [m_update]="Actualizar a %s"
  [m_update_same]="Actualizar: no disponible, la versión %s ya está instalada"
  [m_update_older]="Actualizar: no disponible, este paquete contiene la versión %s, más antigua que la instalada (%s)"
  [m_modify]="Modificar (puerto, base de datos, recolector…)"
  [m_uninstall]="Desinstalar"
  [m_quit]="Salir"
  [choice]="Su elección"
  [bad_choice]="Opción no válida."
  [unavailable]="Esta opción no está disponible."
  [yes_no]="s/n"
  [yes]="s"
  [no]="n"
  [lic_title]="Licencia"
  [lic_text]="Adekio se usa según su licencia (LICENSE.md, en francés y luego en inglés)."
  [lic_ask]="¿Leer la licencia (l), aceptarla (s) o rechazarla (n)?"
  [lic_refused]="Licencia rechazada: no se ha instalado nada."
  [comp_title]="Componentes"
  [comp_server]="El servidor: consola web, inventario, supervisión (lo más habitual)"
  [comp_collector]="Un recolector remoto, para una red aislada de un servidor Adekio"
  [comp_both]="Los dos"
  [db_title]="Base de datos"
  [db_text]="El servidor guarda el inventario y su configuración en PostgreSQL (recomendado), MariaDB / MySQL o SQL Server, en esta máquina o en otra."
  [db_kind]="Tipo de base de datos"
  [db_pg]="PostgreSQL (recomendado)"
  [db_maria]="MariaDB / MySQL"
  [db_mssql]="Microsoft SQL Server"
  [db_host]="Servidor"
  [db_port]="Puerto"
  [db_name]="Nombre de la base de datos"
  [db_user]="Cuenta"
  [db_pass]="Contraseña"
  [db_pass_gen]="Contraseña (Intro: generar una)"
  [db_pass_keep]="Contraseña (Intro: sin cambios)"
  [db_local_pg]="PostgreSQL está instalado en esta máquina: ¿crear la cuenta %s y la base de datos %s?"
  [db_no_pg]="PostgreSQL no está instalado en esta máquina (sudo apt install postgresql, o dnf install postgresql-server): véase la guía de instalación."
  [db_testing]="Probando la conexión…"
  [db_ok]="Conectado"
  [db_fail]="No se puede conectar: %s"
  [db_retry]="¿Escribir de nuevo (r), continuar de todos modos (c) o salir (q)?"
  [db_err_refused]="ninguna base de datos responde en %s (servicio detenido, otro puerto o cortafuegos)."
  [db_err_auth]="la base de datos rechaza la cuenta o la contraseña."
  [db_err_nodb]="la base de datos \"%s\" no existe en este servidor."
  [db_err_host]="no se encuentra el servidor \"%s\"."
  [db_err_timeout]="%s no responde (tiempo agotado)."
  [db_later]="La base de datos se creará durante la instalación."
  [kept_title]="Instalación anterior"
  [kept_text]="Esta máquina conserva la configuración de una instalación anterior (%s), con la base de datos %s."
  [kept_ask]="¿Usarla tal cual? (No: responder a las preguntas; se modificará)"
  [kept_anyway]="¿Usarla de todos modos? (No: responder a las preguntas)"
  [net_title]="Consola web"
  [net_port]="Puerto HTTP de la consola"
  [net_busy]="El puerto %s ya se usa en esta máquina."
  [net_bad]="Un puerto es un número entre 1 y 65535."
  [net_fw]="¿Abrir el puerto %s en el cortafuegos (%s)?"
  [mail_title]="Servidor de correo"
  [mail_text]="Adekio envía las alertas por correo y avisa a la dirección de la cuenta admin cuando alguien cambia su contraseña desde esta máquina (sudo adekio-admin). El ajuste pasa a la consola (Configuración > Notificaciones) en el primer arranque con la base de datos."
  [mail_admin]="Correo de la cuenta admin (responsable o lista de distribución; Intro: ninguno)"
  [mail_host]="Servidor SMTP (Intro: ninguno)"
  [mail_none]="Sin servidor de correo, nadie recibirá las alertas por correo ni el aviso de una nueva contraseña de admin dada desde esta máquina: solo quedará en el registro de auditoría. Podrá configurarlo más tarde en la consola (Configuración > Notificaciones)."
  [mail_none_ok]="¿Continuar sin servidor de correo?"
  [mail_port]="Puerto"
  [mail_security]="Seguridad"
  [mail_sec_none]="Ninguna"
  [mail_user]="Cuenta (Intro: sin autenticación)"
  [mail_pass]="Contraseña de la cuenta"
  [mail_from]="Remitente (dirección de correo)"
  [mail_bad_host]="Un nombre o una dirección IP, sin puerto (el puerto se pide después)."
  [mail_bad_address]="No es una dirección de correo."
  [mail_test]="¿Enviar un correo de prueba a %s?"
  [mail_sent]="Correo enviado a %s: compruebe que llega."
  [mail_failed]="Error: %s"
  [mail_keep]="¿Conservar este servidor de todos modos? (No: escribirlo de nuevo)"
  [coll_title]="Recolector remoto"
  [coll_text]="En el servidor: Configuración > Recolectores, cree un recolector y copie su dirección y su token."
  [coll_url]="Dirección del servidor (https://…)"
  [coll_token]="Token (adkc_…)"
  [coll_token_keep]="Token (Intro: sin cambios)"
  [coll_ca]="Autoridad de certificación, archivo .pem (Intro: ninguna)"
  [coll_http]="¿Permitir esta dirección http:// sin cifrar (solo laboratorio)?"
  [coll_bad_url]="La dirección debe empezar por https:// (o http://)."
  [coll_bad_token]="El token de un recolector empieza por adkc_."
  [coll_no_ca]="No se encuentra el archivo."
  [sum_title]="Resumen"
  [sum_prog]="Programa"
  [sum_conf]="Configuración"
  [sum_data]="Datos"
  [sum_db]="Base de datos"
  [sum_console]="Consola"
  [sum_mail]="Servidor de correo"
  [sum_mail_none]="ninguno (se configura en la consola)"
  [sum_admin]="Correo de admin"
  [sum_fw]="Cortafuegos"
  [sum_fw_open]="puerto %s abierto (%s)"
  [sum_fw_none]="sin cambios"
  [sum_server_url]="Servidor"
  [sum_token]="Token"
  [sum_go]="¿Iniciar la instalación?"
  [cancelled]="No se ha cambiado nada."
  [s_pgdb]="Cuenta y base de datos PostgreSQL"
  [s_account]="Cuenta del sistema %s"
  [s_binary]="Programa"
  [s_config]="Configuración"
  [s_check]="Comprobación de la configuración"
  [s_units]="Servicios systemd"
  [s_firewall]="Cortafuegos"
  [s_start]="Inicio del servicio"
  [s_wait]="Esperando su respuesta"
  [s_stop]="Quitando: %s"
  [s_restart]="Reinicio del servicio"
  [done_install]="Adekio está instalado e iniciado."
  [done_update]="Adekio está actualizado."
  [done_modify]="Cambio aplicado."
  [done_uninstall]="Adekio está desinstalado."
  [console_at]="Consola"
  [first_login]="Primer acceso"
  [first_login_text]="cuenta admin, contraseña provisional: %s"
  [first_login_note]="Se cambia en el primer inicio de sesión; entonces se borra el archivo %s."
  [https_note]="Sin certificado (HTTPS), las contraseñas y las sesiones viajan sin cifrar: active HTTPS antes de abrir la consola más allá de esta red (guía, sección HTTPS)."
  [logs]="Registro"
  [admin]="Administración"
  [coll_connected]="El recolector está conectado a su servidor."
  [coll_waiting]="El recolector funciona pero aún no ha llegado a su servidor: compruebe la dirección, el token y el cortafuegos (journalctl -u adekio-collector -n 50)."
  [upd_confirm]="El servicio se reinicia (de uno a unos minutos). Se conservan la configuración y los datos; el servidor actualiza el esquema de la base de datos al arrancar."
  [upd_backup]="Consejo: haga antes una copia de seguridad: sudo -u adekio %s backup --config %s"
  [mod_title]="Modificar"
  [mod_port]="Cambiar el puerto de la consola (actual: %s)"
  [mod_db]="Cambiar la base de datos (actual: %s)"
  [mod_coll]="Cambiar la conexión del recolector (servidor: %s)"
  [mod_add_coll]="Añadir un recolector remoto"
  [mod_add_server]="Añadir el servidor"
  [mod_rem_coll]="Quitar el recolector (se conservan la configuración y los datos)"
  [mod_rem_server]="Quitar el servidor (se conservan la configuración y los datos)"
  [mod_back]="Volver"
  [mod_confirm]="¿Aplicar?"
  [un_title]="Desinstalar"
  [un_list]="Se quitará: servicios, programa (%s)."
  [un_db]="La base de datos nunca se toca."
  [un_purge]="¿Borrar también la configuración y los datos (%s)?"
  [un_purge_warn]="Borrado definitivo: configuración, clave secret.key, mediciones, registros. Sin la clave, las credenciales guardadas en la base de datos ya no se pueden descifrar."
  [un_confirm]="¿Desinstalar?"
  [un_kept]="Conservado: %s"
  [log_at]="Detalles: %s"
  [failed]="La operación no ha terminado bien."
)

# t key [args…]: text in the chosen language.
t() {
  local key=$1 text
  shift
  case $ui_lang in
    fr) text=${FR[$key]-$key} ;;
    es) text=${ES[$key]-$key} ;;
    *) text=${EN[$key]-$key} ;;
  esac
  # shellcheck disable=SC2059 # the texts are formats
  printf "$text" "$@"
}

say() { printf '%s\n' "$*" >&3; }

# pad text width: text followed by spaces up to width characters (printf counts bytes).
pad() {
  local n=$(($2 - ${#1}))
  ((n < 1)) && n=1
  printf '%s%*s' "$1" "$n" ''
}

# wrap text: folds a paragraph to the width of the terminal, indented.
wrap() {
  local width
  width=$(tput cols 2>/dev/null || echo 80)
  ((width > 100)) && width=100
  printf '%s\n' "$*" | fold -s -w $((width - 4)) | sed 's/^/  /' >&3
}

title() {
  say ""
  say "  ${BOLD}${BLUE}$1${RESET}"
  say "  ${DIM}$(printf '%*s' "${#1}" '' | sed "s/ /$LINE/g")${RESET}"
}

# ask var "question" [default]: reads an answer (default when empty).
# (Local names start with __: printf -v would otherwise set the local of the same name.)
ask() {
  local __var=$1 __question=$2 __default=${3-} __answer
  if [[ -n $__default ]]; then
    read -r -p "  $__question ${DIM}[$__default]${RESET} : " __answer
  else
    read -r -p "  $__question : " __answer
  fi
  printf -v "$__var" '%s' "${__answer:-$__default}"
}

ask_secret() {
  local __var=$1 __question=$2 __answer
  read -r -s -p "  $__question : " __answer
  echo >&3
  printf -v "$__var" '%s' "$__answer"
}

# confirm "question" default(y|n): true when the answer is yes.
confirm() {
  local question=$1 default=$2 answer hint
  if [[ $default == y ]]; then hint="${BOLD}$(t yes | tr '[:lower:]' '[:upper:]')${RESET}/$(t no)"; else hint="$(t yes)/${BOLD}$(t no | tr '[:lower:]' '[:upper:]')${RESET}"; fi
  while :; do
    read -r -p "  $question [$hint] " answer
    answer=$(printf '%s' "${answer:-$default}" | tr '[:upper:]' '[:lower:]')
    case "$answer" in
      y | yes | o | oui | s | si | sí) return 0 ;;
      n | no | non) return 1 ;;
    esac
  done
}

# Installed components: version, service state, configuration.
declare -A INST_VER INST_ACTIVE INST_PORT INST_DB INST_URL
detect() {
  local comp
  for comp in server collector; do
    use_component "$comp"
    INST_VER[$comp]=""
    INST_ACTIVE[$comp]=""
    INST_PORT[$comp]=""
    INST_DB[$comp]=""
    INST_URL[$comp]=""
    if [[ -x $BIN_DIR/adekio || -f $UNIT_FILE ]]; then
      INST_VER[$comp]=$(program_version "$BIN_DIR/adekio")
      [[ -n ${INST_VER[$comp]} ]] || INST_VER[$comp]="?"
      systemctl is-active --quiet "$SERVICE" && INST_ACTIVE[$comp]=1
      if [[ -f $CONF_FILE ]]; then
        INST_PORT[$comp]=$(config_get "$CONF_FILE" server.address | sed -n 's/.*:\([0-9]*\)$/\1/p')
        INST_DB[$comp]=$(config_get "$CONF_FILE" database.url)
        INST_URL[$comp]=$(config_get "$CONF_FILE" collector.server_url)
      fi
    fi
  done
}

installed() { [[ -n ${INST_VER[$1]} ]]; }

config_get() {
  "$binary" config get --file "$1" "$2" 2>/dev/null || true
}

# redact url: the address of the database without its password.
redact() {
  printf '%s' "$1" | sed -E 's#(://[^:/@]*:)[^@]*@#\1*****@#'
}

# urlencode text: percent-encodes a user or a password for the address of the database.
urlencode() {
  local LC_ALL=C s=$1 i c out=""
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case "$c" in
      [a-zA-Z0-9.~_-]) out+=$c ;;
      *) out+=$(printf '%%%02X' "'$c") ;;
    esac
  done
  printf '%s' "$out"
}

# ---- Running the steps -------------------------------------------------------------------------
SPIN_PID=""
trap '[[ -n $SPIN_PID ]] && kill "$SPIN_PID" 2>/dev/null; tput cnorm 2>/dev/null >&3 || true' EXIT
LOG=/var/log/adekio-install.log
touch "$LOG" && chmod 0600 "$LOG"
echo "==== $(date '+%Y-%m-%d %H:%M:%S') guided installation" >>"$LOG"
STEP_N=0
STEP_TOTAL=0

spinner() {
  # shellcheck disable=SC1003 # a backslash, not an escape
  local chars='|/-\' i=0
  tput civis 2>/dev/null >&3 || true
  [[ $OK == ✓ ]] && chars='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  while :; do
    printf '\b%s' "${chars:i++%${#chars}:1}" >&3
    sleep 0.15
  done
}

# run label function: runs a step, its output in the log, with a line on the screen.
run() {
  local label=$1 status
  shift
  STEP_N=$((STEP_N + 1))
  printf '  %s[%*d/%d]%s %s  ' "$DIM" "${#STEP_TOTAL}" "$STEP_N" "$STEP_TOTAL" "$RESET" "$(pad "$label" 44)" >&3
  echo "---- $label" >>"$LOG"
  spinner &
  SPIN_PID=$!
  # Not in a condition (if, ||): bash would then ignore set -e, and a step would go on after a failure.
  set +e
  (
    set -e
    IN_STEP=1
    "$@"
  ) >>"$LOG" 2>&1
  status=$?
  set -e
  kill "$SPIN_PID" 2>/dev/null
  wait "$SPIN_PID" 2>/dev/null || true
  SPIN_PID=""
  tput cnorm 2>/dev/null >&3 || true
  if ((status == 0)); then
    printf '\b%s%s%s\n' "$GREEN" "$OK" "$RESET" >&3
    return 0
  fi
  printf '\b%s%s%s\n' "$RED" "$KO" "$RESET" >&3
  say ""
  grep -E '^error: ' "$LOG" | tail -n 1 | sed "s/^error: /  ${RED}/;s/\$/${RESET}/" >&3 || true
  tail -n 8 "$LOG" | grep -v '^error: ' | sed "s/^/  ${DIM}│${RESET} /" >&3
  say "  $(t log_at "$LOG")"
  say ""
  say "  ${RED}$(t failed)${RESET}"
  exit 1
}

# Steps in a subshell keep their variables: those the end of the run needs are read again.
install_component() {
  local comp=$1
  use_component "$comp"
  run "$(t s_account "$SERVICE_USER")" step_account
  run "$(t s_binary)" step_binary
  run "$(t s_config)" step_config
  run "$(t s_check)" step_check
  run "$(t s_units)" step_units
  if [[ $comp == server && $open_firewall == true ]]; then
    run "$(t s_firewall)" step_firewall
  fi
  run "$(t s_start)" step_start_and_wait
}

# One step: the start and the wait (a subshell cannot pass STARTED to the next one).
step_start_and_wait() {
  step_start
  step_wait
}

local_pg() {
  command -v psql >/dev/null && runuser -u postgres -- psql -tAc 'select 1' >/dev/null 2>&1
}

# step_pgdb: creates the account and the database in the PostgreSQL of this machine.
step_pgdb() {
  local exists sql msg
  exists=$(runuser -u postgres -- psql -tAc "select 1 from pg_roles where rolname = '$db_user'")
  local pass_sql=${db_pass//\'/\'\'}
  if [[ $exists == 1 ]]; then
    sql="ALTER ROLE \"$db_user\" LOGIN PASSWORD '$pass_sql'"
    msg="Role $db_user exists: password set"
  else
    sql="CREATE ROLE \"$db_user\" LOGIN PASSWORD '$pass_sql'"
    msg="Created role $db_user"
  fi
  # Through the standard input: an argument is readable by every account of the machine (ps).
  runuser -u postgres -- psql -q -v ON_ERROR_STOP=1 <<<"$sql"
  echo "$msg"
  exists=$(runuser -u postgres -- psql -tAc "select 1 from pg_database where datname = '$db_name'")
  if [[ $exists != 1 ]]; then
    runuser -u postgres -- psql -q -c "CREATE DATABASE \"$db_name\" OWNER \"$db_user\""
    echo "Created database $db_name"
  fi
}

# test_db url: tests an address with the program of the package; prints the reason on failure.
test_db() {
  local out
  if out=$(cd / && ADEKIO_DATABASE_URL=$1 ADEKIO_DATABASE_CONNECT_TIMEOUT=8s "$binary" check --db 2>&1); then
    return 0
  fi
  out=$(printf '%s\n' "$out" | sed -n 's/.*FAILED: //p;s/^database    : //p' | tail -n 1)
  out=${out##*attempts: }
  case "$out" in
    *refused*) out=$(t db_err_refused "$db_host:$db_port") ;;
    *"password authentication failed"* | *"Login failed"* | *"Access denied"*) out=$(t db_err_auth) ;;
    *"does not exist"* | *"Cannot open database"* | *"Unknown database"*) out=$(t db_err_nodb "$db_name") ;;
    *"no such host"* | *"lookup "*) out=$(t db_err_host "$db_host") ;;
    *timeout* | *"deadline exceeded"*) out=$(t db_err_timeout "$db_host:$db_port") ;;
  esac
  printf '%s' "${out:-?}"
  return 1
}

port_busy() {
  command -v ss >/dev/null || return 1
  [[ -n $(ss -Hltn "sport = :$1" 2>/dev/null) ]]
}

firewall_name() {
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    echo ufw
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    echo firewalld
  fi
}

# ---- Questions ---------------------------------------------------------------------------------

# ask_database [keep]: the address of the database, built from questions, tested. With keep, an
# empty password keeps the current one.
ask_database() {
  local keep=${1-} current_pass="" kind_n default_port answer msg
  title "$(t db_title)"
  wrap "$(t db_text)"
  say ""
  db_kind=postgres db_host=localhost db_port="" db_name=adekio db_user=adekio db_pass="" create_pg=false db_query=""
  if [[ -n $keep && -n ${INST_DB[server]} ]]; then
    # Fields of the current address.
    local re='^([a-z]+)://([^:@/]*):?([^@]*)@([^:/?]+):?([0-9]*)/?([^?]*)\??(.*)$'
    if [[ ${INST_DB[server]} =~ $re ]]; then
      db_kind=${BASH_REMATCH[1]} db_user=${BASH_REMATCH[2]} current_pass=${BASH_REMATCH[3]}
      db_host=${BASH_REMATCH[4]} db_port=${BASH_REMATCH[5]} db_name=${BASH_REMATCH[6]} db_query=${BASH_REMATCH[7]}
      if [[ $db_kind == sqlserver ]]; then
        db_name=$(printf '%s' "$db_query" | sed -n 's/.*database=\([^&]*\).*/\1/p')
        db_query=$(printf '%s' "$db_query" | sed -E 's/(^|&)database=[^&]*//;s/^&//')
      fi
      [[ $db_kind == postgresql ]] && db_kind=postgres
      [[ $db_kind == mysql ]] && db_kind=mariadb
    fi
  fi
  case "$db_kind" in mariadb) kind_n=2 ;; sqlserver) kind_n=3 ;; *) kind_n=1 ;; esac
  while :; do
    say "    1  $(t db_pg)"
    say "    2  $(t db_maria)"
    say "    3  $(t db_mssql)"
    ask answer "$(t db_kind)" "$kind_n"
    case "$answer" in
      1) db_kind=postgres default_port=5432 ;;
      2) db_kind=mariadb default_port=3306 ;;
      3) db_kind=sqlserver default_port=1433 ;;
      *) say "  ${RED}$(t bad_choice)${RESET}"; continue ;;
    esac
    ask db_host "$(t db_host)" "$db_host"
    ask db_port "$(t db_port)" "${db_port:-$default_port}"
    ask db_name "$(t db_name)" "$db_name"
    ask db_user "$(t db_user)" "$db_user"
    create_pg=false
    if [[ $db_kind == postgres && ($db_host == localhost || $db_host == 127.0.0.1 || $db_host == ::1) && -z $keep ]]; then
      if local_pg; then
        if confirm "$(t db_local_pg "$db_user" "$db_name")" y; then
          create_pg=true
          create_pg_any=true
        fi
      elif ! command -v psql >/dev/null; then
        wrap "${YELLOW}$(t db_no_pg)${RESET}"
      fi
    fi
    if $create_pg; then
      ask_secret db_pass "$(t db_pass_gen)"
      # 300 random bytes give about 70 letters and digits (cut reads them all: no broken pipe).
      [[ -n $db_pass ]] || db_pass=$(head -c 300 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-24)
    elif [[ -n $keep ]]; then
      ask_secret db_pass "$(t db_pass_keep)"
      if [[ -z $db_pass ]]; then
        # Kept as it is written (already encoded) in the address.
        db_pass_raw=$current_pass
      fi
    else
      ask_secret db_pass "$(t db_pass)"
    fi
    database_url=$(db_url)
    if $create_pg; then
      say "  ${DIM}$(t db_later)${RESET}"
      return 0
    fi
    printf '  %s ' "$(t db_testing)" >&3
    if msg=$(test_db "$database_url"); then
      say "${GREEN}$OK $(t db_ok)${RESET}"
      return 0
    fi
    say "${RED}$KO${RESET}"
    wrap "${RED}$(t db_fail "$msg")${RESET}"
    while :; do
      ask answer "$(t db_retry)" r
      case "$answer" in
        r | R) say ""; break ;;
        c | C) return 0 ;;
        q | Q) say "  $(t cancelled)"; exit 0 ;;
      esac
    done
  done
}

db_pass_raw=""
db_query=""
create_pg=false
reuse_conf=false
kept_url=""
# db_url: the address of the database from the answers (user and password percent-encoded).
db_url() {
  local pass host=$db_host q=""
  if [[ -n $db_pass_raw && -z $db_pass ]]; then pass=$db_pass_raw; else pass=$(urlencode "$db_pass"); fi
  [[ $host == *:* && $host != \[* ]] && host="[$host]"
  case "$db_kind" in
    sqlserver)
      [[ -n $db_query ]] && q="&$db_query"
      printf 'sqlserver://%s:%s@%s:%s?database=%s%s' "$(urlencode "$db_user")" "$pass" "$host" "$db_port" "$db_name" "$q"
      ;;
    mariadb)
      [[ -n $db_query ]] && q="?$db_query"
      printf 'mariadb://%s:%s@%s:%s/%s%s' "$(urlencode "$db_user")" "$pass" "$host" "$db_port" "$db_name" "$q"
      ;;
    *)
      if [[ -n $db_query ]]; then
        q="?$db_query"
      elif [[ $db_host == localhost || $db_host == 127.0.0.1 || $db_host == ::1 ]]; then
        q="?sslmode=disable"
      fi
      printf 'postgres://%s:%s@%s:%s/%s%s' "$(urlencode "$db_user")" "$pass" "$host" "$db_port" "$db_name" "$q"
      ;;
  esac
}

# use_kept: a server configuration left by an uninstallation is used again as it is, if the
# administrator wants it and its database answers; true when no question is left to ask. Otherwise
# the answers are written into it (update_config).
use_kept() {
  local url msg fw
  use_component server
  reuse_conf=false
  [[ -f $CONF_FILE ]] || return 1
  url=$(config_get "$CONF_FILE" database.url)
  [[ -n $url ]] || return 1
  title "$(t kept_title)"
  wrap "$(t kept_text "$CONF_FILE" "$(redact "$url")")"
  confirm "$(t kept_ask)" y || return 1
  printf '  %s ' "$(t db_testing)" >&3
  if msg=$(test_db "$url"); then
    say "${GREEN}$OK $(t db_ok)${RESET}"
  else
    say "${RED}$KO${RESET}"
    wrap "${RED}$(t db_fail "$msg")${RESET}"
    confirm "$(t kept_anyway)" n || return 1
  fi
  reuse_conf=true
  create_pg=false
  database_url=""
  kept_url=$url
  port=$(config_get "$CONF_FILE" server.address | sed -n 's/.*:\([0-9]*\)$/\1/p')
  port=${port:-8080}
  open_firewall=false
  fw=$(firewall_name)
  if [[ -n $fw ]] && confirm "$(t net_fw "$port" "$fw")" y; then
    open_firewall=true
  fi
}

# ask_port [current]: the port of the console, free on this machine.
ask_port() {
  local current=${1-} answer fw
  title "$(t net_title)"
  while :; do
    ask answer "$(t net_port)" "${current:-8080}"
    if [[ ! $answer =~ ^[0-9]+$ ]] || ((answer < 1 || answer > 65535)); then
      say "  ${RED}$(t net_bad)${RESET}"
      continue
    fi
    if [[ $answer != "$current" ]] && port_busy "$answer"; then
      say "  ${RED}$(t net_busy "$answer")${RESET}"
      continue
    fi
    break
  done
  port=$answer
  port_given=true
  open_firewall=false
  fw=$(firewall_name)
  if [[ -n $fw ]] && confirm "$(t net_fw "$port" "$fw")" y; then
    open_firewall=true
  fi
}

# is_address text: true for a plain e-mail address.
is_address() {
  [[ $1 =~ ^[^[:space:]\<\>@]+@[^[:space:]\<\>@]+$ ]]
}

# ask_mail: the address of admin and the mail server of a new server, exported for step_config
# (mail_config). Leaving the server empty is confirmed: nobody would be warned by e-mail.
ask_mail() {
  local answer host="" smtp_port=25 security=starttls user="" pass="" from="" admin=""
  title "$(t mail_title)"
  wrap "$(t mail_text)"
  while :; do
    ask admin "$(t mail_admin)" ""
    [[ -z $admin ]] || is_address "$admin" && break
    say "  ${RED}$(t mail_bad_address)${RESET}"
  done
  while :; do
    ask host "$(t mail_host)" ""
    if [[ -z $host ]]; then
      wrap "${YELLOW}$(t mail_none)${RESET}"
      confirm "$(t mail_none_ok)" n && break
      continue
    fi
    if [[ $host =~ [[:space:]/:] ]]; then
      say "  ${RED}$(t mail_bad_host)${RESET}"
      continue
    fi
    while :; do
      ask smtp_port "$(t mail_port)" "$smtp_port"
      [[ $smtp_port =~ ^[0-9]+$ ]] && ((smtp_port >= 1 && smtp_port <= 65535)) && break
      say "  ${RED}$(t net_bad)${RESET}"
    done
    say "    1  STARTTLS"
    say "    2  TLS"
    say "    3  $(t mail_sec_none)"
    while :; do
      ask answer "$(t mail_security)" 1
      case "$answer" in
        1) security=starttls ;;
        2) security=tls ;;
        3) security=none ;;
        *) say "  ${RED}$(t bad_choice)${RESET}"; continue ;;
      esac
      break
    done
    ask user "$(t mail_user)" ""
    pass=""
    [[ -n $user ]] && ask_secret pass "$(t mail_pass)"
    while :; do
      ask from "$(t mail_from)" "$from"
      is_address "$from" && break
      say "  ${RED}$(t mail_bad_address)${RESET}"
    done
    export ADEKIO_NOTIFICATIONS_LANGUAGE=$ui_lang ADEKIO_NOTIFICATIONS_SMTP_HOST=$host ADEKIO_NOTIFICATIONS_SMTP_PORT=$smtp_port \
      ADEKIO_NOTIFICATIONS_SMTP_SECURITY=$security ADEKIO_NOTIFICATIONS_SMTP_USERNAME=$user \
      ADEKIO_NOTIFICATIONS_SMTP_PASSWORD=$pass ADEKIO_NOTIFICATIONS_SMTP_FROM=$from
    [[ -z $admin ]] && break
    confirm "$(t mail_test "$admin")" y || break
    if answer=$(cd / && "$binary" mail test --to "$admin" 2>&1); then
      say "  ${GREEN}$OK${RESET} $(t mail_sent "$admin")"
      break
    fi
    say "  ${RED}$(t mail_failed "${answer#error: }")${RESET}"
    confirm "$(t mail_keep)" n && break
  done
  [[ -n $host ]] || unset ADEKIO_NOTIFICATIONS_SMTP_HOST
  [[ -n $admin ]] && export ADEKIO_SECURITY_INITIAL_ADMIN_EMAIL=$admin
  mail_host=$host mail_from=$from mail_admin=$admin
  return 0
}

# ask_collector [keep]: address, token and authority of the server of a collector.
ask_collector() {
  local keep=${1-} answer
  title "$(t coll_title)"
  wrap "$(t coll_text)"
  say ""
  while :; do
    ask server_url "$(t coll_url)" "${INST_URL[collector]:-}"
    server_url=${server_url%/}
    case "$server_url" in
      https://?*) allow_http=false; break ;;
      http://?*)
        if confirm "$(t coll_http)" n; then allow_http=true; break; fi
        ;;
      *) say "  ${RED}$(t coll_bad_url)${RESET}" ;;
    esac
  done
  while :; do
    if [[ -n $keep ]]; then
      ask_secret token "$(t coll_token_keep)"
      [[ -z $token ]] && break
    else
      ask_secret token "$(t coll_token)"
    fi
    [[ $token == adkc_* ]] && break
    say "  ${RED}$(t coll_bad_token)${RESET}"
  done
  while :; do
    ask ca_file "$(t coll_ca)" ""
    [[ -z $ca_file || -f $ca_file ]] && break
    say "  ${RED}$(t coll_no_ca)${RESET}"
  done
}

ask_license() {
  local lic=$SCRIPT_DIR/LICENSE.md answer
  [[ -f $lic ]] || lic=$SCRIPT_DIR/../public/LICENSE.md
  [[ -f $lic ]] || return 0
  title "$(t lic_title)"
  wrap "$(t lic_text)"
  while :; do
    ask answer "$(t lic_ask)" ""
    case "$(printf '%s' "$answer" | tr '[:upper:]' '[:lower:]')" in
      l) ${PAGER:-less} "$lic" 2>/dev/null || more "$lic" ;;
      o | oui | y | yes | s | si | sí) return 0 ;;
      n | non | no) say "  $(t lic_refused)"; exit 0 ;;
    esac
  done
}

# kv label value: a line of a summary.
kv() {
  printf '    %s%s%s %s\n' "$DIM" "$(pad "$1" 20)" "$RESET" "$2" >&3
}

# finish_server: address of the console and first sign-in.
finish_server() {
  use_component server
  local p url
  p=$(config_get "$CONF_FILE" server.address | sed -n 's/.*:\([0-9]*\)$/\1/p')
  say ""
  url=$(console_url "$binary" "${p:-$port}")
  kv "$(t console_at)" "${BOLD}$url${RESET}"
  if [[ -f $DATA_DIR/initial-admin-password.txt ]]; then
    kv "$(t first_login)" "$(t first_login_text "${BOLD}$(head -n 1 "$DATA_DIR/initial-admin-password.txt")${RESET}")"
    kv "" "${DIM}$(t first_login_note "$DATA_DIR/initial-admin-password.txt")${RESET}"
  fi
  kv "$(t logs)" "journalctl -u adekio -f"
  kv "$(t admin)" "sudo adekio-admin"
  [[ $url == https:* ]] && return 0
  say ""
  wrap "${DIM}$(t https_note)${RESET}"
}

finish_collector() {
  use_component collector
  say ""
  if journalctl -u adekio-collector --since "-3min" --no-pager -q 2>/dev/null | grep -q "connected to the server"; then
    say "  ${GREEN}$OK${RESET} $(t coll_connected)"
  else
    wrap "${YELLOW}$(t coll_waiting)${RESET}"
  fi
}

# ---- Actions -------------------------------------------------------------------------------------

do_guided_install() {
  local answer comps=() c
  ask_license
  title "$(t comp_title)"
  say "    1  $(t comp_server)"
  say "    2  $(t comp_collector)"
  say "    3  $(t comp_both)"
  while :; do
    ask answer "$(t choice)" 1
    case "$answer" in
      1) comps=(server) ;;
      2) comps=(collector) ;;
      3) comps=(server collector) ;;
      *) say "  ${RED}$(t bad_choice)${RESET}"; continue ;;
    esac
    break
  done
  for c in "${comps[@]}"; do
    if [[ $c == server ]]; then
      if ! use_kept; then
        ask_database
        ask_port
        ask_mail
      fi
    else
      ask_collector
    fi
  done

  title "$(t sum_title)"
  for c in "${comps[@]}"; do
    use_component "$c"
    say "  ${BOLD}$(t "$c") $NEW_VERSION${RESET}"
    kv "$(t sum_prog)" "$BIN_DIR/adekio"
    kv "$(t sum_conf)" "$CONF_FILE"
    kv "$(t sum_data)" "$DATA_DIR"
    if [[ $c == server ]]; then
      kv "$(t sum_db)" "$(redact "${database_url:-$kept_url}")"
      kv "$(t sum_console)" "$(console_url "$binary" "$port")"
      if $reuse_conf; then :; elif [[ -n $mail_host ]]; then kv "$(t sum_mail)" "$mail_host ($mail_from)"; else kv "$(t sum_mail)" "$(t sum_mail_none)"; fi
      [[ -n $mail_admin ]] && kv "$(t sum_admin)" "$mail_admin"
      if $open_firewall; then kv "$(t sum_fw)" "$(t sum_fw_open "$port" "$(firewall_name)")"; else kv "$(t sum_fw)" "$(t sum_fw_none)"; fi
    else
      kv "$(t sum_server_url)" "$server_url"
      kv "$(t sum_token)" "${token:0:9}…${token: -4}"
    fi
  done
  say ""
  confirm "$(t sum_go)" y || { say "  $(t cancelled)"; exit 0; }
  say ""

  STEP_TOTAL=0
  for c in "${comps[@]}"; do
    STEP_TOTAL=$((STEP_TOTAL + 6))
    [[ $c == server ]] && $open_firewall && STEP_TOTAL=$((STEP_TOTAL + 1))
  done
  $create_pg_any && STEP_TOTAL=$((STEP_TOTAL + 1))
  if $create_pg_any; then
    run "$(t s_pgdb)" step_pgdb
  fi
  for c in "${comps[@]}"; do
    install_component "$c"
  done
  say ""
  say "  ${GREEN}${BOLD}$OK $(t done_install)${RESET}"
  for c in "${comps[@]}"; do
    if [[ $c == server ]]; then finish_server; else finish_collector; fi
  done
  say ""
}

do_guided_update() {
  local c comps=()
  for c in server collector; do
    if installed "$c" && [[ $(compare_versions "$NEW_VERSION" "${INST_VER[$c]}") == 1 || ${INST_VER[$c]} == "?" ]]; then
      comps+=("$c")
    fi
  done
  title "$(t m_update "$NEW_VERSION")"
  for c in "${comps[@]}"; do
    kv "$(t "$c")" "${INST_VER[$c]} $TO ${BOLD}$NEW_VERSION${RESET}"
  done
  say ""
  wrap "$(t upd_confirm)"
  if installed server; then
    use_component server
    wrap "${DIM}$(t upd_backup "$BIN_DIR/adekio" "$CONF_FILE")${RESET}"
  fi
  say ""
  confirm "$(t mod_confirm)" y || { say "  $(t cancelled)"; exit 0; }
  say ""
  STEP_TOTAL=$((${#comps[@]} * 6))
  token="" server_url=""
  for c in "${comps[@]}"; do
    install_component "$c"
  done
  say ""
  say "  ${GREEN}${BOLD}$OK $(t done_update)${RESET}"
  for c in "${comps[@]}"; do
    if [[ $c == server ]]; then finish_server; else finish_collector; fi
  done
  say ""
}

# restart_component comp: checks the changed configuration and restarts the service (2 steps).
restart_component() {
  use_component "$1"
  run "$(t s_check)" step_check
  run "$(t s_restart)" step_start_and_wait
}

# Sets modify_back when nothing was changed (back to the menu).
do_guided_modify() {
  local answer options=() actions=() i after=""
  title "$(t mod_title)"
  if installed server; then
    options+=("$(t mod_port "${INST_PORT[server]:-?}")") actions+=(port)
    options+=("$(t mod_db "$(redact "${INST_DB[server]}")")") actions+=(db)
  fi
  if installed collector; then
    options+=("$(t mod_coll "${INST_URL[collector]:-?}")") actions+=(coll)
  fi
  installed collector || { options+=("$(t mod_add_coll)"); actions+=(add_coll); }
  installed server || { options+=("$(t mod_add_server)"); actions+=(add_server); }
  if installed server && installed collector; then
    options+=("$(t mod_rem_coll)") actions+=(rem_coll)
    options+=("$(t mod_rem_server)") actions+=(rem_server)
  fi
  for i in "${!options[@]}"; do
    say "    $((i + 1))  ${options[i]}"
  done
  say "    0  $(t mod_back)"
  while :; do
    ask answer "$(t choice)" ""
    [[ $answer == 0 ]] && { modify_back=true; return 0; }
    if [[ $answer =~ ^[0-9]+$ ]] && ((answer >= 1 && answer <= ${#options[@]})); then
      break
    fi
    say "  ${RED}$(t bad_choice)${RESET}"
  done
  case "${actions[answer - 1]}" in
    port)
      ask_port "${INST_PORT[server]}"
      confirm "$(t mod_confirm)" y || { modify_back=true; return 0; }
      use_component server
      set_config "$binary" "server.address=:$port"
      say ""
      STEP_N=0 STEP_TOTAL=2
      $open_firewall && STEP_TOTAL=3
      $open_firewall && run "$(t s_firewall)" step_firewall
      restart_component server
      ;;
    db)
      ask_database keep
      confirm "$(t mod_confirm)" y || { modify_back=true; return 0; }
      use_component server
      say ""
      STEP_N=0 STEP_TOTAL=2
      set_config "$binary" "database.url=$database_url"
      restart_component server
      ;;
    coll)
      ask_collector keep
      confirm "$(t mod_confirm)" y || { modify_back=true; return 0; }
      use_component collector
      local sets=("collector.server_url=$server_url")
      [[ -n $token ]] && sets+=("collector.token=$token")
      if [[ -n $ca_file ]]; then
        install -m 0640 -o root -g "$SERVICE_USER" "$ca_file" "$CONF_DIR/ca.pem"
        sets+=("collector.ca_file=$CONF_DIR/ca.pem")
      fi
      set_config "$binary" "${sets[@]}"
      "$binary" config set --file "$CONF_FILE" "collector.allow_http=$allow_http"
      say ""
      STEP_N=0 STEP_TOTAL=2
      restart_component collector
      after=collector
      ;;
    add_coll)
      ask_collector
      confirm "$(t mod_confirm)" y || { modify_back=true; return 0; }
      say ""
      STEP_TOTAL=6 STEP_N=0
      install_component collector
      after=collector
      ;;
    add_server)
      if ! use_kept; then
        ask_database
        ask_port
        ask_mail
      fi
      confirm "$(t mod_confirm)" y || { modify_back=true; return 0; }
      say ""
      STEP_TOTAL=6 STEP_N=0
      $open_firewall && STEP_TOTAL=7
      if $create_pg_any; then STEP_TOTAL=$((STEP_TOTAL + 1)); run "$(t s_pgdb)" step_pgdb; fi
      install_component server
      after=server
      ;;
    rem_coll | rem_server)
      local comp=collector
      [[ ${actions[answer - 1]} == rem_server ]] && comp=server
      confirm "$(t mod_confirm)" n || { modify_back=true; return 0; }
      use_component "$comp"
      purge=false
      say ""
      STEP_TOTAL=1 STEP_N=0
      run "$(t s_stop "$(t "$comp")")" do_uninstall
      ;;
  esac
  say ""
  say "  ${GREEN}${BOLD}$OK $(t done_modify)${RESET}"
  [[ ${actions[answer - 1]} == port || ${actions[answer - 1]} == db ]] && after=server
  case "$after" in
    server) finish_server ;;
    collector) finish_collector ;;
  esac
  say ""
  return 0
}

do_guided_uninstall() {
  local c dirs=()
  title "$(t un_title)"
  for c in server collector; do
    installed "$c" || continue
    use_component "$c"
    say "  ${BOLD}$(t "$c") ${INST_VER[$c]}${RESET}"
    wrap "$(t un_list "$INSTALL_DIR")"
    dirs+=("$CONF_DIR" "$DATA_DIR")
  done
  wrap "${DIM}$(t un_db)${RESET}"
  say ""
  purge=false
  if confirm "$(t un_purge "${dirs[*]}")" n; then
    wrap "${RED}$(t un_purge_warn)${RESET}"
    purge=true
  fi
  confirm "$(t un_confirm)" n || { say "  $(t cancelled)"; exit 0; }
  say ""
  STEP_TOTAL=0
  for c in server collector; do installed "$c" && STEP_TOTAL=$((STEP_TOTAL + 1)); done
  for c in server collector; do
    installed "$c" || continue
    use_component "$c"
    run "$(t s_stop "$(t "$c")")" do_uninstall
  done
  say ""
  say "  ${GREEN}${BOLD}$OK $(t done_uninstall)${RESET}"
  $purge || wrap "${DIM}$(t un_kept "${dirs[*]}")${RESET}"
  say ""
}

# ---- Menu --------------------------------------------------------------------------------------
find_binary
NEW_VERSION=$(program_version "$binary")
NEW_VERSION=${NEW_VERSION:-dev}
create_pg_any=false
detect

say ""
say "  ${BOLD}${BLUE}Adekio $NEW_VERSION${RESET} ${DIM}$LINE $(t title)${RESET}"

main_menu() {
  local answer c state options=() actions=() best="" cmp i same="" older=""
  title "$(t here)"
  for c in server collector; do
    if installed "$c"; then
      state=$(t inactive)
      [[ -n ${INST_ACTIVE[$c]} ]] && state=$(t active)
      [[ ${INST_VER[$c]} == "?" ]] && state=$(t broken)
      local extra=""
      if [[ $c == server && -n ${INST_PORT[$c]} ]]; then
        use_component server
        extra=" $DOT $(console_url "$binary" "${INST_PORT[$c]}")"
      fi
      [[ $c == collector && -n ${INST_URL[$c]} ]] && extra=" $DOT ${INST_URL[$c]}"
      printf '    %s %s %s %s%s\n' "$(pad "$(t "$c")" 20)" "${BOLD}${INST_VER[$c]}${RESET}" "$DOT" "$state" "$extra" >&3
    else
      printf '    %s %s\n' "$(pad "$(t "$c")" 20)" "${DIM}$(t none)${RESET}" >&3
    fi
  done
  title "$(t question)"
  if ! installed server && ! installed collector; then
    options+=("$(t m_install "$NEW_VERSION")") actions+=(install)
  else
    # Update: available when the package carries a newer version than an installed component.
    for c in server collector; do
      installed "$c" || continue
      cmp=$(compare_versions "$NEW_VERSION" "${INST_VER[$c]}")
      [[ ${INST_VER[$c]} == "?" || $NEW_VERSION == dev ]] && cmp=1
      if [[ -z $best || $cmp -gt $best ]]; then best=$cmp; fi
      if [[ $cmp == 0 ]]; then same=${INST_VER[$c]}; fi
      if [[ $cmp == -1 ]]; then older=${INST_VER[$c]}; fi
    done
    if [[ $best == 1 ]]; then
      options+=("$(t m_update "$NEW_VERSION")") actions+=(update)
    elif [[ -n $older ]]; then
      options+=("$(t m_update_older "$NEW_VERSION" "$older")") actions+=(-)
    else
      options+=("$(t m_update_same "${same:-$NEW_VERSION}")") actions+=(-)
    fi
    options+=("$(t m_modify)") actions+=(modify)
    options+=("$(t m_uninstall)") actions+=(uninstall)
  fi
  # The numbers stay the same; an action that is not available is greyed and refused.
  local n default=""
  for i in "${!options[@]}"; do
    n=$((i + 1))
    CHOICES[$n]=${actions[i]}
    if [[ ${actions[i]} == - ]]; then
      say "    ${DIM}$n  ${options[i]}${RESET}"
    else
      [[ -z $default ]] && default=$n
      say "    $n  ${options[i]}"
    fi
  done
  say "    0  $(t m_quit)"
  say ""
  while :; do
    ask answer "$(t choice)" "$default"
    [[ $answer == 0 ]] && { say "  $(t cancelled)"; exit 0; }
    if [[ $answer =~ ^[0-9]+$ ]] && ((answer >= 1 && answer <= ${#options[@]})); then
      ACTION=${CHOICES[$answer]}
      [[ $ACTION != - ]] && return
      say "  ${RED}$(t unavailable)${RESET}"
      continue
    fi
    say "  ${RED}$(t bad_choice)${RESET}"
  done
}

declare -A CHOICES
while :; do
  ACTION=""
  main_menu
  case "$ACTION" in
    install) do_guided_install; break ;;
    update) do_guided_update; break ;;
    uninstall) do_guided_uninstall; break ;;
    modify)
      # Not "if do_guided_modify": see run.
      modify_back=false
      do_guided_modify
      $modify_back || break
      detect
      ;;
  esac
done
