# Changelog

Versions follow [semantic versioning](https://semver.org).

## Unreleased

### Added

- Photos of whoever was at the locked Mac can be shared or saved from the phone. What happened, the exact time and the time zone stand below the photo. Saving also keeps the original, unchanged (decision 087)
- A round button on the phone's home screen makes the app light, dark, or the same as the phone (decision 088)
- "Hey Bringback" plays, pauses and skips music in Spotify or Music, changes the volume, opens folders, quits apps, searches the web, and says how full the battery is. None of that needs a plan (decision 090)
- "Send this to my phone: …" passes on the text word for word, whatever it says, and typing mistakes in apps, files and commands are forgiven (decision 092)
- The menu on the Mac shows how full the phone's battery is and whether it charges. When the phone is out of reach, it shows the last level and when that was (decision 093)
- In Finder, right-click one or more files and choose **Services → Send to Android with Bringback** to send them to the selected phone. Bringback opens if needed
- **Change** beside every plan at the notch: correct your request with the keyboard, and get a new plan (decision 091)
- Cloud models with your own API key, from OpenAI, OpenRouter, Anthropic or Google. The key stays in the Keychain. Nothing is chosen for you: the first request that needs a model asks you to pick one, and every plan says which model made it and who receives your words (decision 094)
- The agent can open an email draft. After a yes, it can also use buttons and fields in other apps and websites, but never one that sends right away or buys. Scheduling a mail asks twice (decision 095)
- Calendar entries from a request open on the phone, where you check and save them. A phone with an earlier version is named as the reason if it cannot take them
- When you share files from the phone, you choose whether the Mac opens, transcribes or only saves them. A Mac with an earlier version still saves them, and the phone says so. Links still open right away

### Changed

- "Hey Bringback" no longer loses the rest of a sentence after a breath. What is clear happens while the person still talks, and the rest follows (decision 089)
- It listens on while music plays

### Fixed

- After a breath, the end of a request could turn into nonsense or be lost
- Buttons in messages at the notch did nothing, such as OK, Continue and Open Settings, and a second one called Close had taken their place
- The phone as microphone could stay unheard until it was chosen a second time
- "On Friday" could become a Saturday, or the Friday after
- The model could add "Lock the Mac" to a request that had nothing to do with it

## 0.1.0-beta.5, 2026-12-28

### Added

- Quick Controls play, pause and skip whatever plays on the Mac, mute it, turn its display off, and show its battery (decision 083)
- **Snip** in See and Control: drag a frame around a part of the Mac's screen, or take all of it. The picture arrives on the phone in full quality, like any other file, and nothing of it stays on the Mac (decision 085)
- Earphones that are connected to the phone can be chosen for the Mac's sound and for the microphone, each from a menu (decision 084)

### Changed

- See and Control shows five large buttons in place of about twenty small ones: Keyboard, Shortcuts, Apps, Snip and More. Shortcuts are sorted into groups, and everything else is under More (decision 086)

### Fixed

- See and Control no longer closes the app on phones whose video chip stops at 1920 × 1088, which many do. The phone only asks for what it can draw, and the Mac fits its picture into that (decision 082)
- The Remote tab says what each button is for: "Unlock Remote" is now "Quick Controls". They have a Back button, and See and Control is easier to find there
- Turning the phone in See and Control keeps the picture of the Mac. It could stay black
- After a restart of the Mac app, a phone at home goes back to the short way over the Wi-Fi. It could stay on the longer one over the internet until its Wi-Fi changed
- "Hey Bringback" no longer wakes up when somebody only says the name, or "bring back" in an ordinary sentence. It needs the greeting, and goes away again if the sentence turns out to be about something else (decision 064)

## 0.1.0-beta.4, 2026-12-28

### Added

- See and control each display of the Mac. With more than one, a button on the phone switches between them (decision 079)
- With the phone on its side, drag the bar next to the buttons to make them narrower and the Mac's screen larger. A tap shrinks them to a strip of icons, and the phone remembers it (decision 080)

### Fixed

- The Mac app opens on macOS 14 and 15 as well. It did not look for a part that only newer versions of macOS have, although it brings that along
- The phone app can be installed from a download again on phones where Google refused it, for example in India. The download no longer has the part for the Mac's mouse and keyboard on the phone (decision 081)
- Files of apps that behave oddly, one bad connection, or Android's key store being busy no longer close the phone app
- Changing from one Wi-Fi to another no longer makes the phone lose the Mac, and it also finds a Mac in its own hotspot
- If the page on the phone closes in the middle of a drag, the Mac's mouse button is let go
- If the Mac could not save a file at the very end, sending it again works without starting Bringback anew
- If the Mac may not share its sound, the phone says so, and no longer turns off the microphone instead
- Turning the phone no longer locks the remote, and a headset or the dark mode of the evening no longer closes See and Control
- The Mac's pointer keeps up with your finger. The phone draws it itself now, and it no longer comes with the picture, always a moment late (decision 079)
- With the phone as microphone and speaker at once, the Mac no longer hears its own sound through the phone (decision 078)
- With the phone as the Mac's microphone, apps heard only silence after half a second. The voice now goes on, and if it ever gets stuck, the Mac notices and begins again (decision 077)

## 0.1.0-beta.3, 2026-12-28

### Added

- Cancel a file while it is on its way, at the notch and on the phone's sending page. The other device throws away what it has of it at once (decision 073)
- Another app at the notch no longer catches the files meant for Bringback. While you drag, Bringback opens beside that app, or on top of it, whichever you choose in the menu bar panel (decision 074)
- Pick the folder for received files, on each device: in the menu bar panel on the Mac, and under History on the phone. If it isn't there, for example because its disk is not connected, files go to Downloads until it is back (decision 075)
- Private: while you control the Mac from the phone, its own displays are black, so nobody in the room sees what you do. If somebody touches the Mac, it locks, and you can unlock it again from the same page or at the Mac (decision 076)
- While your phone types the password of the Mac, its display is dark, so nobody can count the dots

### Fixed

- The phone app no longer closes when another app shares a file that it may not pass on. It says so instead
- Both apps say exactly which beta they are. Until now every beta called itself 0.1.0

## 0.1.0-beta.2, 2026-12-28

### Fixed

- A security review of the whole link between the devices. Fixed: a crash from a deeply nested message, a flood of silent connections that could keep the phone out, disguised file names, web links to home devices being opened by themselves, an oversized file slipping past a check, and the Mac staying unlocked if the app was quit after an unlock from away. Each fix has a test (decision 072)

## 0.1.0-beta.1, 2026-12-28

The first version to download, for a few testers.

### Added

- A disk image for the Mac and an APK for the phone, so that testers need neither Xcode nor Android Studio
- A livelier README with a guide for beta testers, and a checklist on GitHub to tick what works
- Use the phone as the Mac's microphone, its speaker, or both, while you see and control the Mac. The microphone needs a small driver, which the Mac app installs
- "Hey Bringback" reacts within a third of a second, understands its name more often, and leaves you alone if you did not mean it
- Say "Hey Bringback, open Spotify" to the Mac, and it opens right away. It also opens web pages, puts a text on your phone and locks the Mac. It finds your files too, opens them, and puts them on your phone after your yes. For calendar entries it only shows a plan so far. A switch in the menu bar panel turns it on. It needs macOS 26
- Ask the agent for something on the Mac and the phone in your own words, and see its plan. It does not carry it out yet
- 60 test requests that count how often the plans are right, for Qwen on the Mac or for Claude through your own Claude Code
- When a file arrives, the Mac shows a preview at the notch, with Ask the Agent, Open and Show in Finder
- The phone app has a look of its own, made for the dark first: violet and pink light, a big wavy button, previews of the files, and a clear sign when everything has arrived. It also works with the phone on its side
- Send photos, files, or what you copied, straight from the phone app
- The Mac sends files to the phone too. They land in Downloads, with a notification, and continue after a lost connection
- The phone and the Mac stay connected, and both show whether the other one is there
- Slide a photo up on the phone, and it comes out of the notch on the Mac, which turns liquid for it
- Unpairing on one device unpairs the other at the same moment, if both are on
- Files dropped on the notch for the phone are pulled into it
- Watch the Mac while it is locked, and get a photo on the phone when somebody uses it. Unlocking it with your own finger causes no alert
- Choose whether the Mac stays unlocked when leaving See and Control
- Unlock a locked Mac from the phone, with the password kept on the phone behind a finger
- See and Control shows the Mac's screen with up to every pixel, has a Rotate button, and keeps Close off the picture
- See and Control has large buttons for the open apps, the menus, shortcuts and all Mac keys, and a closer look
- Save several phones and switch between them with a click, without pairing again
- Mouse and keyboard work on the phone while the Mac shows its screen, once that is allowed on the phone
- The trackpad on the phone understands two, three and four fingers, for Mission Control, desktops, apps and zoom
- The Mac keeps all its keys in one Keychain item, so macOS does not ask for the password again and again. The phone has to be paired once more after this update
- See and control the Mac from the phone, with a trackpad and a keyboard, after a fingerprint
- Use the phone as one more display of the Mac
- Unpairing on one device reaches the other one also if it was away at that moment
- Show the phone's screen in a window on the Mac, after a yes on the phone each time
- Reach the Mac from anywhere. Pairing asks for it, and a switch in the menu bar panel turns it on or off later
- See the agent's plan in the Remote tab, answer it, and follow the job
- A Remote tab on the phone, behind a finger or the PIN: lock the Mac, keep it awake and set its volume
- A window for the Mac app: everything that was shared, by day, with a preview, search, the conversation with the phone and five layouts
- Copied text goes straight to the other device's clipboard, and shared links open on the Mac. "Send copied" in the phone's quick settings, and Control-Option-C on the Mac, do it from any app
- A history on the phone, by day and with the time, of everything that was sent or received. The home screen only shows files that are new
- Files from the Mac fall out of a liquid drop on the phone, while the app is open
- The phone says what is wrong when the Mac is there but does not let it in, for example because it has an older version
- Protocol: `phone.ready`, `drag.start`, `drag.move` and `drag.end`
- An icon for both apps: a boomerang, drawn in pencil. It is also in the Mac's menu bar
- The phone app moves: small things to poke float around the button, pairing ends with a little celebration, and to unpair you pull the phone and the Mac apart
- Share any file from the phone to the Mac: one or many, of any type and size, continuing after a lost connection. It also works on Wi-Fi networks where devices cannot search for each other
- The Android app, with its first feature: scan the code on the Mac, compare the digits, and the two are paired
- Protocol version 1: schemas and example messages for `file.offer`, `job.create`, `job.status`, `plan.review`, `plan.decision`, `job.result` and `error`
- A test that checks every example, run by CI on every pull request
- Apache 2.0 license
- The secure link in `mac/Core`: each device has a permanent key, and a connection opens only if both sides know the other's key
- `scripts/fake_phone.py`, a pretend phone that tests the link in both directions
- Pairing in `mac/Core`: a QR code with a one-time secret, a six-digit code to compare on both screens, and the key and paired phone saved in the Keychain
- The Mac app: a menu bar icon with a panel to pair, replace and unpair a phone
- File transfers in `mac/Core`, both ways: any type and any size, continuing after a lost connection, checked on arrival
- Drop files on the notch to send them to the paired phone. If it is out of reach, they wait until it is back
- Ask the agent from the Mac app: drop files on the right half of the notch, say what you want, and approve the plan
- The agent, as a command: `python -m agent run photos "make notes"`. Qwen suggests a plan, you approve it, and only then it runs. Nothing leaves the Mac
- Photos to a notes PDF, its first job. The photos follow after the text, so drawings are kept and the text can be compared
- Copy a page as it looks: typed words where the handwriting stood, with drawings, arrows and structures in place
- `ocr_image`, the agent's first tool: reads the text in photos on this Mac, handwriting included, and turns a sideways photo upright first. Chemical structures keep their shape, up to the PDF
- Files from the paired phone arrive in `Downloads/Bringback` and show at the notch
- The six pairing digits also appear at the notch, because the menu bar panel closes when you click elsewhere
- The plan format in `agent/planner/plan.py`: what a plan can contain, with PDF, Word, CSV, Excel and converted images as results, and `check_plan`, which refuses plans that make no sense
