# AutoClicker (by Adasoon)

A tiny, lightweight auto clicker for macOS, inspired by TinyTask. It is a native Swift app with a floating window and a global hotkey, and it runs no background services.

> The app's interface is currently in Czech.

## Features

- **Floating window** that stays on top of other apps, including full-screen ones
- **Global hotkey** (default **F6**) to start or stop clicking at the current cursor position. It works even when another app is in focus, and you can rebind it to any key or modifier combination.
- **Speed slider** from 5 ms to 5 s between clicks (shown as clicks per second too). You can also type an exact value.
- **Random interval**: adds a random ± offset to every click delay, so the clicking looks less robotic
- **Left or right** mouse button
- **Menu bar icon** that turns red while clicking, with Start/Stop, Show/Hide window and Quit
- Never clicks inside its own window, so the Start button can be clicked safely with the mouse
- Remembers your settings between launches

## Requirements

- macOS 13 Ventura or later (Apple Silicon or Intel)
- Xcode Command Line Tools, installed with `xcode-select --install`

## Build and install

```bash
git clone https://github.com/adabrzo/Autoclicker-for-mac-by-adasoon.git
cd Autoclicker-for-mac-by-adasoon
./build.sh
```

You can also just double-click **`Build.command`** in Finder.

The script compiles the app, signs it and installs it to `/Applications` as **AutoClicker (by Adasoon)**. After that, you can launch it from Spotlight (⌘ Space, then type “AutoClicker”).

### Code signing

On the first build, the script creates a self-signed certificate named **“Adasoon Code Signing”** in your login keychain. macOS may ask for your password to trust it. If you see a prompt that codesign wants to access the key, click **Always Allow**.

A stable signature means macOS treats every rebuild as the same app, so you only grant the Accessibility permission once. If creating the certificate fails, the script falls back to ad-hoc signing. The app still works, but you will need to re-enable the permission after every rebuild.

## Permissions

macOS only lets an app send mouse clicks if it has the **Accessibility** permission. On first launch, open **System Settings → Privacy & Security → Accessibility** and turn on **AutoClicker (by Adasoon)**. The app shows a banner with a shortcut to that page until you do.

## Usage

1. Move the mouse to where you want to click.
2. Press your hotkey (default **F6**). On MacBook keyboards, you may need **fn + F6**, or you can set a different hotkey with the **Změnit** (Change) button.
3. Press the hotkey again to stop.

## Project structure

```
Sources/main.swift   the whole app (SwiftUI + AppKit)
build.sh             builds, signs and installs the .app
Build.command        double-clickable wrapper for build.sh
AppIcon.icns         app icon
```

## Roadmap

- Macro recording and playback
- Keyboard press automation

## Disclaimer

Using auto clickers in online games or services may violate their terms of service. You are responsible for how you use this tool.

## License

[MIT](LICENSE) © 2026 adabrzo (Adasoon)
