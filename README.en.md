<p align="center"><img src="docs/icon.png" width="128" alt="PhoneMode icon"></p>

<h1 align="center">PhoneMode（远程模式）</h1>

<p align="center">Control your Mac from your phone, with the screen filling it just right.</p>

<p align="center">When you control a Mac remotely, PhoneMode resizes its screen to match the device you're using: big enough text on a phone, no black bars on a computer.<br>A free, open-source Mac menu bar app.</p>

<p align="center"><a href="#install">Install</a> · <a href="README.md">中文</a></p>

Control a computer from your phone and the wide landscape screen shrinks into a tall portrait phone. The text is too small to read. Control a computer with an ultrawide monitor from a laptop and you get black bars above and below, with a thin strip in the middle. Remote desktop apps change the resolution on their own, and you can't turn that off.

PhoneMode creates a virtual display as the main screen, sized for the device you're controlling from:

- **Sized for your device**: pick your phone by brand and model, and the screen fills everything below the status bar. For a computer, pick a 13-inch laptop or a 27-inch monitor, and the screen fills it with no black bars
- **Follows UU Remote**: turns on when NetEase UU Remote connects. After it disconnects, the remote screen stays so the next connection needs no switching; your original resolution comes back as soon as someone uses the mouse, keyboard or unlocks the Mac locally
- **Works alongside your tools**: no conflicts with Crisp, BetterDisplay or other virtual display tools, since PhoneMode quits them while it's on and reopens them afterward. With Mos or another smooth-scrolling tool, Scroll Speed still works and your own mouse keeps its smoothing
- **Fine-tune on the fly**: drag Display Size to scale everything, change Screen Height on its own, or set how fast swiping on your phone scrolls with Scroll Speed
- **Presets**: save a size as a preset and switch to it with one click. Switching between phone and computer doesn't drop the remote session

<p align="center"><img src="docs/remote-diagram.jpg" width="100%" alt="The Mac screen shown at the phone's aspect ratio, filling the whole phone screen"></p>

## Usage

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png"><img src="docs/screenshot-light.png" width="300" alt="The menu bar panel: switch, device, display size, screen height, scroll speed and presets"></picture></p>

1. Click the line-chart icon in the menu bar to open the panel. A hollow box means off; a filled box means on
2. Under "Device", pick what you're controlling from: your phone model, or a laptop or monitor
3. "Follow UU Remote" is on by default, so PhoneMode switches as soon as UU connects. You can also use the switch at the top
4. If the text is too big or too small, drag "Display Size". If something covers the bottom of the screen, click − next to "Screen Height"
5. If swiping on your phone scrolls too fast or too slow, adjust "Scroll Speed": click the number to type a value, or click − or + to change it by 5%. 100% is UU's own speed. Smooth-scrolling tools like Mos speed it up a lot, so try around 25%. The first time, allow Accessibility in System Settings
6. When it looks right, click "New Preset" to save it. Double-click a preset to rename it; right-click to overwrite it with the current size or delete it
7. Click "Quit" or press ⌘Q to restore your displays

## Install

Download `PhoneMode-<version>.dmg` from [Releases](https://github.com/cyanext/PhoneMode/releases), open it and drag 远程模式 (PhoneMode) into Applications. The first time you open it, macOS says it can't verify the developer. Go to System Settings › Privacy & Security and click "Open Anyway" at the bottom.

Requires macOS 12 or later, on Apple silicon or Intel. The interface follows your system language: Chinese or English. When a new version is out, PhoneMode tells you, and clicking "Update" downloads and installs it. If the remote screen is on, it asks whether to update now (restoring your resolution first and reopening afterward) or wait until the remote screen is off.

## What it changes on your Mac

- The resolution change is temporary. When PhoneMode turns off or quits, your displays go back to normal, and the resolution you chose in System Settings is never changed
- When Scroll Speed isn't 100%, PhoneMode needs Accessibility permission. It only adjusts scrolling sent by UU Remote; your own mouse and trackpad aren't affected
- The only network access is a daily check for new versions on GitHub: a single request with no information about your Mac

## Build from source

Requires the Xcode command line tools:

```bash
make install
```

## License

[MIT](LICENSE)
