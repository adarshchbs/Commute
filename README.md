<img src="Resources/Commute.svg" width="92" alt="Commute app icon">

# Commute

[![macOS build](https://github.com/adarshchbs/Commute/actions/workflows/macos.yml/badge.svg)](https://github.com/adarshchbs/Commute/actions/workflows/macos.yml)
[Releases](https://github.com/adarshchbs/Commute/releases) · [Test coverage](docs/Testing.md) · [MIT license](LICENSE)

Commute keeps an Apple silicon MacBook awake on battery when you close the lid. The display turns off while local processes, containers and network requests can continue. You can pause automatic activation from the menu bar.

<p><img src="docs/ready.png" width="344" alt="Commute ready for lid close, with battery readings and three sleep limits"> <img src="docs/paused.png" width="344" alt="Commute paused in dark mode with a 35% reserve"></p>

*Native menu views with sample readings.*

**Beta.** Commute requires macOS 14 or later and an Apple silicon MacBook with a compatible lid-angle sensor and readable battery temperature keys. Sensor availability varies by model and macOS version.

Use a stable, ventilated surface. Running a Mac inside a closed bag can trap heat. Apple’s [10–35°C operating range](https://support.apple.com/en-ie/102336) describes the surrounding air. Commute’s battery sensors cannot measure that air or guarantee safe operation in a bag.

## Installation

For packaged releases, get the arm64 `.pkg` from [GitHub Releases](https://github.com/adarshchbs/Commute/releases). Keep the lid open and run the installer from your desktop account. It checks the sensors before installing the app in `/Applications`, sets up the privileged helper and starts the menu at login. If no package is listed, use the source build below.

### Install from source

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

1. Disconnect the charger and connect to Wi-Fi or a hotspot.
2. Click the ringed planet in the menu bar. Its color follows the menu bar appearance. Check for **Ready for lid close** and set the limits.
3. Close the lid normally. Once the lid switch confirms closure, Commute turns on Low Power Mode for battery power and checks that macOS applied it. The menu shows the current mode, so **Off** before closure is fine. If activation fails, Commute releases the sleep override.

Opening the lid or reaching a limit ends the session. Commute restores your previous battery mode if it changed it, leaves any later manual change in place and never changes the charger profile. A partial closure does not switch modes.

| Sleep condition | Default | Menu range |
| --- | --- | --- |
| Time closed | 2 hours | 5–240 minutes |
| Battery reserve | 50% | 30–90%, in 5-point steps |
| Highest battery reading | 35°C | 30–40°C, in 1°C steps |

The reserve is the charge you want left when the Mac sleeps. At or below that percentage, the helper declines to start a new session. Reset restores the three defaults and leaves the switch alone. **Quit Menu** closes the interface. To pause automatic activation, turn off the switch.

Commute uses the highest of the SMC battery readings `TB0T`, `TB1T` and `TB2T`. Some readings may be aggregates. Commute ends the session as soon as any reading reaches the cutoff. The default stays at 35°C. To select a higher cutoff, update both the menu and the helper.

The helper also ends the session if macOS reports Serious or Critical thermal pressure, settings become invalid, the desktop user changes, the charger connects, or Low Power Mode turns off. The trigger works offline and on any network. You still need cell coverage for online work.

## Automatic cooling during a session

At **Fair** thermal pressure, work continues. On a compatible two-fan Mac with automatic fan control, the helper requests maximum speed from both fans. There is no separate cooling timeout. After ten continuous seconds at Nominal the helper returns control to macOS. Opening the lid or ending the session also restores automatic control. The original timer, reserve and battery temperature cutoff stay in effect.

**Serious** or **Critical** pressure ends the session immediately, even below the battery cutoff. Unknown thermal states also end the session. If the boost is unavailable, the helper leaves the current fan controller alone. If fan feedback fails, the helper tries to restore automatic control. A failed restoration ends the session and the helper retries recovery on restart.

These controls cannot measure airflow or make an enclosed bag safe. Use a ventilated surface.

## Pre-cool

On a ventilated desk, open the lid past 50° and choose **3 min** or **6 min** under **Pre-cool**, then click **Start**. The menu defaults to **6 min** at launch. The fans can get loud. Commute asks both fans for their hardware-reported maximum speed for the selected duration. Older helpers support only three minutes. Compare **Pack temp** with the starting reading. The countdown shows the time left and the speed of the slower fan. Cooling depends on the workload and the surrounding air. A cooler starting temperature cannot make a closed bag safe.

Choose **Stop** to return control to macOS early. Closing the lid to 50° or less, elevated thermal pressure, a sensor error, or reaching your reserve on battery also ends the boost. The helper enforces the timer even if you quit the menu. Pre-cool works on battery or AC and runs independently of the automatic lid switch. It leaves workloads, power profiles and sleep settings alone. Normal session checks still apply when you close the lid.

This experimental feature uses undocumented AppleSMC controls. The row appears only with a compatible two-fan controller and an updated helper. Commute checks both fans are in automatic mode before starting. Avoid running another fan controller at the same time. If restoration fails, keep the lid open, check the log, and restart the Mac if necessary.

## Phone access and Wi-Fi recovery

Join the travel hotspot before leaving other Wi-Fi coverage. With **Monitor internet & T3** enabled, open the menu and wait for an internet result and a positive relay count. Open a thread from the phone to confirm end-to-end access. The Mac can verify its own server and Cloudflare connections, but it cannot verify the phone’s sign-in, mobile coverage or rendered thread.

The menu checks IPv4 and IPv6 separately. For each available route it requests Apple’s small HTTPS connectivity page. If that fails it checks Cloudflare’s connectivity endpoint over the same protocol. Commute verifies the address family of the connection. It also checks the local T3 server and the T3-owned Cloudflare connector’s readiness endpoint. A working relay can coexist with an IPv4 outage.

Checks run at launch, while viewing the panel and during closed sessions. Enable **Keep checking while awake** to continue outside sessions with the panel closed. Healthy checks run about every 20 seconds in the panel or a session and every minute in the background. Failures prompt faster checks. Checks do not wake the Mac.

**Log** opens `~/Library/Logs/Commute-connection.log`. It records status changes and periodic samples with UTC timestamps. Each line identifies the context (`session`, `menu`, `awake` or `launch`). The app keeps one previous 8 MiB file with the suffix `.1`. Neither file contains network names, addresses or credentials.

- `ipv4=timeout/timeout ipv6=ok` means both IPv4 probes timed out while IPv6 succeeded.
- `dns/ok` means the first lookup failed but the second site responded. `absent` means macOS reported no route for the protocol. A single-protocol network can be healthy.
- `server=true edges=0` means T3 answered locally but had no ready relay connections. `unknown` means Commute could not verify the count.
- Treat gaps as unobserved time. Short outages can occur between samples. These checks cannot diagnose the phone’s cellular signal or prove which network caused a failure.

**Retry saved Wi-Fi if disconnected** works only during a closed session when Wi-Fi is powered on, the link is down and no network route remains. Commute checks for a nearby saved WPA2 or WPA3 network and retries with increasing delays, up to one minute between attempts. It ranks matching profiles by signal strength and can try any matching saved network. Forget networks you no longer trust. macOS handles credentials.

Commute never requests Location Services. macOS may hide nearby network names. When Commute cannot verify a match, it logs `auto-join-only` and leaves reconnection to macOS. Enable **Auto-Join** in Wi-Fi settings for trusted networks you want the Mac to rejoin. Monitoring continues either way.

All three options are off by default on new installations. Keep the menu running. The monitor does not change a working association, restart T3, replace a tunnel or prevent sleep. Sleep, thermal pressure and loss of mobile service can interrupt remote access. Keep the Mac ventilated.

## Verify and troubleshoot

Test on a desk first. Close the lid for a minute and reopen. The log should show a session start followed by normal sleep restoration. Closing the lid too fast can put the Mac to sleep before the helper takes over.

```sh
./build/Tests --live
tail -20 /var/log/local.commute-sleep.log
launchctl print system/local.commute-sleep
```

The hinge angle predicts an upcoming closure. Once macOS confirms the lid is shut, the helper relies on the separate lid switch. An active session retries missing sensor readings for up to two seconds. A single deadline covers the gap, even if a different reading fails. A valid cutoff still ends the session immediately. The helper logs recovery or the reason it stopped. It never starts a session with missing readings. The helper temporarily sets the system-wide `pmset disablesleep` flag as the hinge passes 45°. It releases the flag after five seconds if closure is interrupted. A root-owned marker records the active override and any battery mode that needs restoration after a restart. A watchdog terminates a stalled active loop after ten seconds so launchd can restart it and attempt recovery. System failures can still leave sleep disabled. If that happens, open the lid and run `sudo pmset -a disablesleep 0`.

## What gets installed

- The SwiftUI app reads helper status and local session history. It writes a fixed-length preferences record to `/Library/Application Support/local.commute-sleep/limits`. The installing user owns the file in a root-owned directory.
- The privileged helper in `/Library/PrivilegedHelperTools/local.commute-sleep` validates the record and only activates for that desktop user. It reads the hinge, power and temperature sensors, and calls `/usr/bin/pmset`. Pre-cool accepts start and stop through an owner-only pipe next to the limits file. The helper records a recovery marker before changing fan modes and reverts both fans on restart.
- The system daemon and login agent are `/Library/LaunchDaemons/local.commute-sleep.plist` and `~/Library/LaunchAgents/local.commute-menu.plist`.
- The local session log records UTC timestamps, charge, temperature, power and lid state. The menu checks GitHub for releases daily unless you turn off **Check daily**. The update request contains no sensor data or session history. The helper makes no network requests. The optional menu connection check contacts Apple and, on failure, Cloudflare as described above. If you report a bug, remove identifying details and timestamps before sharing log excerpts.

## Updates

**Check for Updates** checks immediately. The menu offers newer beta versions and verifies the downloaded installer against a pinned public key before opening macOS Installer. macOS asks for administrator approval. The app never installs a privileged update silently. See [release and signing instructions](docs/Releasing.md).

## Remove

Open the lid and run from this checkout.

```sh
./remove-menu.sh
sudo ./Helper/uninstall.sh
```

The menu removal script moves the user-local source build to the Trash. For a package installation also move `/Applications/Commute.app` to the Trash in Finder. The helper removal script leaves the settings and log on disk.

## License

[MIT](LICENSE) © 2026 adarshchbs
