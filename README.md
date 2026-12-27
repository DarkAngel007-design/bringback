# Bringback

You send it, it brings back the result.

Bringback makes a Mac and an Android phone act as one device, with an agent on the Mac that does work on whatever you send. Share three whiteboard photos from the phone, type "make notes", approve the plan, and get a clean PDF back on the phone.

**Status:** beta, for testers. There is nothing to download yet, but both apps can be built from here. Sharing between the two devices and controlling the Mac from the phone are ready to try. The agent and "Hey Bringback" are at an early stage: they work for some requests, and can be slow or misunderstand you.

> [!WARNING]
> Nobody with experience in security has reviewed the pairing, the encryption or the unlocking yet. If you allow it, a paired phone can see, control and unlock your Mac. Please don't use Bringback on a Mac with work or other sensitive data, and don't save your Mac's password on the phone until that review is done.

## Test the beta

You need a Mac with Apple Silicon, macOS 14.5 or later and Xcode 26 or later, and a phone with Android 12 or later. Build both apps as described under [Open the Mac app](#open-the-mac-app) and [Android app](#android-app), and pair them. Then try these:

| Try | What should happen |
| --- | --- |
| Drag a file to the notch on the Mac, or to the top of the screen | It arrives in `Downloads/Bringback` on the phone |
| Share a photo on the phone and choose **Bringback** | It arrives on the Mac, with a preview at the notch |
| Tap **Photos** in the phone app, pick one and slide it up | It comes out of the notch |
| Copy text on one device and send it to the other | It is on the other clipboard |
| Open **Remote** on the phone | You can lock the Mac, keep it awake and set its volume |
| Open **See and Control** in Remote | You see the Mac's screen, with a trackpad and a keyboard |
| Turn Wi-Fi off on one device, and on again | Both connect again on their own |

The Mac asks before it allows any of the remote features. macOS and Android ask for some permissions the first time.

**Tell us what you find** by [opening an issue](https://github.com/DarkAngel007-design/bringback/issues/new/choose). Say what you did, what you expected and what happened, with your macOS and Android versions. A screenshot helps, but check that it shows nothing private. For a security problem, follow [`SECURITY.md`](SECURITY.md) instead.

## Try what exists

You need [uv](https://docs.astral.sh/uv/). It installs the right Python for you.

```bash
uv run pytest
```

This checks every example message in [`protocol/`](protocol/README.md) against its schema. It also builds [`mac/Core`](mac/Core/README.md) and connects a pretend phone to it, which needs a Mac with Xcode. Without one, run `uv run pytest -m "not mac"`.

### Open the Mac app

You need a Mac with Apple Silicon, macOS 14.5 or later, and Xcode 26 or later.

To try the phone app without a phone, run `./scripts/virtual_phone.sh`. It opens a virtual phone and pairs it with a pretend Mac.

1. Run `./scripts/open_mac.sh`, or open `mac/Bringback.xcodeproj` in Xcode and press **Run**. A boomerang appears in the menu bar
2. Click it, then click **Show QR Code**
3. Click **Copy for the Fake Phone**, then run:

```bash
uv run python -m scripts.fake_phone
```

4. The script prints six digits. The same ones should appear at the top of the screen. Click **They Match** there
5. Drag any file to the top of the screen and drop it on the panel that appears. It arrives in `Downloads/Fake phone`
6. To send one the other way, drag a file into the terminal window and press Return. It arrives in `Downloads/Bringback`

### Android app

It pairs with the Mac and sends files to it. You need [Android Studio](https://developer.android.com/studio) and a phone with Android 12 or later.

1. On the phone, open **Settings**, **About phone**, **Software information**, and tap **Build number** seven times. Then turn on **USB debugging** in the new **Developer options**
2. Connect the phone with a cable and allow the Mac
3. Open the folder `android` in Android Studio and press **Run**
4. On the Mac, click **Show QR Code**. On the phone, tap **Scan the Code**
5. In any app on the phone, tap **Share** and choose **Bringback**. The file arrives in `Downloads/Bringback` on the Mac
6. In Bringback on the phone, tap **Photos**, pick one, and slide it up. It comes out of the notch on the Mac
7. On the Mac, drag a file to the notch. It arrives in `Downloads/Bringback` on the phone

### Turn photos into notes

You need a Mac with Xcode, and [Ollama](https://ollama.com) with `qwen3.5:9b`. The first run takes longer.

```bash
swift build --package-path mac/Core
uv run python -m agent run photo1.jpg photo2.jpg "make notes"
```

You can also do this in the Mac app: drag photos to the top of the screen, drop them on **Ask the agent**, and type what you want.

It shows its plan and waits for your yes. Then it writes `notes.pdf` in the current folder. Your photos are never changed. "Make notes" gives short, tidy notes. "Copy the page as it is" gives a page that looks like yours, with typed words in their places and your drawings kept. Either way the photos follow after the text, because drawings cannot be typed and reading makes mistakes. So far it can read photos, write notes and make PDFs, and says so if you ask for anything else.

### Ask for something on both devices

This is the beginning of the agent for the Mac and the phone. It shows its plan, and does nothing yet.

```bash
uv run python -m agent ask "put the fee receipt on my phone and lock the Mac"
```

You can also say it. In the Mac app, click the boomerang and turn on **“Hey Bringback”**. Then say "Hey Bringback, open Spotify", and it opens. Web pages, a text for your phone and locking the Mac work the same way. "Open the lecture slides" and "put the fee receipt on my phone" look in Desktop, Documents and Downloads. A file goes to your phone only after your yes. Calendar entries are only planned so far. The microphone stays on while the switch is on and the Mac is unlocked. Your voice is understood on the Mac, and no sound is saved. This needs macOS 26 and Ollama.

Add `--claude` before the request to ask Claude instead, or `--both` to compare. That needs [Claude Code](https://claude.com/claude-code), signed in to your own plan, and sends your words to Anthropic.

To see how often the plans are right, run the test requests in [`evals/`](evals/requests.py):

```bash
uv run python -m evals practice qwen
```

## Where things are

| Folder | What it holds |
| --- | --- |
| `protocol/` | Message schemas and examples, shared by all three parts |
| `mac/` | Mac app in Swift, macOS 14.5 or later, Apple Silicon only |
| `android/` | Android app in Kotlin, Android 12 or later |
| `agent/` | The agent, in Python |
| `scripts/` | The pretend phone and other helpers |
| `evals/` | Test jobs and results |

[`DECISIONS.md`](DECISIONS.md) explains why each choice was made.

## How it is written

The code is written with Claude, an AI model. The project owner decides what gets built and how it should work and feel, and tries it on real devices.

## License

[Apache 2.0](LICENSE)
