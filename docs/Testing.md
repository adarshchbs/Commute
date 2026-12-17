# Verification

## Automated checks

Run `./Packaging/build-package.sh` and `./Tools/test-install.sh` on Apple silicon. No installer is run. Tests cover the 13 reserve steps, all 48 timer steps and simulated two- and four-hour boundaries, each thermal input, invalid data, reopening, interrupted closure and replay of a closed event. Mock power commands exercise battery-only activation, failed writes, manual changes and recovery using a temporary marker. The Swift suite tests the settings format, log parsing, release ordering, package modification and reuse of a signature with a different version. The build checks the deployment target, expands the package, validates both executables and tests launch-agent generation with a temporary home.

Simulated session tests cover sustained Fair pressure below the pack cutoff, Nominal recovery, repeated pressure changes and immediate Serious or Critical release. No physical overheating test was performed. Simulated fan tests cover the per-fan maximum, stalled fans, a busy controller, invalid sensors, both the 180- and 360-second deadlines, reserve, thermal pressure, hinge movement and partial failures during boost and restoration. The Swift tests verify the command pipe with and without a reader.

The connection tests simulate a 51-second route loss, recovery, an intact Wi-Fi association with a missing route, disabled retries, an inactive session, failed HTTPS and a relay outage. They also check IPv4-only and IPv6-only failures, single-protocol networks, missing routes, backup probes, unexpected HTTP responses, IPv4-mapped IPv6 peers, local listener selection, log deduplication, recovery and rotation. The installation test checks for location usage keys and a direct CoreLocation dependency. For a live test, launch with both monitoring and retries enabled and no location grant. Verify that the menu shows no permission request and that monitoring continues. During a closed session, a disconnection without a visible saved match should log `auto-join-only`. Check reconnection separately with macOS Auto-Join enabled on a trusted network.

## Physical validation

Use a ventilated desk with the lid open. Save work before sleep tests and have a way to wake the Mac. Record both profiles with `pmset -g custom`. Begin with Automatic on battery, the charger disconnected, and no sleep override from another tool.

- Run `/Library/PrivilegedHelperTools/local.commute-sleep --probe` to check the hinge and all three battery readings. Unsupported devices must stop here.
- On a compatible Mac with automatic fan control, check that **6 min** is selected at launch. Test **Start** with each duration. Check for rising RPM, the initial battery temperature and a countdown. Select **Stop**. Check the log for automatic fan restoration. Verify that the power profiles, limits and sleep override stayed unchanged. A short fan test may produce no measurable battery temperature change.
- Start a small local job. Close the lid normally, wait a minute, reopen, and check for progress and a “Restored normal sleep” entry. Confirm the display powered off in `pmset -g log`.
- Set the timer to five minutes, keep charge above the reserve, and close the lid. Confirm the logged reason is “time limit” and the OS sleep event follows. Reopen after six minutes.
- Set the reserve to the first allowed step below current charge. Choose a time limit long enough to reach that level during ordinary use. After reopening, check for “battery reserve” and an OS sleep event.
- Never heat or cover the machine to force a test. Validate refusal at an already reached temperature if the measured pack is naturally in the supported range. Otherwise use the automated tests. Do not claim a hardware thermal trip from simulation.
- Check for `low-power 1` in the “Closed session started” entry. Compare `pmset -g custom` after reopening to both original profiles. Repeat starting in Low Power Mode and, where available, High Power Mode. Check partial closure leaves both profiles untouched.
- Repeat with the switch off and separately with the charger connected. Each case should leave normal sleep and both profiles unchanged.
- After each case verify the override is off with `ioreg -r -k AppleClamshellState -d 1 | grep SleepDisabled`. If stuck, open the lid and run `sudo pmset -a disablesleep 0`. Restore your usual limits.

## Coverage

One physical Apple silicon MacBook passed the initial close, display-off, network, local workload and reopen test. An open-lid Pre-cool test on one two-fan MacBook verified the boost, speed readings and automatic control after Stop. The full timeout and hinge exit have only been simulated. An earlier build also demonstrated a real software sleep when its hinge reading failed. Regression tests check that loss of angle data alone cannot end a confirmed closed session, while a persistent loss of lid state still ends it. The suite exercises a rotating sequence of sensor errors with an absolute deadline, recovery, and confirmed limits during an outage. Other models, a complete timed sleep, a real battery-triggered sleep and hardware thermal trips remain unverified. Hosted macOS runners exercise builds and simulations only. Before sharing results, omit private identifiers and timestamps.
