# always-on

For a Linux machine that runs unattended. Opt in with `+always-on` in
`~/.config/dotconfig/modules`, run `./bootstrap.sh always-on`, reboot, then `always-on/check.sh`.

| If | Then |
| --- | --- |
| the lid closes, or it sits idle | nothing: suspend and hibernate are off |
| the kernel panics or a CPU locks up | it reboots after 10 seconds |
| the whole machine freezes | the watchdog resets it after about a minute |
| it is off, but still has power | a hardware clock alarm turns it on within 15 minutes, if the firmware supports it |
| mains power is lost and returns | only the BIOS can handle this: set "restore on AC power loss" (or similar) to on |

Many consumer laptops lack that BIOS setting. Their battery covers short cuts.

**To keep it off on purpose**, stop the alarm first, or it turns itself back on:
`sudo systemctl stop rtc-wake.timer && sudo rtcwake -m disable && sudo poweroff`.
