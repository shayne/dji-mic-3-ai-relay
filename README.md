<p align="center">
  <img src="docs/mic-relay-icon.png" width="112" alt="">
</p>

<h1 align="center">Mic Relay</h1>

<p align="center">
  Use the link button on your DJI Mic 3 to dictate on your Mac or mute yourself in Google Meet.
</p>

<p align="center">
  <strong><a href="https://github.com/shayne/dji-mic-3-ai-relay/releases/latest/download/Mic-Relay.zip">Download Mic Relay for Mac</a></strong><br>
  macOS 14 or later · Apple silicon and Intel · Signed and notarized
</p>

I bought a DJI Mic 3 for calls and wanted to start dictation without reaching for the keyboard. When I tapped the little link button, my Mac turned the volume up. Mic Relay catches that tap and lets you choose what it does.

![Mic Relay’s menu highlights thread dictation as the next action. Button Settings shows the same setup with Wispr Flow as the default.](docs/mic-relay.png)

## Give it a try

1. Unzip the download, drag **Mic Relay** to **Applications**, and open it.
2. Allow Mic Relay in **System Settings → Privacy & Security → Accessibility**. It uses that permission to send shortcuts and click controls in other apps.
3. Plug the DJI receiver into your Mac over USB. Turn on the transmitter and wait for a steady green light. A direct Bluetooth connection won’t work here.
4. Click the waveform and star in the menu bar and open **Button Settings**. Tap the **link button** on the transmitter, the one with the chain symbol. You can test the timing here without starting a call or dictation.
5. Pick your actions and click **Done**. Open the menu anytime to see which row applies right now.

Mic Relay sets the DJI as your Mac’s input when you plug it in and opens at login. You can turn either option off in the menu.

## How I use it

Most of the time, one tap starts Wispr Flow and another stops it. With ChatGPT in front, I dictate into the current thread and read it over before I hit Send. In a Google Meet call, the same button mutes or unmutes me, even when I’m working in another app.

That’s the setup in the screenshot. On first launch, a single tap starts or stops **ChatGPT Voice**, **Google Meet** takes priority, and the second tap is unassigned.

**Leave about a second between taps** if you assign a double tap. A fast double-click switches the transmitter to Bluetooth. If the light turns blue, double-click again and wait for green. Holding the button starts pairing.

With double tap enabled, Mic Relay checks for Meet and Skydive while it waits 1.25 seconds for a second tap. Set **Spaced double tap** to **Off** to skip that wait.

## Using both mics

Open **Button Settings → Two mics** and turn on **Use separate actions**. You can leave the receiver in Mono. With both mics connected, tap A once for your usual single tap or B once to call your Dot. Tap B again to hang up. Put either mic away and the remaining one goes back to your single and double taps.

**Follow single tap** includes your Meet, Skydive and dictation rules. Pick a specific action on either mic to use it everywhere, including during a call. Test the buttons with Settings open. If the letters are backwards, click **Swap A and B**.

The receiver tells Mic Relay which mics are connected, but both buttons send the same key. Mic Relay compares the two level meters just before a tap to estimate which mic you pressed. A quiet press or a shirt brushing the other mic can fool it. It skips unclear taps. If you need a predictable result every time, leave separate actions off.

Mic Relay keeps a few seconds of meter readings in memory while this option is on. It never opens the audio stream. If another app is using the receiver’s settings interface, turn off separate actions to use your regular shortcuts.

## Which apps work?

- **Google Meet** uses the English microphone controls in Chrome or Safari. I tested it in Chrome. Mic Relay may switch tabs to reach a call.
- **Wispr Flow** needs to be installed and set up. If it’s closed, the first tap opens it. Tap again when it’s ready.
- **ChatGPT Voice and thread dictation** use Control-Shift-V and Command-Shift-D in the Mac app with the bundle ID `com.openai.codex`. These shortcuts depend on the version you have.
- **Dot and Skydive** only work if you already have those features. You can call your Dot and tap again to hang up, or give Skydive the single tap while its panel is visible.

## What Mic Relay can see

Mic Relay listens for the USB receiver’s Volume Up signal. Your keyboard’s volume keys still work. It checks app windows and browser tabs for the controls it needs. To tell whether to start or stop Wispr Flow, it reads the active session flag in Flow’s local settings.

The app you trigger handles your voice. Mic Relay doesn’t record audio. It contacts GitHub to check for and download updates. You can release the button back to macOS with **Pause button**.

## Updates

The [latest download](https://shayne.github.io/dji-mic-3-ai-relay/) follows the main branch. Mic Relay checks for updates with Sparkle. Use **Check for Updates…** in the menu, or turn off **Check automatically** if you prefer to check by hand.

If you installed 1.5, download the app once more to get the updater.

## Build from source

Install Xcode 26 or later for Icon Composer support, then run these commands from the repo. The first build downloads Sparkle and checks its SHA-256 digest.

```sh
make test
make
open "build/Mic Relay.app"
```

The local build uses an ad hoc signature. To build for both architectures, run `make ARCHS="arm64 x86_64"`. Quit any other copy of Mic Relay before opening your build.

[MIT license](LICENSE)
