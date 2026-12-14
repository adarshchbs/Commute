# Commute

Commute keeps an Apple silicon MacBook awake on battery when you close the lid. The display turns off while local processes, containers and network requests can continue. You can pause automatic activation from the menu bar.

**Experimental.** Commute requires an Apple silicon MacBook with a compatible lid-angle sensor and three battery temperature sensors. Sensor availability varies by model and macOS version.

Use a stable, ventilated surface. Running a Mac inside a closed bag can trap heat. Apple’s [10–35°C operating range](https://support.apple.com/en-ie/102336) describes the surrounding air. Commute’s battery sensors cannot measure that air or guarantee safe operation in a bag.

## Install from source

Use Xcode with Swift 6 and the macOS SDK. Run the commands below from your usual desktop account with the lid open. Review the helper and installer before granting administrator access. The build uses Apple frameworks and signs the app locally.

```sh
git clone https://github.com/adarshchbs/Commute.git
cd Commute
./build.sh
sudo ./Helper/install.sh
./install-menu.sh
```

The build runs the helper simulations and Swift tests. The installer checks for compatible sensors before starting the system service. The menu lives in `~/Applications/Commute.app` and starts at login. The system service runs independently of the menu.

## Use

1. Turn on Low Power Mode for battery power in System Settings → Battery. Disconnect the charger and connect to Wi-Fi or a hotspot.
2. Click the laptop icon in the menu bar. Check for **Ready for lid close** and set the limits.
3. Close the lid normally. The shortest limit wins. Opening the lid restores normal sleep.

| Sleep condition | Default | Menu range |
| --- | --- | --- |
| Time closed | 2 hours | 5–120 minutes |
| Battery reserve | 50% | 30–90%, in 5-point steps |
| Hottest monitored battery sensor | 35°C | 30–35°C |

The reserve is the charge you want left when the Mac sleeps. At or below that percentage, the helper declines to start a new session. Reset restores the three defaults and leaves the switch alone. **Quit Menu** closes the interface. To pause automatic activation, turn off the switch.

The helper also ends the session if macOS reports elevated thermal pressure, a required sensor or setting becomes unavailable, the desktop user changes, the charger connects, or Low Power Mode turns off. The trigger works offline and on any network. You still need cell coverage for online work.

## Verify and troubleshoot

Test on a desk first. Close the lid for a minute and reopen. The log should show a session start followed by normal sleep restoration. Closing the lid too fast can put the Mac to sleep before the helper takes over.

```sh
./build/Tests --live
tail -20 /var/log/local.commute-sleep.log
launchctl print system/local.commute-sleep
```

The helper temporarily sets the system-wide `pmset disablesleep` flag as the hinge passes 45°. It releases the flag after five seconds if closure is interrupted. A root-owned marker records an active override. A watchdog terminates a stalled active loop after ten seconds so launchd can restart it and attempt recovery. System failures can still leave sleep disabled. If that happens, open the lid and run `sudo pmset -a disablesleep 0`.

## What gets installed

- The SwiftUI app reads helper status and local session history. It writes a fixed-length preferences record to `/Library/Application Support/local.commute-sleep/limits`. The installing user owns the file in a root-owned directory.
- The privileged helper in `/Library/PrivilegedHelperTools/local.commute-sleep` validates the record and only activates for that desktop user. It reads the hinge, power and temperature sensors, and calls `/usr/bin/pmset`.
- The system daemon and login agent are `/Library/LaunchDaemons/local.commute-sleep.plist` and `~/Library/LaunchAgents/local.commute-menu.plist`.
- The local session log records UTC timestamps, charge, temperature, power and lid state. The app and helper make no network requests. If you report a bug, remove identifying details and timestamps before sharing log excerpts.

## Remove

Open the lid and run from this checkout.

```sh
./remove-menu.sh
sudo ./Helper/uninstall.sh
```

The menu removal script moves the app to the Trash. The helper removal script leaves the settings and log on disk.

## License

[MIT](LICENSE) © 2026 adarshchbs
