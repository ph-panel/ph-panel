#!/usr/bin/env bash
# Step 03 – vendor repositories. Each repo is tested separately; one that has no packages
# for this release stays in the sources and is only reported (REPO_MISSING), so we can see where we lack a repo.

KEYRING_DIR=/etc/apt/keyrings

# repo_test LIST_FILE – runs apt update only for that file
repo_test() {
  local list=$1
  [[ $DRY_RUN == 1 ]] && return 0
  local out rc
  out=$(apt-get update -q "${APT_LOCK[@]}" -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts=- \
        -o APT::Get::List-Cleanup=0 2>&1); rc=$?
  printf '%s\n' "$out" >>"$PHPANEL_LOG_FILE"
  [[ $rc -eq 0 ]] && ! grep -qE '^(E:|Err:)|does not have a Release file' <<<"$out"
}

# repo_add NAME LIST_FILE DEB_LINE – writes the list, tests it, removes it if it does not work
repo_add() {
  local name=$1 list=$2 line=$3
  if [[ $DRY_RUN == 1 ]]; then info "[dry-run] repo $name: $line"; return 0; fi
  echo "$line" >"$list"
  if repo_test "$list"; then
    ok "repo $name for $OS_CODENAME"
  else
    error "repo $name: no packages for $OS_CODENAME or unreachable (leaving it in the sources)"
    REPO_MISSING="${REPO_MISSING:-} $name"
  fi
}

# Fingerprints of the signing keys of the vendor repositories. A downloaded key is installed only when every primary key in it is listed here.
REPO_KEY_FPR_CADDY=65760C51EDEA2017CEA2CA15155B6D79CA56EA34
REPO_KEY_FPR_CZNIC=9C71D59CD4CE8BD2966A7A3EAB6A303124019B64
REPO_KEY_FPR_RSPAMD=3FA347D5E599BE4595CA2576FFA232EDBF21E25E
REPO_KEY_FPR_SURY=15058500A0235D97F5D10063B188E2B695BD4743

# key_fprs FILE – fingerprints of the primary keys in a key file (armored or binary), one per line
key_fprs() {
  local home
  home=$(mktemp -d) || return 1
  gpg --homedir "$home" --batch --with-colons --show-keys "$1" 2>/dev/null | awk -F: '$1=="pub" {p=1; next} $1=="fpr" && p {print $10; p=0}'
  rm -rf "$home"
}

# key_matches FILE FINGERPRINT... – the file holds at least one primary key and each of them is one of the given fingerprints
key_matches() {
  local file=$1 f n=0; shift
  while read -r f; do
    [[ -n $f ]] || continue
    [[ " $* " == *" $f "* ]] || return 1
    n=$((n + 1))
  done < <(key_fprs "$file")
  (( n > 0 ))
}

# fetch_key URL DESTINATION dearmor|binary FINGERPRINT... – downloads a repository key, checks its fingerprint and installs it in place
# of DESTINATION. On any failure DESTINATION is left as it was; the function returns 2 when the key is not the one this release was
# tested with (it says so itself), 1 for any other failure.
fetch_key() {
  local url=$1 dest=$2 mode=$3 tmp; shift 3
  if [[ $DRY_RUN == 1 ]]; then info "[dry-run] key $url -> $dest"; return 0; fi
  tmp=$(mktemp -d) || return 1
  if ! curl -fsSL --max-time 30 -o "$tmp/key" "$url" || [[ ! -s $tmp/key ]]; then
    _logfile "key download failed: $url"; rm -rf "$tmp"; return 1
  fi
  if [[ $mode == dearmor ]]; then
    if ! gpg --batch --yes --dearmor -o "$tmp/key.gpg" "$tmp/key" 2>>"$PHPANEL_LOG_FILE" || [[ ! -s $tmp/key.gpg ]]; then
      _logfile "key is not readable: $url"; rm -rf "$tmp"; return 1
    fi
  else
    mv "$tmp/key" "$tmp/key.gpg"
  fi
  if ! key_matches "$tmp/key.gpg" "$@"; then
    error "the repository key published at $url is not the one this release was tested with (fingerprint differs); it was not installed. Use a newer PH-PANEL release."
    rm -rf "$tmp"; return 2
  fi
  if ! install -m 644 -o root -g root "$tmp/key.gpg" "$dest"; then rm -rf "$tmp"; return 1; fi
  rm -rf "$tmp"
  return 0
}

# sury_keyring – installs the keyring package of packages.sury.org after the key inside it was checked; returns 2 when the key is not
# the one this release was tested with, 1 for any other failure
sury_keyring() {
  local tmp ok=1
  tmp=$(mktemp -d) || return 1
  if curl -fsSL --max-time 30 -o "$tmp/keyring.deb" https://packages.sury.org/debsuryorg-archive-keyring.deb \
     && dpkg-deb -x "$tmp/keyring.deb" "$tmp/x" \
     && [[ -s $tmp/x/usr/share/keyrings/deb.sury.org-php.gpg ]]; then
    if ! key_matches "$tmp/x/usr/share/keyrings/deb.sury.org-php.gpg" "$REPO_KEY_FPR_SURY"; then
      error "the PHP repository key published by packages.sury.org is not the one this release was tested with (fingerprint differs); it was not installed. Use a newer PH-PANEL release."
      ok=2
    # only the checked key file is taken from the package, as for the other repositories
    elif install -m 644 -o root -g root "$tmp/x/usr/share/keyrings/deb.sury.org-php.gpg" /usr/share/keyrings/deb.sury.org-php.gpg >>"$PHPANEL_LOG_FILE" 2>&1; then ok=0; fi
  else
    _logfile "the packages.sury.org keyring was not downloaded"
  fi
  rm -rf "$tmp"
  return $ok
}

step_03_repos() {
  apt_update
  apt_install_group "prerequisites" ca-certificates curl gnupg apt-transport-https lsb-release
  run install -d -m 755 "$KEYRING_DIR"

  # Caddy – official apt repo (same repo for all releases)
  # the web server is required: without its repository the installation cannot end with a working panel, so it stops here
  local rc=0
  fetch_key https://dl.cloudsmith.io/public/caddy/stable/gpg.key "$KEYRING_DIR/caddy-stable.gpg" dearmor "$REPO_KEY_FPR_CADDY" || rc=$?
  if (( rc == 0 )); then
    repo_add caddy /etc/apt/sources.list.d/caddy-stable.list \
      "deb [signed-by=$KEYRING_DIR/caddy-stable.gpg] https://dl.cloudsmith.io/public/caddy/stable/deb/debian any-version main"
  elif (( rc == 2 )); then die "the web server (Caddy) cannot be installed from its repository with this release"
  elif have caddy; then error "could not download the Caddy repo key; the installed Caddy stays as it is"
  else die "could not download the Caddy repo key (dl.cloudsmith.io); check the network and run the installer again"; fi

  # Knot DNS – repo CZ.NIC (catalog zones + change of ownership)
  rc=0; fetch_key https://pkg.labs.nic.cz/gpg "$KEYRING_DIR/cznic-labs-pkg.gpg" binary "$REPO_KEY_FPR_CZNIC" || rc=$?
  if (( rc == 0 )); then
    repo_add knot-dns /etc/apt/sources.list.d/cznic-knot-dns.list \
      "deb [signed-by=$KEYRING_DIR/cznic-labs-pkg.gpg] https://pkg.labs.nic.cz/knot-dns $OS_CODENAME main"
  elif (( rc == 1 )); then error "could not download the Knot (CZ.NIC) repo key"; fi

  # Rspamd – official repo
  if dns_only; then info "dns-only: no Rspamd repository"
  else
    rc=0; fetch_key https://rspamd.com/apt-stable/gpg.key "$KEYRING_DIR/rspamd.gpg" dearmor "$REPO_KEY_FPR_RSPAMD" || rc=$?
    if (( rc == 0 )); then
      repo_add rspamd /etc/apt/sources.list.d/rspamd.list \
        "deb [signed-by=$KEYRING_DIR/rspamd.gpg] https://rspamd.com/apt-stable/ $OS_CODENAME main"
    elif (( rc == 1 )); then error "could not download the Rspamd repo key"; fi
  fi

  # PHP – Ondřej Surý, always from packages.sury.org (Ubuntu and Debian); no PPA.
  if dns_only; then info "dns-only: no PHP repository"
  elif [[ $DRY_RUN == 1 ]]; then info "[dry-run] repo packages.sury.org"
  else
    rc=0; sury_keyring || rc=$?
    if (( rc == 0 )); then
      repo_add php-sury /etc/apt/sources.list.d/php-sury.list \
        "deb [signed-by=/usr/share/keyrings/deb.sury.org-php.gpg] https://packages.sury.org/php/ $OS_CODENAME main"
    elif (( rc == 2 )); then die "PHP cannot be installed from its repository with this release"
    else error "could not install the packages.sury.org key"; REPO_MISSING="${REPO_MISSING:-} php-sury"; fi
  fi

  apt_update || error "final apt update reported errors (details in $PHPANEL_LOG_FILE)"
  fact_set REPO_MISSING "${REPO_MISSING:-}"
  if [[ -n ${REPO_MISSING:-} ]]; then warn "repos without support for $OS_CODENAME:${REPO_MISSING}"; fi
}
