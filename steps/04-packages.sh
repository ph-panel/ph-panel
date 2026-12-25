#!/usr/bin/env bash
# Step 04 – installation of all packages. Services do NOT start here (policy-rc.d);
# ports and configuration are done in the following steps. Errors are collected, they do not stop the installation.

PHP_ALL_VERSIONS=(5.6 7.0 7.1 7.2 7.3 7.4 8.0 8.1 8.2 8.3 8.4 8.5 8.6)
PHP_EXTENSIONS=(fpm cli common mysql sqlite3 curl xml mbstring zip gd intl bcmath opcache readline imagick redis imap soap)
PHP_REQUIRED_EXT=(fpm cli common mysql)
# --php-modules: default = the usual set; none = only what the panel needs; or a list that is installed in addition to what the panel needs.
php_modules_apply() {
  case ${OPT_PHP_MODULES:-default} in
    default) ;;
    none) PHP_EXTENSIONS=("${PHP_REQUIRED_EXT[@]}" sqlite3 xml mbstring curl zip opcache readline) ;;
    *) local e; PHP_EXTENSIONS=("${PHP_REQUIRED_EXT[@]}" sqlite3 xml mbstring curl zip opcache readline)
       while read -r e; do [[ -n $e ]] && PHP_EXTENSIONS+=("$e"); done < <(tr ',' '\n' <<<"$OPT_PHP_MODULES") ;;
  esac
}

php_versions_wanted() {
  local spec=${OPT_PHP:-auto}
  case $spec in
    all) printf '%s\n' "${PHP_ALL_VERSIONS[@]}" ;;
    auto)
      case $PROFILE in
        minimal) echo 8.4 ;;
        small) printf '%s\n' 8.3 8.4 ;;
        *) printf '%s\n' "${PHP_ALL_VERSIONS[@]}" ;;
      esac ;;
    *) tr ',' '\n' <<<"$spec" ;;
  esac
}

preseed_debconf() {
  local mailname=${PANEL_HOSTNAME:-$(hostname -f 2>/dev/null || hostname)}
  [[ $DRY_RUN == 1 ]] && return 0
  debconf-set-selections <<EOF
postfix postfix/main_mailer_type select Internet Site
postfix postfix/mailname string $mailname
pure-ftpd pure-ftpd/virtualchroot boolean false
pure-ftpd pure-ftpd/standalone-or-inetd select standalone
EOF
  echo "$mailname" >/etc/mailname
}

# lego [21]: a pinned release, checked against the SHA-256 of each architecture written here. The syntax in step 13 is the one of this
# major version. An installed lego of another version is replaced.
LEGO_VERSION=5.10.3
LEGO_SHA256_amd64=7cc659e72831edb002a772269b8c23eddb258f620ab2b3406bda52ea3223aa24
LEGO_SHA256_arm64=0332bfe7917da3799c1d0e0cba9e4720bdcb757cd7bd2d25495580079be42999

install_lego() {
  local have_ver='' want tmp asset
  if have lego; then
    have_ver=$(lego --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || true); have_ver=${have_ver%%$'\n'*}
    if [[ $have_ver == "$LEGO_VERSION" ]]; then ok "lego $LEGO_VERSION already installed"; return 0; fi
  fi
  [[ $DRY_RUN == 1 ]] && { info "[dry-run] installing lego $LEGO_VERSION"; return 0; }
  case ${ARCH:-} in
    amd64) want=$LEGO_SHA256_amd64 ;;
    arm64) want=$LEGO_SHA256_arm64 ;;
    *) error "lego: no pinned checksum for the architecture '${ARCH:-}'"; return 0 ;;
  esac
  asset="lego_v${LEGO_VERSION}_linux_${ARCH}.tar.gz"
  tmp=$(mktemp -d)
  if curl -fsSL --max-time 120 -o "$tmp/$asset" "https://github.com/go-acme/lego/releases/download/v${LEGO_VERSION}/$asset" \
     && echo "$want  $tmp/$asset" | sha256sum -c --status \
     && tar -xzf "$tmp/$asset" -C "$tmp" lego \
     && install -m 755 -o root -g root "$tmp/lego" /usr/local/bin/lego; then
    ok "lego $LEGO_VERSION installed (checksum verified)${have_ver:+, replacing $have_ver}"
  elif [[ -n $have_ver ]]; then
    warn "downloading or verifying lego $LEGO_VERSION failed; lego $have_ver stays installed"
  else
    error "downloading or verifying lego $LEGO_VERSION failed"
  fi
  rm -rf "$tmp"
}

# WP-CLI [39] [60]: official phars of pinned versions, checked against the SHA-512 that is written here. Nothing is compiled. It runs with the PHP
# version of the site: the current release for PHP 7.2 and newer, and 2.12.0, the last one for PHP 5.6, 7.0 and 7.1, beside it for older sites.
# Check a new version with tests/wpcli-php-check.sh before changing the pin.
WPCLI_VERSION=3.0.1
WPCLI_SHA512=1483f4d6e463633adf961044b8dee3d231e74a5b44351cc37705ae42d48314262bd8f026218347211fab8b515d270f678d9665b97359de90c050403c70b6b66d
WPCLI_FILE=/usr/local/lib/phpanel/wp-cli.phar
WPCLI_OLD_VERSION=2.12.0
WPCLI_OLD_SHA512=be928f6b8ca1e8dfb9d2f4b75a13aa4aee0896f8a9a0a1c45cd5d2c98605e6172e6d014dda2e27f88c98befc16c040cbb2bd1bfa121510ea5cdf5f6a30fe8832
WPCLI_OLD_FILE=/usr/local/lib/phpanel/wp-cli-old-php.phar

wpcli_have() { [[ -f $1 ]] && { [[ -L $1 ]] || echo "$2  $1" | sha512sum -c --status 2>/dev/null; }; }   # FILE SHA512; a link leads to the file of the distro package

wpcli_fetch() { # VERSION SHA512 FILE: replaced only by a verified file
  local tmp rc=1; tmp=$(mktemp -d)
  if curl -fsSL --max-time 180 -o "$tmp/wp-cli.phar" "https://github.com/wp-cli/wp-cli/releases/download/v$1/wp-cli-$1.phar" \
     && echo "$2  $tmp/wp-cli.phar" | sha512sum -c --status; then
    install -m 755 -o root -g root "$tmp/wp-cli.phar" "$3.new" && mv -f "$3.new" "$3" && rc=0
  fi
  rm -rf "$tmp"; return $rc
}

install_wpcli() {
  dns_only && return 0
  if wpcli_have "$WPCLI_OLD_FILE" "$WPCLI_OLD_SHA512" && wpcli_have "$WPCLI_FILE" "$WPCLI_SHA512"; then ok "WP-CLI already installed"; return 0; fi
  [[ $DRY_RUN == 1 ]] && { info "[dry-run] installing WP-CLI"; return 0; }
  install -d -m 755 /usr/local/lib/phpanel
  # the file for older PHP versions first: the current one never stands alone
  if ! wpcli_have "$WPCLI_OLD_FILE" "$WPCLI_OLD_SHA512"; then
    if wpcli_have "$WPCLI_FILE" "$WPCLI_OLD_SHA512" && [[ ! -L $WPCLI_FILE ]]; then install -m 755 -o root -g root "$WPCLI_FILE" "$WPCLI_OLD_FILE"
    elif ! wpcli_fetch "$WPCLI_OLD_VERSION" "$WPCLI_OLD_SHA512" "$WPCLI_OLD_FILE"; then
      error "downloading or verifying WP-CLI ${WPCLI_OLD_VERSION} failed: the WordPress tools will not work until it is installed"; return 0
    fi
  fi
  if wpcli_have "$WPCLI_FILE" "$WPCLI_SHA512"; then ok "WP-CLI already installed"
  elif wpcli_fetch "$WPCLI_VERSION" "$WPCLI_SHA512" "$WPCLI_FILE"; then ok "WP-CLI ${WPCLI_VERSION} installed, and ${WPCLI_OLD_VERSION} for PHP 7.1 and older (SHA-512 verified)"
  else error "downloading or verifying WP-CLI ${WPCLI_VERSION} failed: the WordPress tools will not work until it is installed"; fi
}

# Composer [59]: the official phar of a pinned version, checked against the SHA-256 written here, with
# the licence file of the same release (checked the same way). A small wrapper runs it with the PHP of the caller, so inside an account's jail it
# uses the PHP version of the domain. Nothing is compiled.
COMPOSER_VERSION=2.11.4
COMPOSER_SHA256=564e8ef1c09f08d3e3244b652e61379ee5153a8ea014debce0490ac9f81ec8de
COMPOSER_LICENSE_SHA256=7855ac293067aebe7e51afdd23b9dea54b8be24187dbecc9b9142581c37f596c
COMPOSER_FILE=/usr/local/lib/phpanel/composer.phar

install_composer() {
  dns_only && return 0
  local wrapper=/usr/local/bin/composer
  if [[ -f $COMPOSER_FILE ]] && echo "$COMPOSER_SHA256  $COMPOSER_FILE" | sha256sum -c --status 2>/dev/null; then
    ok "Composer already installed"
  else
    [[ $DRY_RUN == 1 ]] && { info "[dry-run] installing Composer"; return 0; }
    install -d -m 755 /usr/local/lib/phpanel
    local tmp
    tmp=$(mktemp -d)
    if curl -fsSL --max-time 180 -o "$tmp/composer.phar" "https://getcomposer.org/download/${COMPOSER_VERSION}/composer.phar" \
       && echo "$COMPOSER_SHA256  $tmp/composer.phar" | sha256sum -c --status \
       && curl -fsSL --max-time 60 -o "$tmp/LICENSE" "https://raw.githubusercontent.com/composer/composer/${COMPOSER_VERSION}/LICENSE" \
       && echo "$COMPOSER_LICENSE_SHA256  $tmp/LICENSE" | sha256sum -c --status; then
      install -m 755 -o root -g root "$tmp/composer.phar" "$COMPOSER_FILE"
      install -m 644 -o root -g root "$tmp/LICENSE" /usr/local/lib/phpanel/composer-LICENSE
      ok "Composer ${COMPOSER_VERSION} installed (SHA-256 verified)"
    else
      error "downloading or verifying Composer ${COMPOSER_VERSION} failed: Laravel and Symfony apps cannot be created until it is installed"
    fi
    rm -rf "$tmp"
  fi
  [[ $DRY_RUN == 1 ]] && return 0
  printf '#!/bin/sh\nexec php /usr/local/lib/phpanel/composer.phar "$@"\n' >"$wrapper.new" && chmod 755 "$wrapper.new" && mv -f "$wrapper.new" "$wrapper"
}

step_04_packages() {
  services_block
  preseed_debconf

  apt_install_group "base" \
    curl wget jq unzip zip tar zstd bzip2 xz-utils git rsync acl quota cron logrotate \
    chrony sudo openssl sqlite3 bind9-dnsutils netcat-openbsd lsof psmisc bubblewrap minisign

  apt_install_group "security" nftables fail2ban python3-systemd unattended-upgrades
  if dns_only; then
    apt_install_group "web" caddy   # only the panel's own address and the ACME answer
  else
    apt_install_group "web" caddy apache2 libapache2-mod-security2 modsecurity-crs
  fi
  apt_install_group "dns" knot knot-dnssecutils knot-dnsutils unbound unbound-anchor dns-root-data
  if ! dns_only; then
    apt_install_group "mail" postfix postfix-sqlite dovecot-core dovecot-imapd dovecot-pop3d \
      dovecot-lmtpd dovecot-sieve dovecot-managesieved rspamd redis-server postsrsd \
      libsasl2-modules
    apt_install_group "databases" mariadb-server mariadb-client
    apt_install_group "ftp" pure-ftpd
    apt_install_group "statistics" goaccess
    apt_install_group "backup" restic openssh-client rclone   # scheduled backups [07] [71]
    apt_install_group "ssh" openssh-server sudo        # SSH access of the hosting accounts [66]
  fi

  php_modules_apply
  local v e pkgs installed_php=()
  while read -r v; do
    [[ -z $v ]] && continue
    if ! pkg_available "php${v}-fpm"; then
      warn "[php] PHP $v is not available in the repo for $OS_ID $OS_VERSION"
      continue
    fi
    pkgs=()
    for e in "${PHP_EXTENSIONS[@]}"; do
      # from PHP 8.5, OPcache is built into PHP and no longer has a separate package
      if [[ $e == opcache && $(printf '%s\n' "$v" 8.5 | sort -V | head -1) == 8.5 ]]; then continue; fi
      pkgs+=("php${v}-${e}")
    done
    apt_install_group "php $v" "${pkgs[@]}"
    dpkg -s "php${v}-fpm" >/dev/null 2>&1 && installed_php+=("$v")
  done < <(dns_only || php_versions_wanted)   # on a name server the list stays empty: nothing to read, nothing to write to a closed pipe
  fact_set PHP_INSTALLED "${installed_php[*]}"
  if dns_only; then info "dns-only: no PHP"
  elif [[ ${#installed_php[@]} -gt 0 ]]; then ok "PHP installed: ${installed_php[*]}"; else error "no PHP version installed"; fi

  install_lego
  install_wpcli
  install_composer

  # spot checks from the specification
  if dns_only; then :
  elif have pure-certd || [[ -x /usr/sbin/pure-certd ]]; then
    ok "pure-certd available: per-domain SNI for FTP [17]"; fact_set FTP_SNI 1
  else
    warn "pure-certd missing: FTP will use the hostname certificate [17]"; fact_set FTP_SNI 0
  fi
  services_unblock
}
