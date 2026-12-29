#!/usr/bin/env bash
# After an update of the panel in place: the helper runs this once the new version answers, from the installer files of that
# version (/usr/local/lib/phpanel/installer). It writes the files the installer makes for the web applications and the maintenance
# jobs, so an updated server ends with the same configuration as a new installation of the release. Every part can run again.
# The web server's configuration is checked before it is loaded; when the check fails, the earlier files are put back.
# Exit status: 0 done, 1 not applied (the earlier files are in place again).
#   after-update.sh               apply now
#   after-update.sh --if-changed  apply only when the installer files changed since the last run (the helper asks this regularly,
#                                 because an update made by an earlier release of the helper refreshes the files without running this)
#                                 A run that failed for the present files is tried again only when PHPANEL_AFTER_UPDATE_RETRY=1
#                                 (the helper sets it at its first check after a start, then every few hours)
#   after-update.sh --mark        note the present files as applied (a new installation writes everything itself)
set -Eeuo pipefail
INSTALLER_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$INSTALLER_DIR"
MARK=${PHPANEL_AFTER_UPDATE_MARK:-/var/lib/phpanel/after-update.sum}
files_sum() { cat lib/*.sh steps/*.sh | sha256sum | cut -d' ' -f1; }
exec 9>"${PHPANEL_AFTER_UPDATE_LOCK:-/run/phpanel-after-update.lock}"
flock 9
SUM=$(files_sum)
case ${1:-} in
  --mark) install -d -m 755 /var/lib/phpanel; printf '%s\n' "$SUM" >"$MARK"; exit 0 ;;
  --if-changed)
    if [[ -f $MARK && $(head -c 64 "$MARK") == "$SUM" ]]; then
      # these files ran already; a run that failed is tried again only when the helper asks for it
      [[ $(cat "$MARK") == "$SUM failed" && ${PHPANEL_AFTER_UPDATE_RETRY:-} == 1 ]] || exit 0
    fi ;;
  '') ;;
  *) echo "usage: after-update.sh [--if-changed|--mark]" >&2; exit 2 ;;
esac
. lib/common.sh
PHPANEL_LOG_FILE=${PHPANEL_LOG_FILE_AFTER:-/var/log/phpanel-install.log}
PHPANEL_REPORT_FILE=$(mktemp)
CURRENT_STEP=after-update
DRY_RUN=0
facts_load
for f in steps/[0-9][0-9]-*.sh; do . "$f"; done
PHP_INSTALLED=$(for f in /usr/sbin/php-fpm[0-9]*; do [ -x "$f" ] && echo "${f##*php-fpm}"; done | sort -V | tr '\n' ' ' | sed 's/ $//' || true)

PMA=/opt/phpanel/dbadmin/phpmyadmin
KEEP=(/opt/phpanel/caddy/00-snippets.caddy /opt/phpanel/caddy/00-webmail.caddy /opt/phpanel/caddy/10-hostname.caddy /opt/phpanel/caddy/15-phpmyadmin-ip.caddy "$PMA/ph-signon.php" "$PMA/config.inc.php")
SAVED=$(mktemp -d)
trap 'rm -rf "$SAVED" "$PHPANEL_REPORT_FILE"' EXIT

save_files() {
  local i
  for i in "${!KEEP[@]}"; do
    if [[ -f ${KEEP[$i]} ]]; then cp -a "${KEEP[$i]}" "$SAVED/$i"; fi
  done
}

restore_files() {
  local i
  for i in "${!KEEP[@]}"; do
    if [[ -f $SAVED/$i ]]; then cp -a "$SAVED/$i" "${KEEP[$i]}"; else rm -f "${KEEP[$i]}"; fi
  done
}

# web applications: the sign-on of phpMyAdmin, its configuration and the web server rules in front of them
webapps() {
  dns_only && return 0
  [[ -d /opt/phpanel/caddy ]] || return 0
  local php_db='' f
  for f in /etc/php/*/fpm/pool.d/phpanel-dbadmin.conf; do [[ -f $f ]] && php_db=$(awk -F/ '{print $4}' <<<"$f"); done
  save_files
  if [[ -f $PMA/.phpanel-version ]]; then
    # the configuration and the sign-on of the installed version; a newer phpMyAdmin is installed from Admin -> Updates (with a backup and a check)
    WEBAPP_NO_FETCH=1 install_phpmyadmin >>"$PHPANEL_LOG_FILE" 2>&1
    if ! php -l "$PMA/ph-signon.php" >>"$PHPANEL_LOG_FILE" 2>&1 || ! php -l "$PMA/config.inc.php" >>"$PHPANEL_LOG_FILE" 2>&1; then
      restore_files
      echo "the new phpMyAdmin sign-on files did not pass the PHP check; the earlier ones were kept"
      return 1
    fi
  fi
  setup_webapps_caddy >>"$PHPANEL_LOG_FILE" 2>&1
  if ! runuser -u caddy -- caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >>"$PHPANEL_LOG_FILE" 2>&1; then
    restore_files
    echo "the new web server rules did not pass the check; the earlier ones were kept"
    return 1
  fi
  if ! systemctl reload caddy >>"$PHPANEL_LOG_FILE" 2>&1; then
    restore_files
    systemctl reload caddy >>"$PHPANEL_LOG_FILE" 2>&1 || true
    echo "the web server did not load the new rules; the earlier ones were put back"
    return 1
  fi
  # the PHP pool of phpMyAdmin reads the new sign-on script at once
  if [[ -n $php_db ]]; then systemctl reload "php${php_db}-fpm" >>"$PHPANEL_LOG_FILE" 2>&1 || true; fi
  return 0
}

# the PHP pools of the web applications (webmail, database tool): the text a new installation of this release writes. A pool that
# changes is checked with php-fpm -t before its PHP service reloads; when the check fails, the earlier file is put back.
webapp_pools() {
  local name f v rc=0
  dns_only && return 0
  for name in webmail dbadmin; do
    for f in /etc/php/*/fpm/pool.d/phpanel-"$name".conf; do
      [[ -f $f ]] || continue
      v=$(awk -F/ '{print $4}' <<<"$f")
      [[ -x /usr/sbin/php-fpm$v ]] || continue
      cp -a "$f" "$SAVED/pool-$name"
      WEBAPP_PHP=$v
      webapp_pool "$name" "$name" >>"$PHPANEL_LOG_FILE" 2>&1 || true
      cmp -s "$f" "$SAVED/pool-$name" && continue
      if ! "/usr/sbin/php-fpm$v" -t >>"$PHPANEL_LOG_FILE" 2>&1; then
        cp -a "$SAVED/pool-$name" "$f"
        echo "the new PHP settings of the $name pool did not pass the check; the earlier ones were kept"
        rc=1
        continue
      fi
      systemctl reload "php$v-fpm" >>"$PHPANEL_LOG_FILE" 2>&1 || true
    done
  done
  return $rc
}

# the fingerprints of the programs: an update made by an earlier release of the helper replaced the programs but not their list, and
# the panel would then report its own programs as changed. The list is renewed only when both programs are exactly the ones of this
# release (lib/release-programs.sha256 comes from the signed archive); anything else is left for the administrator to look at.
program_sums() {
  local list=lib/release-programs.sha256 arch web root
  [[ -s $list && -x /opt/phpanel/phpanel-web && -f /opt/phpanel/phpanel-root ]] || return 0
  case $(uname -m) in x86_64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) return 0 ;; esac
  web=$(awk -v n="phpanel-web-linux-$arch" '$2==n {print $1}' "$list"); root=$(awk -v n="phpanel-root-linux-$arch" '$2==n {print $1}' "$list")
  [[ -n $web && -n $root ]] || return 0
  [[ $(sha256sum /opt/phpanel/phpanel-web | cut -d' ' -f1) == "$web" && $(sha256sum /opt/phpanel/phpanel-root | cut -d' ' -f1) == "$root" ]] || return 0
  if [[ -f /opt/phpanel/binaries.sha256 ]] && (cd /opt/phpanel && sha256sum -c --quiet --status binaries.sha256 2>/dev/null); then return 0; fi
  printf '%s  phpanel-web\n%s  phpanel-root\n' "$web" "$root" >/opt/phpanel/binaries.sha256.new && chmod 644 /opt/phpanel/binaries.sha256.new \
    && mv -f /opt/phpanel/binaries.sha256.new /opt/phpanel/binaries.sha256 && ok "program fingerprints noted for this release"
}

# folders of the panel as a new installation of this release makes them: the log folder belongs to root (the panel keeps its own
# auth.log in it), the settings folder is root's with the panel's group
panel_folders() {
  getent group phpanel >/dev/null 2>&1 || return 0
  if [[ -d /opt/phpanel/logs && ! -L /opt/phpanel/logs ]]; then
    chown root:phpanel /opt/phpanel/logs && chmod 750 /opt/phpanel/logs
    if [[ ! -e /opt/phpanel/logs/auth.log ]]; then install -m 640 -o phpanel -g phpanel /dev/null /opt/phpanel/logs/auth.log; fi
  fi
  if [[ -d /etc/phpanel && ! -L /etc/phpanel ]]; then chown root:phpanel /etc/phpanel && chmod 751 /etc/phpanel; fi
  return 0
}

# cron is enabled at installation; a server installed on Debian before this release may not have started it since (no reboot yet)
cron_running() {
  systemctl list-unit-files cron.service --no-legend 2>/dev/null | grep -q . || return 0
  systemctl is-enabled --quiet cron 2>/dev/null || systemctl enable cron
  systemctl is-active --quiet cron || { systemctl start cron && ok "cron started"; }
  return 0
}

# disk quotas [29]: a server that started with a kernel without the quota module gets it, and quotas are switched on again. A unit of its
# own does the work (it installs packages and may count the files of a large server), so the update does not wait for it.
disk_quotas() {
  dns_only && return 0
  setup_quota_unit
  systemctl start --no-block phpanel-quota.service
}

rc=0
cron_running >>"$PHPANEL_LOG_FILE" 2>&1 || true
program_sums >>"$PHPANEL_LOG_FILE" 2>&1 || true
panel_folders >>"$PHPANEL_LOG_FILE" 2>&1 || true
setup_ports_guard >>"$PHPANEL_LOG_FILE" 2>&1 || true
disk_quotas >>"$PHPANEL_LOG_FILE" 2>&1 || true
webapps || rc=1
webapp_pools || rc=1
# maintenance jobs (database dump, cron, log rotation): plain files, written the same way as by a new installation
step_10_maint >>"$PHPANEL_LOG_FILE" 2>&1 || { echo "the maintenance jobs could not be written"; rc=1; }
# the certificate client of the panel host name and its cron file: plain files, the same text as a new installation
if ! dns_only && command -v lego >/dev/null 2>&1 || [[ -f /opt/phpanel/bin/le-client.sh ]]; then install_le_scripts >>"$PHPANEL_LOG_FILE" 2>&1 || { echo "the certificate client could not be written"; rc=1; }; fi
# databases: the SQL mode of hosted sites (steps/07-data.sh), created once and set on the running server without a restart
if declare -F data_after_update >/dev/null; then data_after_update >>"$PHPANEL_LOG_FILE" 2>&1 || { echo "the SQL mode of the databases could not be set"; rc=1; }; fi
# mail: sender settings, sign-in limits of the mail services, learning from the Junk folder (steps/08-mail.sh; each part checked, put back on failure)
if declare -F mail_after_update >/dev/null; then mail_after_update 2>>"$PHPANEL_LOG_FILE" || rc=1; fi
# web: the global server options of Caddy and the server identification snippet (steps/06-web.sh)
if declare -F web_after_update >/dev/null; then web_after_update 2>>"$PHPANEL_LOG_FILE" || rc=1; fi
if [[ -s $PHPANEL_REPORT_FILE ]]; then cut -f3 "$PHPANEL_REPORT_FILE" | head -5; fi
# the files of this run are noted also when a part failed: the next try comes at the helper's next start, every few hours, or
# with the next update, not every few minutes
if (( rc == 0 )); then printf '%s\n' "$SUM" >"$MARK"; echo "The settings of this release were applied."
else printf '%s failed\n' "$SUM" >"$MARK"; fi
exit $rc
