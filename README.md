# StayAwake

A tiny macOS menu bar app with two independent switches: one keeps your Mac from sleeping, the other keeps the screen on. Use either one, or both.

### Toggle 1: Stay Awake

Keeps the Mac awake: lid open or closed, idle for any length of time.

```bash
sudo pmset -a disablesleep 1    # On:  never sleep
sudo pmset -a disablesleep 0    # Off: normal sleep
```

### Toggle 2: Keep Screen On

The screen never turns off, on the power adapter **and** on battery. This is the same as setting both **System Settings → Lock Screen → "Turn display off … when inactive"** options to **Never**.

```bash
# On
sudo pmset -c displaysleep 0    # power adapter: display never turns off
sudo pmset -b displaysleep 0    # battery:       display never turns off

# Off: your previous screen-off times are restored, e.g.
sudo pmset -c displaysleep 10
sudo pmset -b displaysleep 2
```

When you turn it on, the app remembers your previous screen-off times and puts them back when you turn it off.

**Closing and opening the lid.** If both switches are on and you close the lid, Keep Screen On switches itself off: the screen goes dark and your timers come back, but Stay Awake keeps the Mac awake. When you open the lid again, Keep Screen On switches itself back on. If Keep Screen On was already off before you closed the lid, it stays off when you open it. If you click the switch yourself while the lid is closed, your choice is kept.

### How the two switches combine

| Stay Awake | Keep Screen On | What happens |
|---|---|---|
| On | On | Never sleeps, and the screen never turns off. Closing the lid turns Keep Screen On off (the Mac stays awake); opening it turns Keep Screen On back on. |
| On | Off | Never sleeps, even with the lid closed. The screen turns off after your timer. |
| Off | On | Lid open: the screen stays on. Lid closed: the Mac sleeps as normal. |
| Off | Off | Normal Mac behavior. |

## Install

Works on macOS 12 or later, on both Apple Silicon and Intel Macs.

1. **Download.** Get `StayAwake.zip` from the [Releases page](https://github.com/<your-username>/StayAwake/releases/latest).
2. **Unzip.** Double-click the zip, then drag `StayAwake.app` into your **Applications** folder.
3. **Open it the first time.** Double-click the app. macOS blocks it with *"Apple could not verify StayAwake…"*, because the app isn't notarized by Apple. To allow it once:
   - Open **System Settings → Privacy & Security**.
   - Scroll down to the message about StayAwake and click **Open Anyway**.
   - Confirm with your password or Touch ID.

   Or do it in Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/StayAwake.app
   ```

   After this it opens normally every time.
4. **Look for the icon.** A ☕ or 🌙 appears in the menu bar at the top right. There's no Dock icon.
5. **Optional: skip the password prompt.** See [Skip the password prompt](#skip-the-password-prompt-optional) below.
6. **Optional: start it at login.** Add StayAwake under **System Settings → General → Login Items**.

## Using it

- **Left-click** the menu bar icon to open the panel. It has two switches, **Stay Awake** and **Keep Screen On**; click either to turn it on or off. They work independently.
- **Right-click** the icon to quit.
- The icon shows the **Stay Awake** switch:
  - ☕ coffee cup: Stay Awake is **On**
  - 🌙 moon: Stay Awake is **Off**
- Hover over the icon to see both switches' states.

The panel closes when you click anywhere outside it.

## Build from source

You need the Swift compiler that ships with Xcode or the Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

This creates two things in this folder:
- `StayAwake.app`: a single app that runs on both Apple Silicon and Intel Macs
- `StayAwake.zip`: the file to upload to GitHub Releases

Open the app with:

```bash
open StayAwake.app
```

Optional:
- Drag `StayAwake.app` into `/Applications`.
- To start it at login, add it under **System Settings → General → Login Items**.

## Skip the password prompt (optional)

Changing the sleep setting needs admin rights, so by default macOS asks for your password each time you flip the toggle.

To skip the prompt, run this once. It lets your user account run `pmset` with sudo without a password, and only `pmset`:

```bash
echo "$(whoami) ALL=(root) NOPASSWD: /usr/bin/pmset" | sudo tee /etc/sudoers.d/stayawake && sudo chmod 440 /etc/sudoers.d/stayawake
```

To undo it and go back to the password prompt:

```bash
sudo rm /etc/sudoers.d/stayawake
```

## Notes

- **Remember to turn it off.** With sleep disabled, your Mac stays awake even with the lid closed, and it can get hot in a bag or drain the battery.
- **The setting persists.** It stays on after you quit the app or restart your Mac, until you turn it off.
- **Screen lock still works** if you lock manually (⌃⌘Q). While Keep Screen On is on, the screen never turns off, so it won't lock by itself.
- **Watch the battery.** With Keep Screen On, the screen stays lit on battery too, which drains it faster.
- **Check the setting from Terminal:**

  ```bash
  pmset -g | grep SleepDisabled
  ```

- **The "Apple could not verify this app" warning is expected.** The app is signed locally rather than notarized by Apple.
- **It's free.** There's no license or subscription.

## Files

- `main.swift`: the whole app (menu bar icon, panel, 3D toggle, `pmset` calls)
- `build.sh`: compiles `main.swift` for both Mac types and packages `StayAwake.app` and `StayAwake.zip`
- `PUSHING.md`: how to put this on GitHub and publish a release
