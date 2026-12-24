#!/usr/bin/env bash
# Disk quotas of the hosting accounts [29]: switches the per-user quotas of / on and keeps them on when the server starts with another kernel.
# Ubuntu 24.04 ships the quota module (quota_v2) in linux-modules-extra-<kernel>, which a cloud or virtual kernel does not bring by itself:
# the package is installed for every kernel on the disk, and the matching meta package, so the next kernels bring it along.
#   quota-on.sh --install   from the installer: switch quotas on for the first time (writes the mount option in /etc/fstab)
#   To keep quotas off on purpose: touch /etc/phpanel/quota.off; systemctl start phpanel-quota   (Repair on the Health page takes the file away again)
#   quota-on.sh             from phpanel-quota.service (after every start, every few hours and after an update): repairs what was switched on before
# What it found is left in /run/phpanel-quota/state (key=value) for the Health page. A server that cannot have quotas is not an error.
set -uo pipefail
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
FSTAB=${PHPANEL_FSTAB:-/etc/fstab}
BACKUP=${PHPANEL_FSTAB_BACKUP:-/var/lib/phpanel/fstab.bak}
STATE_DIR=${PHPANEL_QUOTA_STATE:-/run/phpanel-quota}
WANTED=${PHPANEL_QUOTA_WANTED:-/etc/phpanel/quota.on}   # the administrator asked for quotas on the Health page
OFF=${PHPANEL_QUOTA_OFF:-/etc/phpanel/quota.off}         # the owner keeps quotas off
ASKED=${PHPANEL_QUOTA_ASKED:-/var/lib/phpanel/quota-asked}   # kernels the package archive had no module for; asked again after a week
CONTAINER=${PHPANEL_CONTAINER:-/run/systemd/container}
MODULES=${PHPANEL_MODULES:-/lib/modules}
BOOT=${PHPANEL_BOOT:-/boot}
OPTS='usrjquota=aquota.user,jqfmt=vfsv1'
RUNNING=$(uname -r)

is_on() { local q; q=$(quotaon -up / 2>/dev/null); [[ $q == *'user quota on'*'is on'* ]]; }   # quotaon -p has a status of its own
in_fstab() { grep -qE '^[^#]\S*\s+/\s+ext4\s+\S*usrjquota' "$FSTAB"; }

has_module() { # KERNEL: is the quota format there, as a module or built in
  [[ -n $(find "$MODULES/$1/" -name 'quota_v2.ko*' -print -quit 2>/dev/null) ]] && return 0
  grep -qs '/quota_v2\.ko' "$MODULES/$1/modules.builtin" && return 0
  grep -qsx 'CONFIG_QFMT_V2=y' "$BOOT/config-$1"
}

kernels_without() { # the running kernel and every other one that can start, when it has no quota module
  local d k
  has_module "$RUNNING" || echo "$RUNNING"
  for d in "$MODULES"/*/; do
    k=$(basename "$d")
    [[ $k != "$RUNNING" && -e $BOOT/vmlinuz-$k ]] || continue
    has_module "$k" || echo "$k"
  done
}

known() { [[ -n $(apt-cache show --no-all-versions "$1" 2>/dev/null | head -1) ]]; }
present() { [[ $(dpkg-query -W -f '${db:Status-Abbrev}' "$1" 2>/dev/null) == ii* ]]; }

meta_packages() { # the packages that bring the extra modules with every later kernel, for the kernel flavours installed here
  local p rest want
  # the matching package brings the newest kernel with it: not where the owner holds kernels back
  if apt-mark showhold 2>/dev/null | grep "^linux-" >/dev/null; then return 0; fi
  while read -r p; do
    rest=${p#linux-image-}
    case $rest in
      [0-9]*|unsigned-*|extra-*|generic|generic-*) continue ;;   # one version only, or it brings the modules already
      virtual|virtual-*) want=linux-image-extra-$rest ;;
      *) want=linux-modules-extra-$rest ;;
    esac
    if ! present "$want" && known "$want"; then echo "$want"; fi
  done < <(dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'linux-image-*' 2>/dev/null | awk '/^ii/ {print $2}')
}

apt_get() { apt-get -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confold -y --no-install-recommends --no-remove "$@"; }

packages() { # 0 when nothing is missing or everything was installed
  local missing=() list=() meta=() k rc=0
  mapfile -t missing < <(kernels_without)
  # a distribution that ships the module with the kernel itself has no such package
  if ! known "linux-modules-extra-$RUNNING"; then
    (( ${#missing[@]} == 0 )) && return 0
    if [[ $(cat "$ASKED" 2>/dev/null) == "${missing[*]}" && -z $(find "$ASKED" -mtime +7 2>/dev/null) ]]; then return 0; fi
    if apt-get -o DPkg::Lock::Timeout=600 -o APT::Update::Error-Mode=any update >/dev/null 2>&1 && ! known "linux-modules-extra-$RUNNING"; then
      install -d -m 755 "$(dirname "$ASKED")"; echo "${missing[*]}" >"$ASKED"
    fi
  fi
  for k in "${missing[@]}"; do known "linux-modules-extra-$k" && list+=("linux-modules-extra-$k"); done
  if known "linux-modules-extra-$RUNNING"; then mapfile -t meta < <(meta_packages); fi
  if (( ${#list[@]} )); then
    if apt_get install "${list[@]}" || { apt-get -o DPkg::Lock::Timeout=600 update; apt_get install "${list[@]}"; }; then
      apt-mark auto "${list[@]}" >/dev/null   # they leave together with their kernel
    else rc=1; fi
  fi
  if (( ${#meta[@]} )); then
    # the small firmware package satisfies the dependency; the full one is several hundred MB a virtual server has no use for
    if ! present linux-firmware && ! present linux-firmware-minimal && known linux-firmware-minimal; then meta+=(linux-firmware-minimal); fi
    apt_get install "${meta[@]}" || { apt-get -o DPkg::Lock::Timeout=600 update; apt_get install "${meta[@]}"; } || rc=1
  fi
  return $rc
}

switch_on() {
  [[ $(findmnt -no OPTIONS /) == *usrjquota* ]] || mount -o "remount,$OPTS" / || return 1
  # what was written while quotas were off is counted now; the limits in the quota file are kept when it can be read
  if [[ -s /aquota.user ]] && quotacheck -um /; then :; else quotacheck -cum / || return 1; fi
  quotaon -u / || return 1
  systemctl reset-failed quotaon.service quotaon-root.service systemd-quotacheck.service systemd-quotacheck-root.service 2>/dev/null
  return 0
}

keep_in_fstab() {
  in_fstab && return 0
  install -d -m 755 "$(dirname "$BACKUP")"
  cp "$FSTAB" "$BACKUP" || return 1
  awk -v o="$OPTS" '$1!~/^#/ && $2=="/" && $3=="ext4" && $4!~/usrjquota/ {$4=$4","o} {print}' "$BACKUP" >"$FSTAB"
}

state() { # RESULT: on, off, unsupported, notused, container, kept (off on purpose)
  local without next; without=$(kernels_without | tr '\n' ' ')
  # the kernel of the next start is the newest one
  next=$(for k in "$BOOT"/vmlinuz-*; do [[ -e $k ]] && echo "${k##*/vmlinuz-}"; done | sort -V | tail -1)
  if [[ -z $next || $next == "$RUNNING" ]] || has_module "$next"; then next=''; fi
  install -d -m 755 "$STATE_DIR"
  printf 'result=%s\nkernel=%s\nwithout=%s\nnext=%s\n' "$1" "$RUNNING" "${without% }" "$next" >"$STATE_DIR/state.new" && chmod 644 "$STATE_DIR/state.new" && mv -f "$STATE_DIR/state.new" "$STATE_DIR/state"
}

main() {
  local fstype; fstype=$(findmnt -no FSTYPE / 2>/dev/null)
  if [[ $(cat /etc/phpanel/role 2>/dev/null) == dns-only ]]; then return 0; fi
  if [[ $fstype != ext4 ]]; then state unsupported; return 0; fi
  if [[ -e $OFF ]]; then ! is_on || quotaoff -u /; state kept; echo "disk quotas are kept off ($OFF)"; return 0; fi
  if [[ -e $CONTAINER ]] && ! is_on; then state container; return 0; fi
  if [[ ${1:-} != --install ]] && ! in_fstab && [[ ! -e $WANTED ]] && ! is_on; then state notused; return 0; fi
  if ! command -v quotaon >/dev/null; then apt_get install quota || { state off; return 0; }; fi
  # first what this server can do at once, then the packages for the kernels
  if ! is_on && modprobe -q quota_v2; then switch_on && keep_in_fstab; fi
  packages || echo "a kernel package for disk quotas could not be installed; the next try is in a few hours"
  if ! is_on && modprobe -q quota_v2; then switch_on && keep_in_fstab; fi
  if is_on; then state on; echo "disk quotas are on"; else state off; echo "disk quotas are off"; fi
  return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  exec 8>/run/phpanel-quota.lock; flock 8
  main "$@"
fi
