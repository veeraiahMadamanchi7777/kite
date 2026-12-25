# Putting Kite on the iPhone

Nothing here has been done yet. Kite needs your yes first.

Kite can't tap in other apps by itself, because iPhone apps aren't allowed to. A free helper called
[iCTRL](https://github.com/OpenMinis/iCTRL) does the tapping. Kite talks to it inside the phone only.

## What gets installed

| App | What it does |
|---|---|
| Kite | Listens, talks, decides |
| iCTRLUITests-Runner | The helper that taps and scrolls |
| iCTRL | Starts the helper, and gets it going again after a restart without the Mac |

## Free or paid Apple account

| | Free Apple ID | Paid developer account |
|---|---|---|
| Reinstall | Every 7 days | About once a year |
| Apps installed this way | 3 at most, which is exactly the three above | No such limit |

With a free account there's no room for SideStore, so the weekly reinstall is done from the Mac.

## Steps

1. On the iPhone: Settings → Privacy & Security → Developer Mode → on, then restart.
2. Connect the iPhone to the Mac with a cable, and install the three apps from Xcode.
3. On the iPhone: Settings → General → VPN & Device Management → trust your certificate.
4. Open iCTRLUITests-Runner. Enter your passcode if asked, and allow notifications and local network.
5. In Kite: enter your Claude key, then tap **Connect helper**. Allow it only if both show the same code.
6. "Hey Kite": Settings → Accessibility → Vocal Shortcuts → add **Start Kite**, and say "Hey Kite" three times.

## After the iPhone restarts

The helper stops. Open iCTRL, remount the developer image if it asks (it needs Wi-Fi and the free
LocalDevVPN app), then tap **Start Server**. Until then Kite says the helper isn't running.

## Keep in mind

While the helper is running, anything holding its key can control the phone. Keep its visibility on
**this device only**, and remove any connection you don't recognise in the iCTRL app.
