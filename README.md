# Sidestick

Control a Mac entirely with a PS5 controller: pointer, clicks, scrolling, typing, speaking, app switching, windows, tabs and volume.
Sidestick is a native menu bar app with no dependencies.

![Every control on one page](docs/guide.png)

## Install

You need macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/sh1ftmaker/sidestick.git && cd sidestick && ./package.sh --install
```

1. Pair the controller: hold **Create** and **PS** until the light flashes, then pick it in System Settings > Bluetooth.
2. Sidestick asks for the Accessibility permission. macOS requires it before an app may move the pointer and press keys.
3. To start it with your Mac, choose **Open at Login** from its menu bar icon.

The app is signed only for the machine that built it, so macOS asks for its permissions again after each new build.
If the switch is already on but nothing moves, remove Sidestick from the list and add it again.

## Pointing

The left stick is slow near the centre and quick at the rim. Hold the rim for long trips across the screen.
Squeeze **L2** to slow down for small targets. The pointer also slows by itself over buttons and links, but not when you sweep past them.
The touchpad works like a small trackpad.

## Typing

Tap △ to open the keyboard. It is the QWERTY layout you already know, in straight columns.
Each stick covers its own half: tilt to move the highlight, then press **✕** or **R2** to type. One stick or the D-pad can also reach every key.

![Typing with suggested words](docs/keyboard-word.png)

The other buttons are printed on the keys they press:

| Button | Key |
| --- | --- |
| □ | Delete |
| △ | Space |
| ☰ (Options) | Return |
| L2 | Shift. Hold it, tap it for one letter, or tap twice to lock |
| L1, R1 | Move the cursor left or right. Add L2 to select |
| L3 | Symbols |
| R3 | Accept the first suggested word |
| ○ | Close |

- For a shortcut, choose ⌘, ⌥ or ⌃ first and then the letter.
- Clicking a one-line text field opens the keyboard for you.
- The keyboard stays off the box you are typing in. It moves when you go to another box, and shrinks a little if space is tight.
- Words come from the dictionary built into macOS. They are off in password fields, and nothing you type is stored or sent.

The design follows a [Microsoft Research study](https://www.microsoft.com/en-us/research/?p=304250) in which first-time users were fastest on a split QWERTY keyboard with one stick for each half.

## Speaking

Hold **△**, wait for the small bump, and talk. Your words appear as you speak. Let go to write them where the cursor is, or press **○** to throw them away.

![Speaking instead of typing](docs/speak.png)

This uses the speech model built into macOS 26 and the Mac's current microphone. The microphone is on only while you hold the button, and the sound never leaves the Mac.
macOS asks for the microphone permission the first time. On older versions of macOS, △ only opens the keyboard. Speaking is off in password fields.

## Commands

Hold **R1**, tilt either stick, let go. Press **✕** instead to repeat a command without closing the wheel, for example Undo.
D-pad left and right turn the page; up and down change the volume.

![The command wheel](docs/wheel-window.png)

## Games

Sidestick steps aside when a game comes to the front, including Windows games running through Wine, and returns when you leave it.
Hold **L3 + R3** at any time to pause or resume it yourself. To choose for a particular app, use **Always Pause in…** in the menu.

If the pointer moves twice as far as it should, or clicks double up, Steam is also turning the controller into a mouse.
Turn off its desktop layout in Steam > Settings > Controller.

## Limits

- Sidestick starts after you log in, so the login screen still needs a keyboard.
- Its overlays cannot appear over the lock screen.
- The PS button belongs to macOS. Create is shared with it: set its actions in System Settings > Game Controllers.

## Code

| Path | What it does |
| --- | --- |
| `Sources/SidestickCore` | The control scheme as pure logic: controller readings in, events out |
| `Sources/Sidestick` | Reads the controller, posts events, draws the overlays |
| `Tests` | Plays scripted controller input and checks what comes out, without touching the real pointer |

`./test.sh` runs the tests. To change the wheel, edit `Sources/SidestickCore/Layout.swift`; for the keyboard, `Sources/SidestickCore/Keyboard.swift`.

## License

[MIT](LICENSE)
