#!/usr/bin/env bash
# Step 12 – the panel daemons (phpanel-web, phpanel-root), certificate, systemd, Fail2Ban, first admin.

# The mail program of the panel [28] [47]: the Postfix policy service (phpanel-mail guard) and the sendmail that hosting accounts get. Programs of the
# system keep the real sendmail (it moves to /usr/sbin/sendmail.real through dpkg-divert, so a Postfix update keeps it there).
setup_mail_program() {
  dns_only && return 0
  have postconf || return 0
  local mbin="$INSTALLER_DIR/bin/phpanel-mail-linux-$ARCH"
  if [[ ! -x $mbin ]]; then
    warn "the mail program is missing in $INSTALLER_DIR/bin; sending limits and sender checks for hosting accounts will not work until it is installed"
    return 0
  fi
  [[ $DRY_RUN == 1 ]] && { info "[dry-run] installing the mail program"; return 0; }
  install -d -m 755 -o root -g root /usr/local/lib/phpanel
  install -m 755 -o root -g root "$mbin" /usr/local/lib/phpanel/phpanel-mail.new && mv -f /usr/local/lib/phpanel/phpanel-mail.new /usr/local/lib/phpanel/phpanel-mail
  ln -sf phpanel-mail /usr/local/lib/phpanel/phpanel-sendmail
  postfix_guard_config
  install -d -m 751 /etc/phpanel
  [[ -f /etc/phpanel/mailguard.nft ]] || printf 'table inet phpanel_mg\n' >/etc/phpanel/mailguard.nft
  # the real sendmail steps aside and the program of the panel takes its name
  if ! dpkg-divert --list 2>/dev/null | grep -q '/usr/sbin/sendmail.real'; then
    if [[ -f /usr/sbin/sendmail && ! -L /usr/sbin/sendmail ]] && dpkg -S /usr/sbin/sendmail 2>/dev/null | grep -q '^postfix:'; then
      if dpkg-divert --package phpanel --add --rename --divert /usr/sbin/sendmail.real /usr/sbin/sendmail >>"$PHPANEL_LOG_FILE" 2>&1; then
        ok "the real sendmail moved to /usr/sbin/sendmail.real"
      else
        warn "sendmail could not be diverted; accounts keep the standard sendmail (their mail is not checked)"
        return 0
      fi
    else
      warn "/usr/sbin/sendmail is not the Postfix program; accounts keep it as it is (their mail is not checked)"
      return 0
    fi
  fi
  if [[ -x /usr/sbin/sendmail.real ]]; then
    ln -sf /usr/local/lib/phpanel/phpanel-mail /usr/sbin/sendmail
    # accounts hand mail over through the sendmail above, which sends it over SMTP
    postconf -e "authorized_submit_users = !hash:/etc/postfix/phpanel-nosubmit, static:anyone"
    ok "mail from hosting accounts goes through the checked path"
  fi
  systemctl reload postfix >>"$PHPANEL_LOG_FILE" 2>&1 || true
}

step_12_panel() {
  if [[ ${OPT_NO_PANEL:-0} == 1 ]]; then info "--no-panel: skipping the daemon"; return 0; fi
  local bin="$INSTALLER_DIR/bin/phpanel-web-linux-$ARCH" rootbin="$INSTALLER_DIR/bin/phpanel-root-linux-$ARCH"
  if [[ ! -x $bin || ! -x $rootbin ]]; then
    error "panel binaries are missing in $INSTALLER_DIR/bin (run daemon/build.sh first); the panel was not installed"
    return 0
  fi
  [[ $DRY_RUN == 1 ]] && { info "[dry-run] installing $bin to /opt/phpanel"; return 0; }

  # unprivileged user [F1]
  if ! id phpanel >/dev/null 2>&1; then
    useradd --system --home-dir /opt/phpanel --shell /usr/sbin/nologin phpanel
    # step 05 ran before this account existed: write the loopback guard again so the panel itself may use the local ports meant for it
    if declare -F setup_loopback_guard >/dev/null; then setup_loopback_guard || true; fi
  fi
  getent group phpanel-pma >/dev/null || groupadd --system phpanel-pma   # owns the phpMyAdmin sign-on socket
  install -d -m 755 /opt/phpanel
  install -d -m 750 -o phpanel -g phpanel /opt/phpanel/data
  # logs: root writes most of them, the panel writes auth.log (its own file) and reads the rest
  install -d -m 750 -o root -g phpanel /opt/phpanel/logs
  [[ -e /opt/phpanel/logs/auth.log ]] || install -m 640 -o phpanel -g phpanel /dev/null /opt/phpanel/logs/auth.log
  # where an account move keeps its archive [49]; the panel streams it to the other server, so its unit may write here
  install -d -m 700 -o phpanel -g phpanel /var/lib/phpanel/migrations
  # scheduled backups [07] [71]: settings, keys and state are root-only; a restore unpacks into a folder per account that only that account can enter
  dns_only || install -d -m 700 -o root -g root /opt/phpanel/backup /var/lib/phpanel/restic-cache
  # the backup settings file exists from the first install and after every update (empty settings; an existing file is never touched)
  dns_only || [ -s /opt/phpanel/backup/config.json ] || { printf '{}\n' >/opt/phpanel/backup/config.json && chmod 600 /opt/phpanel/backup/config.json; }
  # web rules of the domains [35]: redirects, password folders (hashes only), alias names and suspended accounts; root only
  dns_only || install -d -m 750 -o root -g root /opt/phpanel/sites
  # certificates the accounts bought [68]: the files Caddy reads (the key readable by Caddy only) and, root only, the key of a request that waits for its certificate
  dns_only || install -d -m 755 -o root -g root /opt/phpanel/caddy/tls/custom
  dns_only || install -d -m 700 -o root -g root /opt/phpanel/ssl/custom
  dns_only || install -d -m 755 -o root -g root /var/lib/phpanel/restore
  # import of a backup from another hosting panel [08]: archives are dropped here by root; progress and secrets of an import are root only
  dns_only || install -d -m 750 -o root -g root /var/lib/phpanel/import
  dns_only || install -d -m 700 -o root -g root /var/lib/phpanel/importjobs
  # the parts of archives uploaded from the browser wait here (the panel's user); a finished upload is moved into the import folder as root's file
  dns_only || install -d -m 700 -o phpanel -g phpanel /var/lib/phpanel/importup
  # the WordPress tools [39] [60]: state, runs, snapshots and the requests of jobs (root only)
  dns_only || install -d -m 700 -o root -g root /var/lib/phpanel/wp
  # Laravel and Symfony apps [59]: state, runs and the requests of jobs (root only)
  dns_only || install -d -m 700 -o root -g root /var/lib/phpanel/app
  dns_only || install -d -m 700 -o phpanel -g phpanel /var/lib/phpanel/dav-spool
  install -d -m 750 -o root -g phpanel /opt/phpanel/ssl /opt/phpanel/ssl/panel
  install -d -m 751 -o root -g phpanel /etc/phpanel
  # the secret of panel-opened webmail sessions: the panel reads it to serve the address book of those sessions
  if [[ -f /etc/phpanel/webmail-master.secret ]]; then chown webmail:phpanel /etc/phpanel/webmail-master.secret 2>/dev/null && chmod 640 /etc/phpanel/webmail-master.secret || true; fi
  # what this server is for: the panel reads it to hide hosting on a name server [48]
  printf '%s\n' "${SERVER_ROLE:-full}" >/etc/phpanel/role; chown root:phpanel /etc/phpanel/role; chmod 640 /etc/phpanel/role
  install -d -m 755 -o phpanel -g phpanel /opt/phpanel/lang
  install -d -m 755 /opt/phpanel/themes
  # master key for 2FA secrets and trusted-device cookies [18]; created once, never replaced
  if [[ ! -s /etc/phpanel/secret.key ]]; then
    ( umask 077; head -c 32 /dev/urandom >/etc/phpanel/secret.key )
  fi
  chown phpanel:phpanel /etc/phpanel/secret.key; chmod 600 /etc/phpanel/secret.key
  install -m 755 "$bin" /opt/phpanel/phpanel-web
  install -m 750 -o root -g root "$rootbin" /opt/phpanel/phpanel-root
  # what was installed, so `phpanel-web version --build` and the start of the panel can tell a changed program from the shipped one
  ( cd /opt/phpanel && sha256sum phpanel-web phpanel-root >binaries.sha256.new ) && chmod 644 /opt/phpanel/binaries.sha256.new && mv -f /opt/phpanel/binaries.sha256.new /opt/phpanel/binaries.sha256 || true
  # per-account PHP-FPM masters [03] log in their own folder; the slices of the accounts [09] are written by the panel (at start, daily and on
  # every package change), so running this step again on an existing server puts its accounts in slices without a stop
  dns_only || write_file /etc/logrotate.d/phpanel-fpm 644 <<'CONF'
/var/log/phpanel-fpm/*.log {
    weekly
    rotate 4
    compress
    missingok
    notifempty
    copytruncate
}
CONF
  # a PHP package that changed (apt, or the panel's own PHP update) must reach the masters of the accounts, which the packaged unit does not
  # restart: after every dpkg run, a master that still maps a replaced file of /usr gets a graceful re-exec, or a restart when that is not enough
  if ! dns_only; then
    write_file /usr/local/lib/phpanel/fpm-refresh 755 <<'REFRESH'
#!/bin/sh
# PH-PANEL: bring the PHP-FPM masters of the accounts (php<ver>-fpm@<account>.service) onto the PHP files that are installed now.
for u in $(systemctl list-units --no-legend --plain --state=active 'php*-fpm@*.service' 2>/dev/null | awk '{print $1}'); do
  pid=$(systemctl show -p MainPID --value "$u" 2>/dev/null)
  [ "${pid:-0}" -gt 0 ] 2>/dev/null || continue
  stale() { grep -qE '/usr/.*\(deleted\)' "/proc/$pid/maps" 2>/dev/null; }
  stale || continue
  systemctl reload "$u" >/dev/null 2>&1
  sleep 1
  if stale; then systemctl restart "$u" >/dev/null 2>&1; fi
done
exit 0
REFRESH
    write_file /etc/apt/apt.conf.d/99phpanel-fpm 644 <<'APTHOOK'
DPkg::Post-Invoke { "[ -x /usr/local/lib/phpanel/fpm-refresh ] && /usr/local/lib/phpanel/fpm-refresh || true"; };
APTHOOK
  fi
  # the cron jobs of the accounts [36]: one cron line runs every job that is due; the jobs themselves live in /var/lib/phpanel/cron
  dns_only || write_file /etc/cron.d/phpanel-cron 644 <<'CRON'
# PH-PANEL: runs the due cron jobs of the hosting accounts [36]. Managed by the panel; do not edit.
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
* * * * * root /opt/phpanel/phpanel-root cron-tick
* * * * * root /opt/phpanel/phpanel-root backup-tick
*/5 * * * * root /opt/phpanel/phpanel-root wp-tick
*/10 * * * * root /opt/phpanel/phpanel-root malware-tick
CRON
  # SSH access of the accounts [66]: the login shell hands the session to the helper through sudo (a rule for the members of the SSH
  # group only), and the helper puts it in the jail of the account. Nothing here lets an account in: that takes the panel (a key, the
  # package, the status of the account), which puts an account in the group and gives it this shell.
  if ! dns_only; then
    groupadd -f -r phpanel-ssh
    install -d -m 700 -o root -g root /opt/phpanel/ssh
    write_file /opt/phpanel/ssh-shell 755 <<'SHELL'
#!/bin/sh
# PH-PANEL [66]: the login shell of the hosting accounts that have SSH access. It runs in the account's jail through the helper.
exec /usr/bin/sudo -n /opt/phpanel/phpanel-root ssh-shell "$@"
SHELL
    grep -qx /opt/phpanel/ssh-shell /etc/shells 2>/dev/null || echo /opt/phpanel/ssh-shell >>/etc/shells
    write_file /etc/sudoers.d/phpanel-ssh 440 <<'SUDO'
# PH-PANEL [66]: the members of the SSH group may start the login shell of the panel as root, and nothing else.
Defaults!/opt/phpanel/phpanel-root !use_pty, env_keep += "TERM"
%phpanel-ssh ALL=(root) NOPASSWD: /opt/phpanel/phpanel-root ssh-shell, /opt/phpanel/phpanel-root ssh-shell -c *
SUDO
    if command -v visudo >/dev/null 2>&1 && ! visudo -cf /etc/sudoers.d/phpanel-ssh >/dev/null 2>&1; then
      warn "[ssh] the sudo rule of the SSH login shell is not valid and was removed; SSH access of the accounts will not work"
      rm -f /etc/sudoers.d/phpanel-ssh
    fi
  fi
  # the file manager worker [24]: phpanel-root starts it as the owner of an account, so it must be executable by everyone;
  # it holds no privileges and only works inside the home directory it is given
  local fmbin="$INSTALLER_DIR/bin/phpanel-fm-linux-$ARCH"
  if [[ -x $fmbin ]]; then
    install -d -m 755 -o root -g root /usr/local/lib/phpanel
    install -m 755 -o root -g root "$fmbin" /usr/local/lib/phpanel/phpanel-fm
  else
    warn "the file manager worker is missing in $INSTALLER_DIR/bin; the file manager will not work until it is installed"
  fi
  setup_mail_program
  ln -sf /opt/phpanel/phpanel-web /usr/local/bin/phpanel-web
  ln -sf /opt/phpanel/phpanel-web /usr/local/bin/phpanel

  # certificate: self-signed until the ACME step (lego, [21]); the daemon reloads it by itself when it changes
  local cert=/opt/phpanel/ssl/panel/fullchain.pem key=/opt/phpanel/ssl/panel/privkey.pem
  if [[ ! -s $cert ]]; then
    local cn=${PANEL_HOSTNAME:-$(hostname -f 2>/dev/null || hostname)} san="DNS:localhost,IP:127.0.0.1"
    [[ -n ${PANEL_HOSTNAME:-} ]] && san="DNS:$PANEL_HOSTNAME,$san"
    [[ -n ${IP_PUBLIC:-} ]] && san="$san,IP:$IP_PUBLIC"
    [[ -n ${IP_LOCAL:-} && ${IP_LOCAL:-} != "${IP_PUBLIC:-}" ]] && san="$san,IP:$IP_LOCAL"
    if run openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 397 \
         -subj "/CN=$cn" -addext "subjectAltName=$san" -keyout "$key" -out "$cert"; then
      chown root:phpanel "$key" "$cert"; chmod 640 "$key"; chmod 644 "$cert"
      ok "self-signed certificate for the panel ($san)"
    else
      warn "could not generate the certificate; the daemon will use one generated in memory"
    fi
  fi

  install -m 644 "$INSTALLER_DIR/systemd/phpanel-web.service" /etc/systemd/system/phpanel-web.service
  install -m 644 "$INSTALLER_DIR/systemd/phpanel-root.service" /etc/systemd/system/phpanel-root.service
  # the installer's own functions stay on the server: Software and services sets a component up with the code the installer used, so a
  # component added later is configured exactly like one installed at the start (root owns the folder; only root writes it)
  install -d -m 755 -o root -g root /usr/local/lib/phpanel /usr/local/lib/phpanel/installer /usr/local/lib/phpanel/installer/lib /usr/local/lib/phpanel/installer/steps
  install -m 644 -o root -g root "$INSTALLER_DIR"/lib/*.sh /usr/local/lib/phpanel/installer/lib/
  install -m 644 -o root -g root "$INSTALLER_DIR"/steps/*.sh /usr/local/lib/phpanel/installer/steps/
  # the calendar and contact server [62] ships with the installer (vendored libraries, no download); Software and services installs it from here
  if [[ -d $INSTALLER_DIR/steps/dav ]]; then
    rm -rf /usr/local/lib/phpanel/installer/steps/dav
    cp -a "$INSTALLER_DIR/steps/dav" /usr/local/lib/phpanel/installer/steps/dav
    chown -R root:root /usr/local/lib/phpanel/installer/steps/dav
  fi
  # this installation wrote the settings of its release itself: the after-update stage has nothing to add for these files
  bash /usr/local/lib/phpanel/installer/steps/after-update.sh --mark || warn "the installer files could not be noted as applied"

  # Fail2Ban for the panel login [18] and the API [23]: the jails are written when Fail2Ban is installed (setup_panel_fail2ban, step 07)
  if [[ -d /etc/fail2ban ]]; then
    setup_panel_fail2ban
    setup_fail2ban_table
    run systemctl restart fail2ban || warn "fail2ban did not restart after adding the phpanel jail"
  fi

  # first administrator: signs in with the username (also the Linux account name); the email is only for recovering the password; the name defaults to admin plus four random digits (for example admin3738)
  local email=${OPT_ADMIN_EMAIL:-admin@${PANEL_HOSTNAME:-phpanel.local}} out pw uname
  local create=(admin create --data /opt/phpanel/data --email "$email")
  [[ -n ${OPT_ADMIN_USERNAME:-} ]] && create+=(--username "$OPT_ADMIN_USERNAME")
  # a server that has its administrator keeps it: running this step again (for example to install new binaries) must not try to make another
  local have_admin=0
  if [[ -f /opt/phpanel/data/panel.db ]] && have sqlite3 \
     && [[ $(sqlite3 /opt/phpanel/data/panel.db "select count(*) from users where role='admin'" 2>/dev/null || echo 0) -gt 0 ]]; then
    have_admin=1
  fi
  if (( have_admin )); then
    ok "the administrator already exists; left unchanged"
    if [[ -n ${OPT_ADMIN_EMAIL:-} || -n ${OPT_ADMIN_USERNAME:-} ]]; then
      info "--admin-email and --admin-username apply only to the first installation; change the administrator in the panel"
    fi
  elif out=$(runuser -u phpanel -- /opt/phpanel/phpanel-web "${create[@]}" 2>&1); then
    pw=$(awk '/^Password:/ {print $2}' <<<"$out")
    uname=$(sed -n 's/.*Username: \([a-z0-9]*\) .*/\1/p' <<<"$out" | head -1)
    install -d -m 700 /root/.phpanel
    printf 'email=%s\nusername=%s\npassword=%s\n' "$email" "$uname" "$pw" >/root/.phpanel/admin-initial.txt
    chmod 600 /root/.phpanel/admin-initial.txt
    fact_set ADMIN_EMAIL "$email"
    ok "administrator created: username $uname, recovery email $email (details in /root/.phpanel/admin-initial.txt)"
  elif [[ $out == *"--username"* ]]; then
    error "the administrator was not created: ${out#error: }"
  elif [[ $out == *"UNIQUE"* || $out == *"already used by another account"* ]]; then
    ok "the administrator $email already exists; left unchanged"
  else
    info "the administrator could not be created: $out"
  fi

  # base address of the links in password-recovery mails
  local pub=${PANEL_HOSTNAME:-${IP_PUBLIC:-${IP_LOCAL:-127.0.0.1}}}
  install -d -m 751 -o root -g phpanel /etc/phpanel
  printf 'PHPANEL_PUBLIC_URL=https://%s:8443\n' "$pub" >/etc/phpanel/web.env
  chmod 644 /etc/phpanel/web.env

  # usage statistics: the answers of the installer (--no-telemetry, --share-email) are read by the panel at its start, before anything is sent
  if [[ ${OPT_NO_TELEMETRY:-0} == 1 || ${OPT_SHARE_EMAIL:-} == 1 ]]; then
    # written by the panel's own user: the folder is theirs
    { [[ ${OPT_NO_TELEMETRY:-0} == 1 ]] && echo enabled=0; [[ ${OPT_SHARE_EMAIL:-} == 1 ]] && echo share_email=1; true; } \
      | runuser -u phpanel -- sh -c 'umask 077; cat >/opt/phpanel/data/telemetry.seed'
  fi

  run systemctl daemon-reload
  # restart (not just enable --now) so a re-run picks up new binaries; the helper starts first [F1]
  run systemctl enable phpanel-root phpanel-web
  run systemctl restart phpanel-root || error "phpanel-root did not start (journalctl -u phpanel-root)"
  run systemctl restart phpanel-web || error "phpanel-web did not start (journalctl -u phpanel-web)"
  local i
  for i in 1 2 3 4 5; do
    sleep 1
    if curl -fsk --max-time 3 https://127.0.0.1:8443/health >/dev/null 2>&1; then ok "the panel responds on :8443"; return 0; fi
  done
  error "the panel does not respond on https://127.0.0.1:8443/health (journalctl -u phpanel-web)"
}
