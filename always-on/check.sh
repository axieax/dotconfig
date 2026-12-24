#!/usr/bin/env bash
# Report whether this machine will stay up and come back by itself. Changes nothing; exits 1 on a
# FAIL. Run it after a reboot, which is when the watchdog and the units prove themselves.
fails=0
ok() { printf 'OK    %s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
expect() { if [[ $2 == "$3" ]]; then ok "$1: $2"; else bad "$1: ${2:-unknown}, expected $3"; fi; }

can=$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend 2>/dev/null)
case $can in
  *'"no"'* | *'"na"'*) ok "sleep: disabled" ;;
  *) bad "sleep: logind answers ${can:-nothing} to CanSuspend" ;;
esac
lid=$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandleLidSwitch 2>/dev/null)
expect "lid close" "$lid" 's "ignore"'
expect "reboot after a kernel panic" "$(sysctl -n kernel.panic 2>/dev/null)" 10
expect "user services at boot (linger)" "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" yes

dev=$(systemctl show -p WatchdogDevice --value)
usec=$(systemctl show -p RuntimeWatchdogUSec --value)
name=$(cat /sys/class/watchdog/watchdog0/identity 2>/dev/null)
if [[ -n $dev && $usec != 0 && $usec != infinity ]]; then
  if [[ $name == "Software Watchdog" ]]; then
    warn "watchdog: software only ($usec); a dead CPU will not reset"
  else
    ok "watchdog: ${name:-$dev}, $usec"
  fi
else
  bad "watchdog: systemd is not driving one (device: ${dev:-none})"
fi

if systemctl is-active --quiet rtc-wake.timer; then
  alarm=$(cat /sys/class/rtc/rtc0/wakealarm 2>/dev/null)
  if [[ -n $alarm ]]; then ok "power-on alarm: armed"; else warn "power-on alarm: timer runs but no alarm is set"; fi
else
  warn "power-on alarm: not running"
fi
if lsblk -rno TYPE 2>/dev/null | grep -qx crypt; then
  warn "disk encryption: an unattended boot may stop at the passphrase prompt"
fi
warn "firmware: cannot be read from here; set 'restore on AC power loss' to on if the BIOS has it"
exit $((fails > 0))
