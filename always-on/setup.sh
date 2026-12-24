#!/usr/bin/env bash
# A machine that stays up unattended: never sleeps, reboots itself after a freeze or a kernel crash,
# and powers back on where the hardware allows. Enable with "+always-on" in
# ~/.config/dotconfig/modules; always-on/check.sh verifies it. See always-on/README.md.
source "${DOTCONFIG:-$HOME/dotconfig}/lib/dot.sh"

if [[ $(dot_os) != linux || ! -d /run/systemd/system ]]; then
  dot_warn "always-on needs Linux with systemd; skipped"
  exit 0
fi
here="$DOTCONFIG/always-on"
failed=0

# put <source> <destination>: root-owned copy; sets changed=1 when it differed.
put() {
  changed=0
  cmp -s "$1" "$2" && return 0
  changed=1
  dot_log "install $2"
  dot_run sudo install -D -m 644 "$1" "$2" || failed=1
}

put "$here/etc/sleep/50-always-on.conf" /etc/systemd/sleep.conf.d/50-always-on.conf
put "$here/etc/logind/50-always-on.conf" /etc/systemd/logind.conf.d/50-always-on.conf
# A reload, not a restart: restarting logind can end a graphical session.
[[ $changed == 1 ]] && { dot_run sudo systemctl reload systemd-logind || dot_warn "logind settings apply after a reboot"; }
# systemd's own loader, as at boot: procps' sysctl fails on the keys marked optional.
put "$here/etc/sysctl/50-always-on.conf" /etc/sysctl.d/50-always-on.conf
[[ $changed == 1 ]] && { dot_run sudo /usr/lib/systemd/systemd-sysctl /etc/sysctl.d/50-always-on.conf || failed=1; }
if [[ -d /etc/NetworkManager ]]; then
  put "$here/etc/networkmanager/50-always-on.conf" /etc/NetworkManager/conf.d/50-always-on.conf
  # Settings only. A full reload also rewrites /etc/resolv.conf, dropping Tailscale's DNS where no
  # systemd-resolved manages it. Applies when a Wi-Fi connection next comes up.
  if [[ $changed == 1 ]] && systemctl is-active --quiet NetworkManager; then
    dot_run sudo nmcli general reload conf || failed=1
  fi
fi

# The hardware watchdog. Some distros blacklist its driver, and modules-load.d honours that, so a
# unit loads it by name instead. softdog is the fallback: it cannot catch a dead CPU.
if [[ ! -e /dev/watchdog0 && $DOT_DRY_RUN != 1 ]] && ! systemd-detect-virt --quiet --container; then
  for driver in iTCO_wdt sp5100_tco softdog; do
    sudo modprobe "$driver" 2>/dev/null || continue
    sleep 1
    if [[ -e /dev/watchdog0 ]]; then
      dot_log "watchdog driver: $driver"
      unit=$(mktemp)
      cat >"$unit" <<UNIT
[Unit]
Description=Load the watchdog driver ($driver)
DefaultDependencies=no
Before=sysinit.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/env modprobe $driver

[Install]
WantedBy=sysinit.target
UNIT
      put "$unit" /etc/systemd/system/watchdog-driver.service
      rm -f "$unit"
      sudo systemctl daemon-reload
      sudo systemctl enable --quiet watchdog-driver.service || failed=1
      break
    fi
    sudo modprobe -r "$driver" 2>/dev/null
  done
  [[ -e /dev/watchdog0 ]] || dot_warn "no watchdog device: a hard freeze will need a manual reset"
fi
put "$here/etc/system/50-always-on.conf" /etc/systemd/system.conf.d/50-always-on.conf
[[ $changed == 1 ]] && dot_run sudo systemctl daemon-reexec

# Power-on alarm: covers a machine that ends up off, where the firmware wakes from the clock.
if [[ -e /sys/class/rtc/rtc0/wakealarm ]] && dot_have rtcwake; then
  units_changed=0
  for u in rtc-wake.service rtc-wake.timer; do
    put "$here/units/$u" "/etc/systemd/system/$u"
    [[ $changed == 1 ]] && units_changed=1
  done
  [[ $units_changed == 1 ]] && dot_run sudo systemctl daemon-reload
  systemctl is-enabled --quiet rtc-wake.timer 2>/dev/null ||
    dot_run sudo systemctl enable --now rtc-wake.timer || failed=1
else
  dot_warn "no wakeable hardware clock; only the firmware's power-loss setting can power this on"
fi

# User services (T3 Code, rootless Docker) start at boot and outlive logout.
if [[ $(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null) != yes ]]; then
  dot_run sudo loginctl enable-linger "$(id -un)" || failed=1
fi
if systemctl cat tailscaled.service >/dev/null 2>&1; then
  systemctl is-enabled --quiet tailscaled || dot_run sudo systemctl enable --now tailscaled || failed=1
fi
exit "$failed"
