<p align="center"><img src="Icon/icon.png" width="180" alt="Look and Grab icon: an eye with a window in it"></p>

<h1 align="center">Look and Grab</h1>

<p align="center"><b>Look at a screen. Move its windows with your hand.</b><br>
A small Mac menu bar app that uses only the camera and microphone built into your MacBook.</p>

Your head and eyes choose the screen, and your hand does the rest: move windows between screens, resize them, close them, or dictate into a text box, all without touching the keyboard or mouse.

It was made for a desk with several monitors, and it works best there.

## The motions

**Motions start switched off.** Look at a screen and hold your ✋ **flat palm** up to the camera for about a second to turn them on. They go off by themselves after 10 seconds without a motion, or if you hold up your palm for 2 seconds. Looking around, typing and using the mouse do not keep them on. The eye in the menu bar is filled while they are on.

Look at a screen and raise your hand. A **blue frame** shows which screen it thinks you mean.

| Do this | What happens |
|---|---|
| 🤏 **Pinch** thumb and index finger, look at another screen, let go | Moves the window there. Full screen windows stay full screen |
| 🤌 **Pinch with thumb, index and middle finger**, look at a corner of a screen, let go | The window fills that quarter |
| 🤌 **The same, but move your hand** before you let go | Sets any size from that corner. It catches on quarters, thirds and halves |
| 👋 **Slide** your open hand quickly left or right | Goes through every window on that screen, including full screen ones |
| ✊ **Make a fist, then pop it open** 🖐 | Full screen. Do it again to go back |
| ⬆️ **Swipe** your open hand up | Shows all your windows (Mission Control) |
| ⬇️ **Swipe** your open hand down | Closes that view, or minimizes the window |
| ✌️ **Point two fingers up or down** and hold them there | Scrolls that way, faster after a while |
| 🎛 **Pinch and turn** your hand like a knob | Volume. Clockwise is louder |
| ☝️ **Hold up your index finger** for about a second | Finds the text box, clears what is in it and starts dictation |
| 👍 **Then hold a thumbs up** for about a second | Sends what you said, by pressing Return |
| 👏 **Clap twice** | Locks the Mac, a moment after the second clap |
| 🫰 **Snap your fingers twice** | Closes the window. The first snap only marks it with a red frame |

Two keyboard shortcuts:

- **Control + Option + Command + Z** undoes the last move, resize, full screen or minimize. It cannot undo a close.
- **Control + Option + Command + L** turns the app, the camera and the microphone on or off.

## Modes

Say the name with nothing before or after it, or choose it from the menu bar.

- **"Regular mode"** is the app as described above, with no effects. It always starts in this one.
- **"Batman mode"** goes black, and a sonar wave uncovers your screens. After that, only the screen you look at stays bright, and windows land with a ping. If nobody is seen and nothing is touched for 20 seconds, all screens turn into a city in the rain. When you come back it wakes up, tells you how long you were gone and which Claude Code sessions finished in the meantime.
- **"Iron Man mode"** powers up: a core lights, rings fly in, and your screens open up in hexagons. The emptiest screen becomes a board with the time, your Claude Code sessions, your next appointments and how busy the Mac is. It steps aside while your pointer is there, or while motions are on and you look at it. Windows you throw leave a trail of light and lock in. When a session finishes after at least two minutes of work, a voice says so. When one stops with an error, the screens flash red. If you leave, you fly over the clouds at night until you come back. The menu bar chooses the board's screen, or turns it off.

The city and the clouds are **not a lock**. Your Mac locks when it would anyway.

## Install

You need a MacBook with macOS 14 or later, and Apple's free command line tools. There is no ready-made download, so you build it yourself, which takes about a minute.

1. If you don't have the command line tools yet:

   ```bash
   xcode-select --install
   ```

2. Get the code and build it:

   ```bash
   git clone https://github.com/NextArc1/look-and-grab.git
   cd look-and-grab
   sh build.sh
   ```

3. Open it:

   ```bash
   open "Look and Grab.app"
   ```

4. Allow the **camera** and the **microphone** when macOS asks. The microphone is for the claps and the names of the modes, and everything else works without it. **Speech recognition** is only for those names. Then turn on Look and Grab in **System Settings > Privacy & Security > Accessibility**, which lets it move windows.

## Teach it your look

Click **Teach My Look** and look at each dot until it moves on. There are four on every screen. It then tests itself and tells you how often it was right. This takes about a minute and a half for five screens.

After that it starts by itself whenever you open it. It lives in the menu bar as an eye, and closing its window leaves it running. If you change your screens, teach it again.

## Tips

- **Two-finger pinch:** keep your ring and little fingers up.
- **Scrolling:** your index and middle fingers straight, the others folded. Point them up or down, not at the camera. Fold them to stop.
- **Swiping up or down:** rest your hand for a moment first, and stop while the camera can still see it.
- **Slides that should reach full screen windows:** the "Move left a space" and "Move right a space" shortcuts must be on, in System Settings > Keyboard > Keyboard Shortcuts > Mission Control. They normally are.
- **Clearing the text box:** Command + Z in that app should bring the old text back. Documents, very large boxes and very long text are left alone, and dictation is added to them.
- **Clapping:** with both hands in view of the camera, apart before the first clap. The microphone has to hear both claps, and the camera has to see your hands come together. Exactly twice: applause does nothing. It works even while motions are off. While the Mac is locked, the camera and the microphone are off.
- **Dictation:** must be on in System Settings > Keyboard. Not every app shows its text box to other apps.
- **Your hand is ignored** for half a second after you type, click or scroll.
- **Try your first double snap** on a window you don't need.

## Privacy

Everything happens on your Mac. Camera pictures and sound are never saved, and the app never connects to the internet. The names of the modes are understood by macOS on your Mac.

In Batman mode when you come back, and all the time in Iron Man mode, it reads Claude Code's own session files in `~/.claude/projects` to know which ones work, finished or stopped. Iron Man mode also asks to see your calendar; say no and the board works without it. Both show on your screen only, and nothing of them is kept.

It keeps two things in `~/Library/Application Support/LookAndGrab`: how you look at your screens, as numbers, and a list of which motions it saw and when, with how loud sounds were that might have been claps. The list has no names of apps or windows. Delete the folder to forget it all.

It does not recognize who you are, so anyone's hand in front of the camera works.

## Good to know

- This is a young project, mostly tried by one person at one desk with five screens. Expect some misread motions.
- Light on your face and hand helps a lot.
- To tell your full screen windows apart it reads macOS's list of Spaces in a way Apple doesn't document, so a macOS update could break sliding to them.
- If you build it again, macOS may ask for the permissions again. To avoid that, sign it with your own certificate: `SIGN_IDENTITY="your certificate" sh build.sh`.

## How it works

Apple's Vision framework finds your face, pupils and hand in each camera picture. Where your head and eyes point is compared with what you taught it, and the shape and path of your hand become motions. macOS's Accessibility features then move the windows. It is plain Swift with no other libraries.

| File | What is in it |
|---|---|
| `Claps.swift` | Hearing and seeing two claps |
| `main.swift` | The app, the camera and teaching |
| `Core.swift` | Which screen you look at, and the pinch |
| `Hands.swift`, `Motions.swift` | The hand motions |
| `Windows.swift`, `Slide.swift` | Finding, changing and undoing windows |
| `TextBox.swift`, `System.swift` | Dictation, volume and Mission Control |
| `Styles.swift` | The modes, their voice and sounds, and noticing that you left |
| `Show.swift` | Drawing over the screens, and Batman mode's pictures |
| `Armor.swift` | Iron Man mode's pictures and its board |
| `Glide/` | Window moving, slides and snaps, from [Fling](https://github.com/NextArc1/fling) |
| `Check.swift` | Tests, which need no camera |

Run the tests with:

```bash
"./Look and Grab.app/Contents/MacOS/LookAndGrab" --check
```

## License

[MIT](LICENSE)
