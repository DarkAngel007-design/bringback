<div align="center">

<img src="docs/readme/banner.svg" alt="Bringback. Your Mac and your Android phone, as one. A boomerang carries a file from the Mac to the phone, and a photo back." width="100%">

**[Download](#try-it)** · **[What it does](#what-it-does)** · **[Test the beta](#test-the-beta)** · **[The agent](#the-agent)** · **[How it works](#how-it-works)**

</div>

You send it, it brings back the result. Bringback makes a Mac and an Android phone act as one device: files, photos, text and links go across in a moment, and the phone can see and control the Mac. An agent on the Mac is on its way, which does work on whatever you send.

**Status:** beta, for testers. Sharing and controlling the Mac are ready to try. The agent is at an early stage, and so far it only runs if you build the Mac app yourself.

> [!WARNING]
> Nobody with experience in security has reviewed the pairing, the encryption or the unlocking yet. If you allow it, a paired phone can see, control and unlock your Mac. Please don't use Bringback on a Mac with work or other sensitive data, and don't save your Mac's password on the phone until that review is done.

## What it does

<table>
<tr>
<td width="50%"><img src="docs/readme/photo.jpg" alt="A photo leaves the phone at the top and hangs from the notch of the Mac"><br><b>Slide a photo up.</b> It comes out of the notch and lands in Downloads.</td>
<td width="50%"><img src="docs/readme/file.jpg" alt="A PDF is pulled into the notch of the Mac"><br><b>Drop a file on the notch.</b> Your phone catches it.</td>
</tr>
<tr>
<td><img src="docs/readme/copy.jpg" alt="Copied text flies from the Mac to the phone"><br><b>Copy here, paste there.</b> A link from the phone opens on the Mac.</td>
<td><img src="docs/readme/history.jpg" alt="A window on the Mac and a page on the phone list what was shared"><br><b>Find everything you shared,</b> on both devices.</td>
</tr>
<tr>
<td><img src="docs/readme/control.jpg" alt="Text typed on the phone appears in a window on the Mac"><br><b>See and control the Mac</b> from the phone, after your fingerprint.</td>
<td><img src="docs/readme/screen.jpg" alt="The screen of the phone in a window on the Mac"><br><b>Or the other way round:</b> the phone's screen on the Mac.</td>
</tr>
</table>

<details>
<summary><b>And what else?</b></summary>
<br>

- It works away from home too, encrypted all the way
- The phone can be one more display for the Mac, or its microphone and speaker
- Lock the Mac, keep it awake, set its volume, or unlock it with your finger
- Get a photo on the phone when somebody uses the locked Mac
- Save several phones and switch with a click

The Mac asks before it allows any of the remote features.

</details>

## Try it

### [⬇️ Download the beta](https://github.com/DarkAngel007-design/bringback/releases)

Take the `.dmg` on the Mac and the `.apk` on the phone. You need a Mac with Apple Silicon and macOS 14.5 or later, and a phone with Android 12 or later.

<details open>
<summary>💻 📱 <b>How to install it</b></summary>
<br>

**On the Mac**

1. Open the `.dmg` and drag Bringback onto **Applications**
2. Open Bringback. macOS says that it can't check the app, because this beta has no paid Apple certificate yet. Click **Done**
3. Open **System Settings**, **Privacy & Security**, scroll down to Bringback and click **Open Anyway**. This is only needed once
4. Click the boomerang in the menu bar, then **Show QR Code**

**On the phone**

1. Open the `.apk`. Android asks whether you want to install apps from this source, and may warn that it doesn't know the app
2. Open Bringback and tap **Scan the Code**
3. If both show the same six digits, click **They Match** on the Mac

Now go to [Test the beta](#test-the-beta).

</details>

<details>
<summary>🛠️ <b>I'd rather build it myself</b></summary>
<br>

You need [Xcode](https://apps.apple.com/app/xcode/id497799835) 26 or later, and [Android Studio](https://developer.android.com/studio) to put the app on the phone.

**1. Get the code and open the Mac app**

```bash
git clone https://github.com/DarkAngel007-design/bringback.git
cd bringback
./scripts/open_mac.sh
```

A boomerang appears in the menu bar. The first time takes a few minutes.

**2. Put the app on the phone**

1. On the phone, open **Settings**, **About phone**, and tap **Build number** seven times. On a Samsung, it is under **Software information**. Then turn on **USB debugging** in the new **Developer options**
2. Connect the phone with a cable and allow the Mac
3. Open the folder `android` in Android Studio and press **Run**

**3. Pair them**

1. On the Mac, click the boomerang, then **Show QR Code**
2. On the phone, tap **Scan the Code**
3. If both show the same six digits, click **They Match** on the Mac

</details>

<details>
<summary>💻 <b>I only have a Mac</b></summary>
<br>

You need Xcode, Android Studio and [uv](https://docs.astral.sh/uv/). This opens a virtual phone and pairs it with a pretend Mac:

```bash
./scripts/virtual_phone.sh
```

To try the real Mac app without a phone, open it with `./scripts/open_mac.sh`, click the boomerang, **Show QR Code** and **Copy for the Fake Phone**. Then run:

```bash
uv run python -m scripts.fake_phone
```

It prints six digits. If the Mac shows the same ones, click **They Match**. Files that you drop on the notch arrive in `Downloads/Fake phone`. To send one the other way, drag a file into the terminal window and press Return.

</details>

<details>
<summary>🔧 <b>I want to work on the code</b></summary>
<br>

You need [uv](https://docs.astral.sh/uv/). It installs the right Python for you.

```bash
uv run pytest
```

This checks every example message in [`protocol/`](protocol/README.md) against its schema. It also builds [`mac/Core`](mac/Core/README.md) and connects a pretend phone to it, which needs a Mac with Xcode. Without one, run `uv run pytest -m "not mac"`.

| Folder | What it holds |
| --- | --- |
| `protocol/` | Message schemas and examples, shared by all three parts |
| `mac/` | Mac app in Swift, macOS 14.5 or later, Apple Silicon only |
| `android/` | Android app in Kotlin, Android 12 or later |
| `agent/` | The agent, in Python |
| `scripts/` | The pretend phone and other helpers |
| `evals/` | Test jobs and results |
| `docs/` | Pictures for this page |

`./scripts/make_beta.sh` makes the two files for testers, with the version that the apps have. The phone app in it leaves out the Mac's mouse and keyboard on the phone, because Google blocks downloads with an accessibility service in some countries. Built from here, it has them.

[`DECISIONS.md`](DECISIONS.md) explains why each choice was made.

</details>

## Send from Finder

Open the updated Bringback app once from **Applications** and pair your phone if needed. In Finder, select one or more files, right-click and choose **Services → Send to Android with Bringback**. macOS can launch Bringback for you. If the action is missing, enable **Send to Android with Bringback** under **System Settings → Keyboard → Keyboard Shortcuts → Services → Files and Folders**. You can also check **Finder → Services** with the files selected.

The service uses the phone currently selected in Bringback. Check the notch or the boomerang in the menu bar for progress and errors. If the phone is offline, leave Bringback running until it reconnects. If no phone is paired, pair one and select the files again. For folders, select the files inside instead.

Finder controls where services appear and whether they show the app icon. This build uses the app's own service and needs no separate Finder extension.

## Test the beta

### [☑️ Open the checklist](https://github.com/DarkAngel007-design/bringback/issues/new?template=beta.yml)

Tick what works, write down what doesn't, and send it. You need a free GitHub account.

| Try | What should happen |
| --- | --- |
| Drag a file to the notch on the Mac, or to the top of the screen | It arrives in `Downloads/Bringback` on the phone |
| Share a photo on the phone and choose **Bringback** | It arrives in `Downloads/Bringback` on the Mac, with a preview at the notch |
| Tap **Photos** in the phone app, pick one and slide it up | It comes out of the notch |
| Copy text on one device and send it to the other | It is on the other clipboard |
| Open **Remote** on the phone | You can lock the Mac, keep it awake, play or pause its music and set its volume |
| Tap **See and Control** under Remote | You see the Mac's screen, with a trackpad and a keyboard |
| Tap **Snip** there and drag a frame | That part of the Mac's screen arrives as a picture |
| Turn Wi-Fi off on one device, and on again | Both connect again on their own |

macOS and Android ask for some permissions the first time.

Found a single bug? [Report it here](https://github.com/DarkAngel007-design/bringback/issues/new?template=bug.yml). Have an idea? [Tell us](https://github.com/DarkAngel007-design/bringback/issues/new?template=idea.yml). For a security problem, follow [`SECURITY.md`](SECURITY.md) instead.

## The agent

The goal: share three whiteboard photos from the phone, type "make notes", approve the plan, and get a clean PDF back. Parts of it work already, on the Mac. It can be slow or misunderstand you.

<details>
<summary>🗣️ <b>“Hey Bringback, open Spotify”</b></summary>
<br>

In the Mac app, click the boomerang and turn on **“Hey Bringback”**. Then say it, and Spotify opens. Web pages, a text for your phone and locking the Mac work the same way. "Open the lecture slides" and "put the fee receipt on my phone" look in Desktop, Documents and Downloads. A file goes to your phone only after your yes. Calendar entries are only planned so far.

The microphone stays on while the switch is on and the Mac is unlocked. Your voice is understood on the Mac, and no sound is saved. This needs macOS 26 and [Ollama](https://ollama.com) with `qwen3.5:9b`.

To see only the plan, without doing anything:

```bash
uv run python -m agent ask "put the fee receipt on my phone and lock the Mac"
```

Add `--claude` before the request to ask Claude instead, or `--both` to compare. That needs [Claude Code](https://claude.com/claude-code), signed in to your own plan, and sends your words to Anthropic.

</details>

<details>
<summary>📝 <b>Turn photos into notes</b></summary>
<br>

You need a Mac with Xcode, and [Ollama](https://ollama.com) with `qwen3.5:9b`. The first run takes longer.

```bash
swift build --package-path mac/Core
uv run python -m agent run photo1.jpg photo2.jpg "make notes"
```

You can also do this in the Mac app: drag photos to the top of the screen, drop them on **Ask the agent**, and type what you want.

It shows its plan and waits for your yes. Then it writes `notes.pdf` in the current folder. Your photos are never changed. "Make notes" gives short, tidy notes. "Copy the page as it is" gives a page that looks like yours, with typed words in their places and your drawings kept. Either way the photos follow after the text, because drawings cannot be typed and reading makes mistakes. So far it can read photos, write notes and make PDFs, and says so if you ask for anything else.

</details>

<details>
<summary>📊 <b>How often are its plans right?</b></summary>
<br>

Run the test requests in [`evals/`](evals/requests.py) and see for yourself:

```bash
uv run python -m evals practice qwen
```

</details>

## How it works

```mermaid
flowchart TB
    phone["📱 Android app<br/>Kotlin"] <-->|"encrypted, and each knows the other's key"| core
    subgraph mac ["💻 Your Mac"]
        direction TB
        core["Mac app<br/>Swift"] <--> agent["Agent<br/>Python"]
        agent <--> model["Model<br/>Qwen on the Mac, or Claude"]
    end
```

- Both devices talk directly to each other. Away from home, a relay may pass the encrypted data on, but cannot read it
- The agent runs apart from the app. If it crashes, sharing goes on
- The model only suggests a plan. Code checks it, and decides what runs

## License

[Apache 2.0](LICENSE)
