# Decisions

Every choice that would be expensive to reverse goes here, with the reason. Read this before changing how something works.

**Status**
- **Accepted:** agreed, build on it
- **Proposed:** recommended but not confirmed yet. Challenge it before the chunk that depends on it
- **Replaced:** no longer true. Keep the entry and link to the new one

**Rules**
- Never delete or rewrite an old decision. Add a new one that replaces it
- Add the entry in the same pull request as the code

## Summary

| # | Decision | Status | Needed by |
| --- | --- | --- | --- |
| 001 | Build for a Mac paired with an Android phone | Accepted | Now |
| 002 | Open source on GitHub, not on the Play Store | Accepted | Now |
| 003 | Build our own app and protocol, not on LocalSend | Accepted | Chunk 0 |
| 004 | Put an agent at the centre of the product | Accepted | Now |
| 005 | Build the Mac app first, then Android | Accepted | Chunk 1 |
| 006 | Native apps: Swift on Mac, Kotlin on Android | Accepted | Chunk 1 |
| 007 | The phone is always the client | Replaced by 021 | |
| 008 | Pair by QR code and pin keys | Replaced by 024 | |
| 009 | WebSocket for messages, HTTPS for files | Accepted | Chunk 0 |
| 010 | Run the agent as a separate Python process | Accepted | Chunk 1 |
| 011 | Use LangGraph for the agent | Replaced by 020 | |
| 012 | Offer both a local and a cloud model | Accepted | Chunk 1 |
| 013 | The model proposes, code decides, the user approves | Accepted | Chunk 1 |
| 014 | No automatic clipboard sync from Android in version 1 | Proposed | Chunk 2 |
| 015 | Build the agent alongside the apps | Accepted | Chunk 1 |
| 016 | The project owner builds the agent, Claude writes the Swift and Kotlin | Accepted | Now |
| 017 | Apple Silicon only, macOS 14 or later | Accepted | Chunk 1 |
| 018 | Android 12 or later | Accepted | Chunk 2 |
| 019 | Call it Bringback | Accepted | Chunk 1 |
| 020 | Use Pydantic AI with our own job runner | Accepted | Chunk 1 |
| 021 | Both devices act as servers | Accepted | Chunk 0 |
| 022 | Apache 2.0 license | Accepted | Chunk 0 |
| 023 | The plan format | Accepted | Chunk 0 |
| 024 | Pair by QR code and matching codes | Accepted | Chunk 1 |
| 025 | Both devices prove who they are with mutual TLS | Accepted | Chunk 1 |
| 026 | One phone per Mac in version 1 | Accepted | Chunk 1 |
| 027 | The user chooses local or cloud, with no default | Accepted | Chunk 1 |
| 028 | Build with Qwen 3.5 9B first, add Claude Opus 5.6 later | Accepted | Chunk 1 |
| 029 | What a saved key is, and which TLS we allow | Accepted | Chunk 1 |
| 030 | Pair on a separate, temporary port | Accepted | Chunk 1 |
| 031 | The Mac app's identifier, and no App Sandbox | Accepted | Chunk 1 |
| 032 | Send any type of file, of any size | Accepted | Chunk 1 |
| 033 | How a file is offered, resumed and checked | Accepted | Chunk 1 |
| 034 | How the Mac finds the phone | Accepted | Chunk 1 |
| 035 | How the phone finds the Mac, and where its files go | Accepted | Chunk 1 |
| 036 | Notes lose nothing and invent no numbers | Accepted | Chunk 1 |
| 037 | The planner sees file names, and thinks before it answers | Accepted | Chunk 1 |
| 038 | The app talks to the agent through pipes | Accepted | Chunk 3 |
| 039 | The model reads photos itself | Accepted | Chunk 1 |
| 040 | Our own Ollama entry, with more room | Accepted | Chunk 1 |
| 041 | The photos go into the PDF, after the text | Accepted | Chunk 1 |
| 042 | A page can be copied as it looks | Accepted | Chunk 1 |
| 043 | What the Android app is built from | Accepted | Chunk 2 |
| 044 | How the phone sends files | Accepted | Chunk 2 |
| 045 | The Mac check runs once, when a pull request is ready | Accepted | Chunk 2 |
| 046 | The phone asks the Mac's last address first | Accepted | Chunk 2 |
| 047 | How the phone app looks | Accepted | Chunk 2 |
| 048 | How the two stay connected, and how the Mac's files reach the phone | Proposed | Chunk 2 |
| 049 | Sliding a photo to the Mac | Proposed | Chunk 2 |
| 050 | Copy and links between the two clipboards | Proposed | Chunk 2 |
| 051 | A real window for the Mac app | Accepted | Chunk 2 |
| 052 | The phone as a locked remote | Accepted | Chunk 2 |
| 053 | Reach the Mac from anywhere with iroh | Accepted for now, revisit before release | Chunk 2 |

---

## 001: Build for a Mac paired with an Android phone
**Status:** Accepted, 2026-12-26

**Why:** People with this pair have real friction moving files, and Apple's continuity features do not cover them.

**Other options:** iPhone support, Windows support, or one app for every platform.

**Cost:** A smaller audience. In return, we test two platforms properly instead of five badly.

**Revisit if:** Users on other platforms ask for it after release.

## 002: Open source on GitHub, not on the Play Store
**Status:** Accepted, 2026-12-26

**Why:** The project is a portfolio piece and a community tool, so the code should be readable.

**Cost:** Installing an APK takes more trust and more steps. Google is extending developer verification to apps installed outside the Play Store in 2027. A free limited account covers 50 devices, and a full account costs $25.

**Revisit if:** More than 50 people want the Android app.

## 003: Build our own app and protocol, not on LocalSend
**Status:** Accepted, 2026-12-26

**Why:** The experience is the point, and LocalSend's interface is not the bar we want. Our messages also need to carry instructions, plans, approvals and job status.

**Other options:** The LocalSend protocol or the KDE Connect protocol. Both would give us working clients sooner.

**Cost:** We own pairing, encryption, resume and discovery, which is the riskiest code in the project. Use standard TLS and never invent cryptography.

**Revisit if:** Transfers are still unreliable at the end of chunk 2.

## 004: Put an agent at the centre of the product
**Status:** Accepted, 2026-12-26

**Why:** Quick Share, AirSync and SyncBridge already move files between Android and Mac. Doing work on the file after it arrives is the gap, and it matches the AI engineer roles this project should support.

**Closest rival:** Droppy, a $9.99 Mac app with a free Android app. It has QR pairing, notch sharing, OCR, file conversion and an MCP server. Its site shows no feature that takes a plain instruction, plans the steps and returns a finished file. That, plus being free and open source with published test results, is our difference. Any feature that does not strengthen it can wait.

**Cost:** Agents fail in ways normal code does not, so we need checks, approvals and published tests.

## 005: Build the Mac app first, then Android
**Status:** Accepted, 2026-12-26

**Why:** The Mac holds the server, the files and the agent. Android is the thinner half.

**Cost:** There is no real phone to test against in chunk 1. `scripts/fake_phone.py` speaks the same protocol and stands in for it.

## 006: Native apps, Swift on Mac and Kotlin on Android
**Status:** Accepted, 2026-12-26

**Why:** The notch panel, share sheet, background service and permissions are all platform features. Native code also gives the feel we want.

**Other options:** Flutter or Tauri, with one shared interface codebase.

**Cost:** Two languages and two interfaces. Shared JSON Schemas keep the two sides in step.

**Revisit if:** Keeping two native apps in step slows the project before chunk 2 ends.

## 007: The phone is always the client
**Status:** Replaced by 021 on 2026-12-26

**Why:** Android restricts background work, so running a server on the phone is fragile. The phone uploads to the Mac and downloads from it over a connection it opened.

**Other options:** Both devices act as servers, as in LocalSend.

**Cost:** The Mac cannot reach a phone that is not connected. Files wait on the Mac until it returns.

## 008: Pair by QR code and pin keys
**Status:** Replaced by 024 on 2026-12-26

**Why:** Scanning proves the phone is physically at the Mac. Pinning means another device on the same Wi-Fi cannot pretend to be either side.

**Other options:** A six-digit code, or trusting any device on the network.

**Cost:** Reinstalling either app means pairing again.

## 009: WebSocket for messages, HTTPS for files
**Status:** Accepted, 2026-12-26

**Why:** Job updates need a live two-way channel. Large files need resume, progress and a hash check, which plain HTTP requests handle well.

**Other options:** Everything over one WebSocket, or gRPC.

**Cost:** Two paths to secure. Both use the same TLS identity and port.

## 010: Run the agent as a separate Python process
**Status:** Accepted, 2026-12-26

**Why:** Agent frameworks and evaluation tools are strongest in Python, and a crash in the agent cannot break sharing.

**Other options:** Write the agent in Swift inside the Mac app.

**Cost:** The release has to ship a Python runtime inside the app, which makes it larger and signing harder. Test packaging in chunk 3, not chunk 6.

## 011: Use LangGraph for the agent
**Status:** Replaced by 020 on 2026-12-26

**Why:** It can pause a job for approval, save its state and resume later.

**Other options:** A hand-written loop, or Pydantic AI.

**Cost:** One more framework to learn. A paused node restarts from its beginning on resume, so approval and execution must be separate nodes.

**Revisit if:** The graph stays a straight line and the framework adds more code than it saves.

## 012: Offer both a local and a cloud model
**Status:** Accepted, 2026-12-26. The default is replaced by 027

**Why:** Users should choose. Local is private, free to run and works offline. Cloud is stronger and suits Macs with less memory.

**Default:** Local, so nothing leaves the Mac until the user chooses otherwise. This part is Proposed.

**Rules:** Never switch to the cloud silently. Always show which model a job will use. Cloud uses the user's own API key, kept in the Keychain.

**Other options:** Local only, or cloud only.

**Cost:** Two kinds of model to test for every job.

## 013: The model proposes, code decides, the user approves
**Status:** Accepted, 2026-12-26

**Why:** A file can contain text written to trick the model. If the model can only suggest known tools with checked arguments, a trick has very little to work with.

**Other options:** Let the model run commands freely.

**Cost:** One extra tap per job, and new abilities need new tools.

**Revisit if:** Tests show some jobs are safe enough to skip approval.

## 014: No automatic clipboard sync from Android in version 1
**Status:** Proposed

**Why:** Android only lets the focused app or the keyboard read the clipboard. Getting around that needs an Accessibility Service, a very broad permission to ask for.

**Instead:** A "send clipboard" button on Android.

## 015: Build the agent alongside the apps
**Status:** Accepted, 2026-12-26

**Why:** The agent and the apps have different owners (see 016), so neither should wait. The agent starts as a command that works on a folder of files and needs no app or phone. It moves behind Core's socket in chunk 3.

**Other option:** Finish sharing first, then start the agent.

**Cost:** The two halves can drift apart. The shared schemas from chunk 0 are the contract, and both sides test against them.

## 016: The project owner builds the agent, Claude writes the Swift and Kotlin
**Status:** Accepted, 2026-12-26

**Why:** The agent is the owner's strength and the purpose of the project. He has no Swift or Kotlin background and does not want that part.

**Cost:** Nobody on the team can review the app code by reading it. To make up for that:
- behaviour is covered by automated tests and a hand-run checklist for every change
- pairing and encryption use standard libraries, and someone experienced reviews that code before release
- the README said openly which parts were written with AI. The owner took that out on 2026-12-28. It still stands here and in `CLAUDE.md`

**Revisit if:** App bugs start blocking the agent work.

## 017: Apple Silicon only, macOS 14 or later
**Status:** Accepted, 2026-12-26

**Why:** The first release targets Apple Silicon, which also has the memory design that local models need. macOS 14 is available to every Apple Silicon Mac, so nobody in that group is shut out by hardware.

**Other options:** The latest macOS only, or Intel support as well.

**Cost:** Intel Macs are excluded, and features newer than macOS 14 need a fallback. Macs without a notch get the same panel at the top centre of the screen.

**Revisit if:** Intel users ask for it after the first release.

## 018: Android 12 or later
**Status:** Accepted, 2026-12-26

**Why:** Starting at Android 15 would leave out many phones still in use.

**Other options:** Android 15 or later, which is simpler to build and test.

**Cost:** Background and permission rules differ between versions 12 and 17, so chunk 2 must be tested on an old and a new version. An emulator covers versions we have no phone for.

**Revisit if:** Supporting an older version blocks a core feature.

## 019: Call it Bringback
**Status:** Accepted, 2026-12-26

**Why:** It says what makes the product different: you send something, and it brings back the result. On this date the name was free on Homebrew, PyPI and npm.

**Other options:** Sidehand, Harkara and names starting with "Drop". All are already used by similar tools.

**Cost:** Two small unrelated Android projects on GitHub use the name. This was a quick search, not a trademark check.

**Revisit if:** A conflict turns up before chunk 1 fixes the app identifiers. Changing it later means users must reinstall.

## 020: Use Pydantic AI with our own job runner
**Status:** Accepted, 2026-12-26. Replaces 011

**Why:** Our agent is one typed plan followed by checked steps, not a large graph of agents. Pydantic AI turns model output into typed plans, retries invalid ones and treats local and cloud models the same way. The job runner is ours: a small set of saved states in plain Python that we can test fully and explain line by line.

**Checked:** In a small test with version 2.84.0 and a scripted model, a plan asking for a shell command and a plan reaching outside the job folder were both rejected. The third, valid plan was accepted, saved and restored unchanged.

**Other options:**
- LangGraph. It is used in production by large companies, so this is about fit, not quality. It earns its place when a workflow has many branches or agents
- OpenAI Agents SDK. Still below version 1.0
- Google ADK. Built around Gemini first
- No framework. We would rewrite typed output, retries and model switching ourselves

**Cost:** We own resume and approval, so they need thorough tests. Pydantic AI releases often, so pin the version and upgrade on purpose.

**Revisit if:** Jobs start to need parallel branches or several cooperating agents.

## 021: Both devices act as servers
**Status:** Accepted, 2026-12-26. Replaces 007

**Why:** The owner chose it so that either side can start a transfer, as in LocalSend. The Mac can send to the phone without waiting for the phone to connect first.

**How:** Each device runs an HTTPS server. Either one can open the WebSocket. Whoever sends a file uploads it to the other device's server. If a device cannot be reached, its files wait on the sender until the two connect again.

**Other options:** 007, where only the Mac runs a server. It is simpler and exposes less.

**Cost:**
- Android can stop background work, so the phone's server is reachable only while its foreground service runs
- The phone now accepts connections from the network, so it needs its own certificate, the same checks as the Mac and the same security review
- Both sides may connect at the same moment, so a rule must pick one connection
- The Android app needs a server library as well as OkHttp. Choose it in chunk 2
- Pairing in 008 must also pin the phone's certificate. Settle that before chunk 1

**Revisit if:** The phone's server is often unreachable on a real phone in chunk 2. The messages would stay the same with only the Mac as a server, except that the phone would download files instead of receiving uploads.

## 022: Apache 2.0 license
**Status:** Accepted, 2026-12-26

**Why:** Anyone can use, change and ship the code. Unlike MIT, it includes a patent grant and says that the name is not part of the license.

**Other options:** MIT, which is shorter but silent on both points. GPL 3.0, which stops closed copies but keeps some companies away.

**Cost:** Someone can ship a closed version. Changing the license later needs every contributor to agree.

## 023: The plan format
**Status:** Accepted, 2026-12-26

**What:** A plan is a list of steps. Each step has an ID, one tool, the inputs it reads and that tool's own settings. The last step's files are what gets sent back.

```json
{"steps": [
  {"id": "s1", "tool": "ocr_image",   "inputs": ["file_01", "file_02", "file_03"], "args": {}},
  {"id": "s2", "tool": "write_notes", "inputs": ["s1"], "args": {}},
  {"id": "s3", "tool": "make_pdf",    "inputs": ["s2"], "args": {"name": "notes.pdf"}}
]}
```

**Choices and why:**
1. **Steps connect by ID.** `inputs` holds only file IDs and the IDs of earlier steps. The model never writes a path, and one validator can check every tool: the ID exists, comes earlier, and holds the right kind of data (files, text or rows)
2. **Code writes the approval text** from the steps. If the model wrote it, the text could differ from what runs
3. **Writing the notes is its own tool, `write_notes`.** It calls the model with no tools and returns only text. A trick hidden in a photo can spoil the notes but cannot add a step
4. **The planner sees the instruction and each file's name, type and size, never the contents.** Untrusted contents cannot shape the plan
5. **The planner can answer `{"cannot_do": "reason"}` instead of a plan.** Without that, a request we have no tool for pushes it to invent a plan that looks valid

**Other options:** Connect steps by file name, let the model describe its own plan, write notes inside `make_pdf`, or read the files before planning.

**Cost:**
- The plan cannot adapt to what the files contain, so a surprise in a file shows up as a failed check and a replan
- With a cloud model, the instruction and file names leave the Mac before approval, because planning itself uses the model. The app must say so when someone switches to cloud

**Revisit if:** Tests show that plans are often wrong because the planner could not see the contents.

## 024: Pair by QR code and matching codes
**Status:** Accepted, 2026-12-26. Replaces 008

**What:**
1. The Mac shows a QR code with its address, its key fingerprint and a one-time secret that expires
2. The phone scans it, connects, and checks that the Mac's fingerprint matches. It then sends its own public key with the secret
3. Both screens show the same six-digit code, worked out with a standard hash from both keys and the secret
4. The person compares them and clicks **They match** on the Mac. Only then does each device save the other's key

**Why:** The QR code proves the Mac to the phone, and never crosses the network. The matching code proves the phone to the Mac. Someone who photographs the QR code and scans it first still cannot pair, because the real phone shows an error instead of a code.

**Rules this depends on:**
- The phone shows a code only after the Mac has accepted its secret
- The Mac handles one pairing attempt at a time, and a secret works once

**Other options:** The QR code alone, as in 008. A short code typed on the phone, using a protocol such as SPAKE2. An NFC tap, which Macs do not support.

**Cost:** One more step when pairing. It protects only people who really compare the codes. Reinstalling either app still means pairing again.

**Revisit if:** Testers click **They match** without looking. Typing the code would then be safer.

## 025: Both devices prove who they are with mutual TLS
**Status:** Accepted, 2026-12-26

**What:** On every connection after pairing, in either direction, each device shows its certificate and the other checks it against the saved key. Unknown keys are refused. If both devices connect at once, the phone's connection is kept. If one device connects twice, its newest connection is kept.

**Why:** With two servers (021), the phone signing a random value from the Mac covers only one direction. Mutual TLS is one standard check for both, and we write no security protocol of our own. The connection rule gives both sides the same answer without talking first.

**Other options:** Signed random values in both directions. Comparing fingerprints to choose the connection, which works but is harder to follow in logs.

**Cost:** Certificate setup is fiddly, especially for a server on Android. Prove it works on both platforms before building on it.

## 026: One phone per Mac in version 1
**Status:** Accepted, 2026-12-26

**What:** Pairing a new phone replaces the old one, after a warning. Phones are stored in a way that allows more later.

**Why:** "Send to phone" never has to ask which phone.

**Other options:** Several phones from the start.

**Cost:** People with two phones must choose one.

**Revisit if:** Users ask for a second phone after release.

## 027: The user chooses local or cloud, with no default
**Status:** Accepted, 2026-12-26. Replaces the default in 012

**What:** The app asks the user to choose a local or a cloud model before the first job. No job runs until they choose. They can switch at any time.

**Why:** The two differ in privacy, cost and quality, and only the user can weigh those. The choice screen is also the place to say that a cloud model receives the instruction and file names before approval (see 023).

**Other options:** Local by default, as 012 proposed.

**Cost:** One more step before the first job, so the choice must be explained in a sentence or two. Sharing files needs no model and must work without choosing.

**Revisit if:** New users get stuck on the choice.

## 028: Build with Qwen 3.5 9B first, add Claude Opus 5.6 later
**Status:** Accepted, 2026-12-26

**What:** The agent is built and tested with `qwen3.5:9b` through Ollama. Claude Opus 5.6 (`claude-opus-5-6`) is the first cloud model, added in the final stages. This is about development only. The released app still offers both, as in 027.

**Why:** Qwen is free to run, so testing costs nothing. It is a 6.6 GB download, which leaves room for Xcode on a 24 GB Mac and should suit users with 16 GB. It supports tools and images, and its license is Apache 2.0. A strong cloud model later shows how much quality the small one gives up.

**Other options:** The larger models already installed, at 18 to 27 GB, are too big to run comfortably beside Xcode. Claude Sonnet 5.6 costs half as much as Opus. OpenAI and Google were not compared.

**Cost:** Until the cloud model is added, that path is untested with a real model, and the comparison in chunk 4 has to wait for it. Keep both behind one interface from the start, and test the cloud path with a scripted model.

**Revisit if:** Qwen cannot reliably write valid plans or usable notes.

## 029: What a saved key is, and which TLS we allow
**Status:** Accepted, 2026-12-26

**What:** Each device makes one P-256 key and a certificate signed by that same key. The other device saves the SHA-256 of the public key, not of the certificate. Only TLS 1.3 is allowed.

**Why:**
- Saving the key means a certificate can be renewed without pairing again
- P-256 is the kind of key that both the Android Keystore and Apple's Secure Enclave can hold in hardware
- We control both ends, so there is no old software to support. Android 12 and macOS 14 both have TLS 1.3

**Checked:** Core and a pretend phone built on a different TLS library connect in both directions. Unknown keys, missing certificates, impostors, TLS 1.2 and removed phones are refused. Breaking each check on purpose made the tests fail. Android itself is untested until chunk 2.

**Other options:** Save the certificate's hash, which is simpler but forces a new pairing on renewal. Ed25519 keys, which have weaker hardware support on phones.

**Cost:** Changing any of this later means everyone pairs again.

## 030: Pair on a separate, temporary port
**Status:** Accepted, 2026-12-26

**What:** Pairing listens on its own port, which exists only during the attempt. The phone sends the secret there with `POST /v1/pair`, then waits for the person's answer with `GET /v1/pair`. Both devices work out the six-digit code themselves, and it is never sent. The QR code lasts two minutes, and the person then has two minutes to answer.

**Why:** Pairing has to accept a phone the Mac does not know. On its own port, that exception never exists in the main server, which refuses every unknown key at all times.

**Also decided here:**
- The first phone to send the right secret is the only one that can use it. It may repeat its request if a reply gets lost
- The phone's name and key are saved in the Keychain, not in SQLite. Anyone able to change them could let in another phone
- If the Keychain cannot be read, the app says so. It never makes a new identity instead, because that would silently break the pairing

**Checked:** 16 tests with the pretend phone, including a second phone, a guessed secret, an expired code, an impostor Mac and a declined request. Breaking four of the rules on purpose made the tests fail.

**Other options:** Let unknown phones reach only `/v1/pair` on the main server. That is one port instead of two, but one mistake there would let strangers in.

**Cost:** A second listener that must open and close at the right moments.

## 031: The Mac app's identifier, and no App Sandbox
**Status:** Accepted, 2026-12-26

**What:** The Mac app's identifier is `io.github.darkangel007-design.bringback`. The app does not use Apple's App Sandbox.

**Why:**
- macOS ties permissions and settings to the identifier. An identifier should start with something we control. We own no domain, and this follows the usual form for a GitHub project
- The agent has to run as a separate Python process and use folders the person picks (010). The sandbox makes both much harder. It is required only for the Mac App Store, and we release through GitHub and Homebrew

**Other options:** Buy a domain first and use it, such as `app.bringback.mac`. Turn the sandbox on now and work around each limit.

**Cost:** Changing the identifier after release resets every user's permissions. It also holds a GitHub account name, so moving the project to another account would leave it outdated, though still working. Without the sandbox, macOS limits the damage of a bug in our code less, so our own path checks and the separate agent process matter more.

**Revisit if:** We buy a domain before the first release, or want to be on the Mac App Store.

## 032: Send any type of file, of any size
**Status:** Accepted, 2026-12-26

**What:** Bringback never refuses a transfer because of the file's type or size. The only limits are free space on the receiving device and the speed of the Wi-Fi.

**Why:** Size and format limits in similar apps are a hassle, and nothing goes through a server that would need one.

**How:**
- File bytes are streamed to disk in pieces and never held in memory whole
- A transfer that stops continues where it was
- The receiver checks for free space before it starts, and says how much is missing

**This is about sending files, not jobs.** The agent can work only on the types its tools understand. For any other file it says so, and the file still arrives.

**Other options:** A generous limit, such as 10 GB. It is simpler to test, but it would still surprise someone with a long video.

**Cost:** Very large files need their own tests, for memory use, for resuming and for a full disk.

## 033: How a file is offered, resumed and checked
**Status:** Accepted, 2026-12-26

**What:**
1. The sender offers the file with `POST /v1/files`. The answer says from which byte to start, which is past zero if part of it arrived earlier
2. The sender uploads the rest with `PUT /v1/files/<file_id>`
3. The receiver checks the SHA-256 of the whole file. Only then does the file appear in its folder

**Why:**
- The offer needs an answer at once: is there space, and where to start? A request over HTTPS gives one. So `file.offer` goes over HTTPS, and not over the WebSocket as 009 suggested for all messages. Job messages still use the WebSocket
- The file ID stays the same on every try. A lost connection, a restart or a lost answer never causes a second copy

**Also decided here:**
- A half-finished file is kept in a hidden folder for seven days, then removed
- A file never replaces another. The second `photo.jpg` becomes `photo 2.jpg`
- Received files are marked as coming from elsewhere, as AirDrop does, so macOS checks an app before it is first opened
- 100 MB of the disk is always left free

**Checked:** 5.4 GB between two copies of the Mac code at about 1.1 GB per second, using about 20 MB of memory on each side. Also dropped connections, a killed app, a damaged file, a disk that really filled up, and several files at once.

**Other options:** Send the offer over the WebSocket and wait for a message back. Send the hash at the end, which avoids reading the file twice but makes resuming harder.

**Cost:** The sender reads the whole file once before it starts. That is a few seconds for 5 GB on a Mac, and probably longer on a phone.

**Revisit if:** That first read feels slow on a real phone in chunk 2.

## 034: How the Mac finds the phone
**Status:** Accepted, 2026-12-26

**What:** The phone announces itself on the local network with Bonjour, as `_bringback._tcp`. The announcement holds the first 16 digits of its key fingerprint as `id`. The Mac looks only while a file is waiting, and connects to the announcement whose `id` matches the paired phone.

**Why:**
- Addresses on Wi-Fi change, so the address from pairing cannot be kept
- Anyone can announce anything, so this is only a hint about where to connect. The secure link (025) then checks the whole key, and nothing is sent to the wrong device
- Looking only when needed saves battery, and macOS asks for local network access at a moment when the reason is clear

**Other options:** Remember the last address and try it first, which is faster but often wrong. Let only the phone connect to the Mac, as in 007.

**Cost:** The announcement lets others on the same Wi-Fi recognise the phone when they see it again, though not its name or whose it is. The announced name must not contain the phone's name. Some Wi-Fi networks block Bonjour, and then the phone is never found.

**Revisit if:** Bonjour is unreliable on a real phone in chunk 2. The `id` could also change from day to day, so nobody can follow a phone.

## 035: How the phone finds the Mac, and where its files go
**Status:** Accepted, 2026-12-26

**What:** While a phone is paired, the Mac listens for it and announces itself in the same way as the phone does in 034, as `mac-` and the first 6 digits of its key. Files from the phone are saved in `Downloads/Bringback`. Removing the phone stops both, and hangs up on it at once.

**Why:**
- The same way of finding each other in both directions is one thing to build and explain. The announced name is ours, because macOS would otherwise announce the Mac's own name, which often holds a person's name
- Downloads is where people look for files that arrived. A folder of its own keeps them apart from everything else

**Other options:** Save straight into Downloads. Ask for a folder when pairing, which is one more question before anything works. The folder could become a setting later.

**Cost:** macOS asks once for access to Downloads. The Mac announces itself all the time while paired, where the phone in 034 is only looked for when needed.

## 036: Notes lose nothing and invent no numbers
**Status:** Accepted, 2026-12-26

**What:** Code compares the notes with the text from the photos.
- A number that is not in the text sends the notes back to the model
- If much of a photo is missing, the notes are sent back too
- A few missing lines are added by code, under "Also in the photo"
- Words in the points that the text does not have send the notes back once. While tidying real notes, the model once wrote that an enzyme "converts to" the thing it breaks down
- If several tries fail, the photos are done one by one. A photo that still fails is included just as it was read, and marked

The PDF is laid out by a small Swift program with Apple's text engine.

**Why:** In the first tries with Qwen, a whole whiteboard photo vanished without a word, and a strict check alone sometimes left the person with nothing at all. This way there is always a PDF, and it is always complete.

**Other options:** Trust the model. Refuse the job when the notes do not match. For the PDF, a Python library, which would be one more dependency and needs fonts of its own for most languages.

**Cost:** Smudges and stray marks can end up at the bottom of the notes. The check looks at words and numbers, so it cannot tell whether a sentence kept its meaning.

**Revisit if:** The 50 test jobs in chunk 4 show that the added lines are mostly clutter.

## 037: The planner sees file names, and thinks before it answers
**Status:** Accepted, 2026-12-26

**What:** The planner gets each file's name, type and size, as 023 says. Qwen runs with thinking on for plans, and off for notes.

**Why:** An earlier try showed a file name that changed the plan, so hiding names was considered. With Qwen, nine requests were tried both ways. With names hidden, "make notes from the budget photo" used every photo. With names shown and thinking on, names that gave orders were ignored, also three nastier ones at once. Without thinking, a name had worked as an order before.

**Other options:** Hide the names, and show them only at approval.

**Cost:** A plan takes 2 to 16 seconds. A cleverer name may still work one day. Then the approval screen, which shows what will really happen, and the fixed list of tools limit the harm.

**Revisit if:** A file name changes a plan in the 50 test jobs of chunk 4.

## 038: The app talks to the agent through pipes
**Status:** Accepted, 2026-12-26

**What:** The app starts the agent as a program of its own (010) and exchanges lines of JSON with it through standard input and output. `protocol/examples/agent.json` shows every message, and both sides are tested against it. The app keeps the plan exactly as it was shown and sends it back after approval, and the agent checks it once more before running it.

**Why:** Nothing else can connect to a pipe, so there is no port or socket file to protect. When the app ends, the pipe closes and the agent ends too. When the agent crashes, the app notices at once, and sending files keeps working.

**Other options:** A local socket, as the first drawing showed. It would let the agent run without the app, which nothing needs yet.

**Cost:** Only one app can talk to one agent. The MCP server in chunk 5 needs its own way in.

**Also open:** Jobs are not saved yet, so quitting the app forgets a plan that waits for approval. Release builds have no agent yet, because Python still has to be packed into the app (010).

## 039: The model reads photos itself
**Status:** Accepted, 2026-12-26

**What:** The agent shows each photo to the model and asks for the exact text. Apple's text recognition is now the second reader. It is used when the model gets stuck, and the person is then told to check that photo.

Before that, Apple's recognition finds out which way the writing runs, and the photo is turned upright.

Chemical structures are found by code, not by the model. They keep their shape in the PDF, and the step that writes notes never sees them, so it cannot change them.

"Make notes" rewrites the text. "Type this out" gives the same words as in the photo.

**Why:** The owner's handwritten biochemistry notes came back with Russian and Arabic letters. Apple's recognition guesses handwriting letter by letter, while the model knows words. On a handwritten receipt from 1969, Apple read "paintin an od man hy" where the model read "painting of an old man by". A page takes 2 to 6 seconds instead of less than 1.

Turning the photo matters as much. One of the owner's pages was stored sideways, without a note from the phone. Read like that, the model found 62 percent of the words and made some up. Upright it found 86 percent. The direction was right for 28 of 28 test photos.

**Other options:** Only stop Apple from using other alphabets, which hides the wrong letters but does not read any better. Give both readings to the model, which costs more room and lets the worse one mislead it. A model made only for reading text, which would be another download.

**Cost:**
- The model must be able to see pictures, also the smaller one for Macs with little memory
- With a cloud model, the photos themselves leave the Mac, and not only their text. The approval screen must say so
- A model can write a likely word where the photo shows another, such as "breaking" for "braching". Apple's mistakes are easier to spot. Amounts on receipts still need the check that is open for chunk 2
- Drawings such as rings of sugar cannot be written as text. The model could not say precisely enough where they are to cut them out. So the whole photo goes into the PDF (041)
- A page can be too full for one answer, and then Apple's reader takes over. The fullest test page had 350 words and fitted
- The model sometimes gets stuck and repeats itself. It then looks again at another size, before Apple's reader takes over

## 040: Our own Ollama entry, with more room
**Status:** Accepted, 2026-12-26

**What:** The agent adds an entry called `bringback-qwen3.5:9b` to Ollama and uses that. It is the same model with room for 8,192 tokens instead of 4,096. It shares the model file and takes about 1 MB.

The photos are then shown at 2,200 pixels instead of 1,600. A smaller photo is enlarged, up to twice, because the model looks at small squares of a fixed size.

**Why:** A sharp picture of one page takes 3,700 tokens, and what does not fit is dropped without a word. A request cannot ask for more room. On crops of a real page, the model found 91 percent of the words instead of 87. That is a small gain, measured on one page.

**Other options:** A stronger model that runs on a Mac with 24 GB. On the same page:

| Model | Size | Words found |
| --- | --- | --- |
| Qwen 3.5 9B, sharper picture | 7.6 GB | 90 to 92 percent, over four crops |
| GLM-OCR | 2.7 GB | 81 to 86 percent |
| Gemma 4 12B | 7.7 GB | 47 to 74 percent, and it got stuck |
| Qwen 3.8 27B | 18 GB | stopped, because the Mac ran out of memory |

Also possible: change Ollama's setting for every model, which is not ours to do. Cut the page in two, which splits lines and needs both halves put together again.

**Cost:** One more name in the person's list of models. Reading a page takes about 9 seconds instead of 6.

## 041: The photos go into the PDF, after the text
**Status:** Accepted, 2026-12-26

**What:** Every PDF made from photos ends with those photos, one on each page, upright. That goes for "make notes" and for "type this out". The plan says so before the person approves it. A photo in which nothing could be read is there too.

**Why:** Drawings cannot be typed, and reading makes mistakes, most of all with mixed languages. This way nothing is lost, and the person can compare without looking for the photo.

**Other options:** Cut out only the drawings, which failed because the model cannot place them precisely. Let the person or the model choose each time, which is one more question for little gain. That can still be added.

**Cost:** A larger file, about 0.7 MB for a page of handwriting. Someone who passes the notes on also passes on the photos.

## 042: A page can be copied as it looks
**Status:** Accepted, 2026-12-26

**What:** A new tool, `copy_page`, makes a PDF that looks like the page: typed words where the handwriting stood, and drawings, arrows and structures as clean ink in their places. The paper is taken away and printed lines are faded. The photo follows on the next page (041).

There are now two ways to turn pages into a PDF, and code refuses a third that would print the bare words:
- "Make notes" rewrites the text as short notes
- Typed, copied, digitised, extracted or "as it is" copies the page

**What is typed:** Only a line that both readers found in the same place, the model for the words and Apple's recognition for the place. A line stays as ink if
- one word of it is in doubt, or the two readers contradict each other on a number
- it is a chemical formula. The model once wrote HO-C-H for H-C-OH, which is another molecule
- typed words would land on ink that stays, such as an arrow

**Why:** The owner's notes are maps, with rings, chains and arrows between the words. A list of the words loses what belongs together. With these rules a mistake usually leaves handwriting where typing was possible, and not wrong words.

**Other options:** Only a clean scan with invisible text behind it, which is the simplest, but nothing is typed. Draw the structures again as real chemistry, which this model cannot do reliably.

**Cost:**
- About 20 seconds for a page, because the model also has to say where each line stands
- On the owner's page, about half of the lines were typed and the rest stayed as ink
- Photos that show more than a page, such as a sheet on a wooden table, come out untidy
- "Just the plain text" is not possible at the moment. Typed words can be selected in the PDF

## 043: What the Android app is built from
**Status:** Accepted, 2026-12-26

**What:**
- **Two parts.** `link` holds the pairing and encryption rules in plain Kotlin. It runs on any computer, so its tests pair with the real Mac code without a phone. `app` holds the screens and what only a phone can do
- **The key** is made inside the Android Keystore and can never be read, not even by our app
- **The camera** is Google's CameraX, and ZXing reads the code. Both work on the phone alone
- **The app's ID** is `io.github.darkangel007_design.bringback`. Android does not allow the hyphen that the Mac's ID has

**Why:** ZXing needs no Google service, so the app also works on phones without one, and nothing about the camera picture leaves the phone. The other libraries are the usual ones: Jetpack Compose for screens, OkHttp for connections, and Kotlin's own for JSON.

**Other options:** Google's code scanner, which needs no camera permission but only works with Google Play services. Scanning with the phone's own camera app and opening our app from it, which would let any other app register for the same link and catch the secret.

**Checked:** On a virtual phone with Android 17, against the real Mac code: the same digits on both sides, nothing saved before the click, and a clear message for a wrong code, a declined phone, another Mac's key, a closed Mac app and refused permissions.

**Not checked yet:** A real phone, a real camera and Android 12.

**Cost:** The app asks for the camera. The ID cannot change after the release, or people would have to install the app anew.

## 044: How the phone sends files
**Status:** Accepted

**What:** Bringback is in Android's share sheet for every type of file, and for text. A small sheet shows the progress over the app that shares. The person can hide it, and a service with a notification goes on, also with the screen off. The app itself has a button to pick files.

The phone asks the Mac's last address, and then looks for its announcement on the Wi-Fi for up to 12 seconds, twice (046). After that it says that the Mac did not answer.

**Why:**
- Sharing is where people already are when they want to send something. The sheet does not take them away from there
- The service is of the type `connectedDevice`, as planned. It ends as soon as everything has arrived or failed
- Android lets us read a shared file only for a while. The service holds on to that permission until it ends

**Also decided here:**
- Only files that another app hands over properly are accepted. A plain path could point into our own private folder, and the phone would then send it for the other app
- Text or a link becomes a small text file

**Other options:** Android's own scheduler for transfers, which may wait for a better moment while the person looks at the screen, and does not exist before Android 14. Copy every file first, which would make waiting files safe but needs the space twice.

**Checked:** On a virtual phone with Android 17: three files from the Files app at once, 400 MB with the screen off and the connection cut in the middle, a missing Mac, an unpaired phone, and another app that tries to have our own file sent.

**Cost:** If the Mac is away, the person has to share the file again. Files that wait by themselves come with the next piece, together with staying connected.

## 045: The Mac check runs once, when a pull request is ready
**Status:** Accepted

**What:** The GitHub check on a Mac runs only when a pull request is not a draft and touches something that needs a Mac. It no longer runs again on `main` after merging. The other checks run as before. The same Mac tests run on the owner's Mac before every push.

**Why:** GitHub gives a private repository 2,000 minutes a month and counts each Mac minute as ten. On 2026-12-26 about 1,830 were used, 93 percent of them by this one check. Three runs that hung took 570 minutes, and repeating the checks after merging took another 389.

**Other options:** Make the repository public, where the checks cost nothing. That is planned for the release, after someone has reviewed the pairing code (016). Pay for more minutes. Let GitHub use the owner's Mac, which means that it must be on, and that GitHub can run programs on it.

**Cost:** If two pull requests are merged without the second one knowing the first, a mistake between them shows up only at the next pull request.

## 046: The phone asks the Mac's last address first
**Status:** Accepted. Adds to 034 and 035

**What:** The phone remembers the address where the Mac was last, and asks it directly: "Is Bringback there, and on which port?" If there is no answer, it asks everyone on the Wi-Fi as before, and keeps asking the last address too. When the Mac turns up at a new address, the phone remembers that one after a file has arrived.

**Why:** On the owner's real Wi-Fi, a phone and a Mac on the same network could reach each other, but the question to everyone got no answer. Asked directly, the Mac answered at once. It is the same standard question of Bonjour, which macOS answers by itself, so neither the Mac app nor our protocol had to change.

**Not known:** Why the question to everyone got lost. The router or a VPN on the Mac may drop it.

**Other options:** A fixed port for the Mac, which may be taken by another program. Tell the phone the port while pairing, which needs a new version of the protocol. Ask every address in the network one by one, which looks like an attack on a university network.

**Cost:** If the Wi-Fi drops the question to everyone and the Mac also gets a new address, the phone cannot find it until the two pair again. Staying connected, which is the next piece, has to solve that.

## 047: How the phone app looks
**Status:** Accepted. The owner compared four looks, asked for a mix of two, and chose the colours "Berry" out of five

**What:** Violet and pink light on black, one big wavy button, and three smaller ones: Photos, Files and Copied. It is made for the dark first, and has a light version. The colours are the app's own, not the ones that Android takes from the wallpaper. What is being sent sits in the wavy shape, with a line around it that shows how far it is.

**Why:** The first look, night blue and amber, was too boring. The owner uses the dark mode for everything and expects the same from most of Gen Z.

**Also decided here:**
- Copied sends what was copied, only when it is tapped (014). Android shows a note that the app has read it
- Android's photo picker keeps the name of a photo to itself, so the file is named by its date
- Two free fonts are in the app, Unbounded and Outfit, both under the SIL Open Font License. Their licenses are in `assets/licenses`
- Small things float around the big button. They give way to a finger and lean when the phone tilts, which needs no permission. Like the light, they rest after about a minute without a touch, because moving pictures use up the battery. With animations turned off in Android's settings, they stand still
- Unpairing is a screen of its own: the person pulls the phone and the Mac apart until a cord snaps. That is hard to do by accident. A button does the same for everyone who cannot or does not want to drag, and asks for a second tap

**The icon:** a boomerang in white pencil on black paper, on the phone and on the Mac. The owner did not want the colours of the app to be repeated on the outside, and chose it after seeing four rounds of drawings. `scripts/draw_icon.py` draws it in every size. The menu bar and Android's notifications use the same shape in plain lines.

**Cost:** The fonts make the app a little under 1 MB larger. The big button and Files open the same list for now.

## 048: How the two stay connected, and how the Mac's files reach the phone
**Status:** Proposed. Adds to 007, 034 and 046

**What:** While they are paired, the phone keeps one line open to the Mac (a WebSocket). On it, the phone says at which port it takes files. The Mac then uploads files to the phone, in the same way as the phone does to the Mac (033). They land in the phone's Downloads, in a folder of our own.

If the line breaks, the phone looks for the Mac again: at once, and then less and less often, up to every five minutes. The Mac also calls the phone where it was last. So if the Mac got a new address, the phone learns it from that call.

If the Mac is there and still does not let the phone in, the phone says why: the Mac has an older version, has forgotten this phone, or lets nothing through. On the first real try, an older copy of the Mac app was open, and "Your Mac is away" did not help anyone.

**Unpairing counts for both.** Whoever unpairs says so to the other device (`pair.end`), which then forgets the pairing too. The phone says it on the open line, and the Mac calls the phone. Only the paired device can say it, because its key is checked first. If the other device is away at that moment, it cannot hear it, and the person unpairs there as well.

**Why:**
- On the owner's Wi-Fi, a search over the whole network gets no answer (046). The Mac could not find the phone that way. The phone knows where the Mac was, so it makes the first step
- Whoever sends still uploads to the other device, as decided in 007. The line only carries short messages, and later also those about jobs
- Android lets a service of the type `connectedDevice` run all the time, if it shows a notification. Ours is silent

**Our own small server on the phone:** It takes one request for each connection, only from the paired Mac, and reads nothing before TLS has checked the key. We wrote it ourselves, about 200 lines, because the well-known servers for Kotlin either do not support this kind of check or are far larger than the rest of the app. It has to be part of the review in 016.

**Other options:** Let the phone fetch files over its own connection, which needs no server on the phone but goes against 007. A server library, as above. Google's push messages, which need an account and the internet.

**Checked:** On a virtual phone with the real Mac code: photos and documents with the app open and closed, two files with the same name, 157 MB with the connection cut in the middle, a Mac that disappears, and unpairing.

**Cost:** A silent notification is always there while the two are paired. How much battery it takes has not been measured yet. Some phones, Samsung's among them, stop apps in the background to save battery, and may need to be told not to.

## 049: Sliding a photo to the Mac
**Status:** Proposed

**What:** After picking photos or files in the app, the person holds them and slides them up. On the Mac, they come out from under the notch and follow the finger. Letting go far enough up sends them, and otherwise they go back. A button sends them without sliding.

**Why:** The owner saw this in Slightdrop, which does it from Android to Windows, and wanted it here. Our notch is a natural place for something to come out of.

**How:** The phone sends a small picture once, and then where the finger is, up to 80 times a second, over the line from 048. The file itself is sent only after letting go, like any other. Without a line to the Mac, sliding still sends, and only the picture on the Mac is missing.

**The feel:** Also after Slightdrop, but drawn by us. The photo grows and tilts in the hand, a liquid drop reaches down for it on the phone, and on the Mac the notch itself turns liquid and holds on to the photo until it snaps. Bubbles burst when it is far enough to let go. With animations turned off in the system settings, none of that moves. A file that is dropped on the notch for the phone goes in the same way, and the notch panel steps aside for that second. On the phone, it falls out of the same liquid drop, but only while the app is open. Android does not let an app draw over others without a permission that we do not want to ask for, so otherwise there is a notification.

**Other options:** Slide photos from any app, which needs the permission to draw over other apps. Show the latest photos right in the app, which needs access to all photos.

**Cost:** One more step in the app, where picking used to send at once. The preview and the name can be seen on the Mac before the person lets go. Sharing from other apps works as before.

---

## 050: Copy and links between the two clipboards
**Status:** Proposed. Asked for by the owner on 2026-12-27. Goes with 014, which still holds: nothing is sent without a tap

**What:** Text goes to the other device's clipboard. The Mac also keeps it in its history, for the conversation in 051, but never what looks like a code. The phone keeps no text. A link that is shared from the phone opens in the Mac's browser. A link from the Mac opens on the phone if our app is in front. Otherwise a notification offers it, because Android does not let an app open another one from the background. On the phone there is a button for the quick settings, and on the Mac a button and a shortcut, Control-Option-C.

**Safety:** Only the paired device can send text. Only http and https links open, because other kinds could start other apps. What looks like a code to sign in with is marked as secret, and the Mac clears it after 60 seconds unless something else was copied by then. Text is never logged.

**Why not read login codes by ourselves:** Since Android 15, most apps cannot see codes in notifications, and Android 17 holds back text messages with codes for three hours. In some countries, Google Play Protect blocks apps from outside the Play Store that ask to read messages or notifications, so asking could stop people from installing the whole app. Copying the code and tapping "Send copied" takes two taps and no permission.

**Other options:** Send text as a file, as before, which nobody can paste. Sync every copy by itself, see 014.

**Cost:** The phone cannot clear a code from its own clipboard later, because Android does not let it look whether it is still there.

---

## 051: A real window for the Mac app
**Status:** Accepted by the owner on 2026-12-27

**What:** Next to the notch and the menu bar there is a window. Narrow, it is one column with the files or the conversation. Wider, it shows the list and a preview, and then the sidebar as well. The person chooses between five layouts with Command and a number: Columns, Filmstrip, Gallery, List and Side by Side. The space bar opens Quick Look. While the window is open, the app has a Dock icon and a menu bar.

**The look:** The colours of the phone app do not belong here. The owner found them "third party ish" on a Mac. So: standard controls, system greys, and the person's own accent colour, only for what is selected and for one main button.

**History:** Names, times, links and text in an SQLite database in Application Support that only this person can read. It uses the SQLite that comes with macOS, so there is no new dependency. The files stay where they are, and only their place is saved. Clearing the history also overwrites what was in it.

**Other options:** Only a list, only a conversation, or only a small window. The owner tried them as a working sample and wanted all of them in one.

**Cost:** More views to keep working. Text that is sent is now stored on the Mac, where it was not before.

---

## 052: The phone as a locked remote
**Status:** Accepted by the owner on 2026-12-27. The encryption is part of the review in 016

**What:** A tab on the phone that can lock the Mac, keep it awake and set its volume. Approving the agent's plans comes next. There are only these fixed commands. Nothing can run a program, type, move the mouse or unlock the Mac. Later, 056 and 060 added some of that behind a stricter lock.

**The lock:** Being paired is not enough. The first time, the person at the Mac has to allow it. The phone then makes a second key in the Android Keystore, which signs only once for each finger or PIN. To open the remote, the phone signs a new random number from the Mac, together with the Mac's own fingerprint. The Mac checks that, and then takes commands for two minutes after the last one. It closes by itself, so this does not depend on the phone app behaving. The app also closes it as soon as it is no longer in front.

**Face unlock:** Android lets only its strongest class of sensors use such a key. On the owner's Samsung the finger counts, and the face does not. The PIN always works.

**Locking the screen** uses a function of macOS that is not documented, because there is no public one. If it goes away, the display is turned off instead.

**Other options:** Only an unlock screen in the app, which a changed app could skip. A signature for each command, which would ask for the finger each time. Full mouse and keyboard, which would give whoever holds the unlocked phone the whole Mac.

**Cost:** It works on the same Wi-Fi only, and only while the Mac is awake.

---

## 053: Reach the Mac from anywhere with iroh
**Status:** Accepted by the owner on 2026-12-27, for the time until a release. Before a release, decide again between a relay of our own, a paid plan of iroh, and Tailscale

**What:** Outside the home Wi-Fi, the two devices find each other with iroh, a library that connects devices by their keys. It tries a direct connection first. If that fails, a relay passes the traffic on. Our own TLS with the saved keys runs inside of it, unchanged, so neither iroh nor a relay is trusted with anything. Pairing asks at the Mac whether the phone may do this, with yes already chosen, and a switch in the menu bar panel changes it later. The owner first had it off until it was turned on, but then one finds out when it is too late, away from the Mac.

**What it changes:** Version 1 was to have no relay. A relay cannot read anything, but it sees that the two talk, when, how much, and from which addresses. There are still no accounts.

**The remote grows** in this order: progress and approval of jobs, the live screen, buttons from the Shortcuts app that the person allows, and at last mouse and keyboard. Taking control asks for a second finger, and the PIN is not enough for it.

**Why iroh:** No account and no second app for the person. It is open source under MIT or Apache 2.0, with official packages for Swift and Kotlin.

**Other options:** Tailscale is proven, but everyone needs its app and an account. A server of our own costs money each month.

**Checked:** On 2026-12-27 with version 2.0.0, outside of the project. Two of our programs found each other by a key alone in about 2.5 seconds, and our TLS ran inside unchanged. A program with another key was refused, and 60 MB arrived intact. A virtual phone with Android 17 found the Mac as well, over a relay first and then directly. Both were on the same network, so a phone on mobile data is still to be tried.

**Built:** Each connection between our two apps becomes one stream in iroh, in both directions, so files, text and the remote all work from anywhere. The phone looks at home first, and only then takes the long way. The Mac answers no iroh key except the one that the paired phone has told it at home. While the person has not unlocked the remote, the phone only hears that a job waits, and never what it is.

**To know when building:** On Android, `IrohAndroid.installAndroidContext` has to run first. Android also blocks the network for an app in the background, so this depends on our connection service. The Swift package needs macOS 14.5, where we said 14.

**Cost:** The free relays are meant for development and hobby use, are limited in speed, and come without any promise. It adds about 13 MB to the phone app. Version 2.0.0 was six days old when we tried it, so the version is pinned.

---

## 054: Show the phone's screen on the Mac
**Status:** Asked for by the owner on 2026-12-27, view only and with a yes on the phone each time. Version 1 was to have no mirroring

**What:** The person asks for it in the menu bar panel. The phone then shows Android's own question, or a notification that leads to it if the app is not open. After a yes, the screen shows in a normal window on the Mac. Closing the window, the stop button on the phone, or locking a newer phone ends it. Nothing is recorded. Decision 057 added the mouse and the keyboard.

**How:** The phone's video chip makes H.264, and the phone sends it as the body of one long request to the Mac, `POST /v1/screen`. That uses the TLS and the saved keys that we have, and works from anywhere without anything new. At home it is up to 1920 pixels and 60 pictures a second, and over the internet 1280 and 30. On a slow network the phone skips pictures, because it makes the next one only once the last one is on its way. The Mac refuses a screen that it has not asked for.

**Other options:** scrcpy is excellent, but it needs developer options and a debugging permission on the phone, which the owner does not want. WebRTC adapts better to a bad network, but it is a very large library for each app, and brings its own encryption next to ours.

**Cost:** One picture that gets lost or late holds up the ones after it, which shows on a bad mobile network. Apps that protect their screen, such as banks, stay black. There is no sound yet.

**Revisit if:** It stutters on mobile data in daily use.

---

## 055: The phone as a second display of the Mac
**Status:** Asked for by the owner on 2026-12-27, who was told that it rests on something Apple does not document

**What:** The person starts it in the menu bar panel. The phone turns on its side and becomes one more display, with its real size in pixels, at the place where the person last put it. Going back on the phone, or stopping it on the Mac, takes the display away.

**How:** `CGVirtualDisplay` adds a display that only exists in software. ScreenCaptureKit records that display and nothing else, the Mac's video chip makes H.264, and the phone draws it. The bytes travel as in 054, the other way round, as the answer to `POST /v1/display`. While the network is slow, pictures are skipped before they are encoded, so none has to be thrown away afterwards.

**The risk:** `CGVirtualDisplay` has no documentation, and a new macOS may change or drop it. BetterDisplay and DeskPad use it as well. We look the classes up by name, so the app still opens without them, and says that the display could not be added. An app that uses it cannot be in the Mac App Store, where we do not plan to be.

**The permission:** macOS asks for Screen Recording. It ties that to the signature of the app, and builds without a certificate have a new one each time, so `scripts/open_mac.sh` signs with the owner's Apple certificate if there is one.

**Other options:** A dummy plug, which is hardware. Mirroring only, which gives no more room.

---

## 056: See and control the Mac from the phone
**Status:** Asked for by the owner on 2026-12-27. The lock is part of the review in 016

**What:** The phone shows the Mac's main display. One finger moves the pointer as on a trackpad, two scroll or zoom, and there is a keyboard. Without the picture, the same page is only a trackpad, for when the person sits at the Mac.

**The lock:** Whoever gets in here has the whole Mac, so this has a lock apart from the remote in 052, with its own question at the Mac and its own key on the phone. That key works only with a finger, never with the PIN, and it stops working when somebody adds a finger to the phone. Being in the remote does not open it. 053 asked for a second finger on top of an open remote. This is one finger instead, for a key that is as strict, so nobody has to unlock twice to move a pointer.

**Gestures:** Three and four fingers do what they do on a Mac's own trackpad, once for each swipe and not following the fingers. macOS has no way for apps to send its real gestures. So the Dock gets the messages that macOS itself uses for Mission Control, which Apple does not document, and the desktops change with ⌃← and ⌃→, which the person can turn off in the settings of the Mac. Starting the program inside of the Mission Control app does not work: macOS stops it at once.

**What stays impossible:** The agent has nothing to do with it, and there is still no way to run a command. The phone sends only what a mouse and a keyboard could do.

**It locks** when the person leaves the page, turns the phone off or presses close, and by itself after five minutes in which nothing is shown or touched. The page does not appear in screenshots or in the list of recent apps.

**The permissions:** macOS wants Accessibility for the pointer and Screen Recording for the picture. Both are asked for right after the person at the Mac has allowed the phone, because nobody can answer them from away.

**Cost:** With several displays, the picture shows only the main one, and the trackpad reaches all of them. The login screen of a locked Mac cannot be used from the phone. Changed by 060, except after a restart.

**Testing:** A virtual phone may have no finger. A build with `-PforVirtualPhone` takes its PIN instead, and must not be put on a real phone.

---

## 057: Mouse and keyboard on the mirrored phone
**Status:** Asked for by the owner on 2026-12-27. It changes 054, which was view only

**What:** Over the mirrored phone, the mouse is a finger: click, long press and drag. Two fingers on the trackpad scroll, a right click or Escape goes back, and what the person types goes into the active text field. ⌘C, ⌘V, ⌘X and ⌘A work with the phone's own clipboard.

**How:** Android gives an app only one way to touch other apps without developer options, and that is an accessibility service. The person turns it on once in the settings of Android, after a page of ours that explains it.

**What keeps it small:** The service gets no events and may not read the window content, so it cannot see what is on the screen. The app passes something on to it only while the phone shows its screen on the Mac, which needs a yes in Android's own question each time. It does nothing while the phone is locked, so nobody can unlock it from the Mac. Only the paired Mac can say anything at all.

**Other options:** scrcpy with USB debugging, which the owner does not want. A Bluetooth keyboard and mouse, which the Mac cannot pretend to be. A keyboard app of our own, which would only type.

**Cost:** The permission is a powerful one, and Android says so in strong words. Typing needs Android 13 or later. For an app from outside of the Play Store, Android may first want "Allow restricted settings" on the app's own page, and a phone with Advanced Protection refuses it. Google Play has strict rules for such services, so a release there would need its approval.

---

## 058: Several saved phones, one in use
**Status:** Asked for by the owner on 2026-12-27, like the devices in the Bluetooth settings. Version 1 was to have one phone per Mac

**What:** Pairing adds a phone and does not replace the one before. The menu bar panel lists all of them, and a click puts another one in use. The person can also switch on the phone, with a button or by just sending something. Unpairing is about one phone, and the others stay.

**How:** Every saved phone may connect, but the Mac has one that is in use. The others keep a quiet line open, which shows that they are in reach and makes switching quick. In one place, before anything else is looked at, the server refuses everything from a phone that waits, except for unpairing. On its line, such a phone can only take its turn, unpair, and say how to find it from anywhere. When the turn changes, the Mac hangs up on everyone, and each phone hears on its new line whether it is in use. So nothing that was open for one phone goes on for another.

**Each phone has its own:** key for the remote, key for control, and permission to come from anywhere. The person allows them once for each phone, and switching does not lose them.

**Why the phone may switch by itself:** It is paired, and its person has it in the hand. Asking at the Mac each time would make it useless for the moment when somebody is not at the Mac.

**Other options:** Several phones in use at once, which would need a choice for every file and every question. Refusing the others altogether, which would leave them searching for a Mac that is there.

**Cost:** Whoever has a saved phone in the hand and can unlock it can put it in use. That was so with one phone as well, and unpairing it on the Mac ends it.

---

## 059: Large buttons in place of tiny targets
**Status:** The owner said on 2026-12-27 that a whole Mac on a phone is too small to hit anything, and left the way to Claude. How it feels on a real phone is still to be seen

**The problem:** A button on the Mac is about 20 points high. On a phone held upright, that is less than two millimetres. Buttons for keys alone do not solve that, so there is less to aim at in the first place.

**What:** The phone shows the open apps of the Mac as large pictures, and the menus of the app in front as a list with rows for a thumb. Next to that are one tap for what people do all the time, ⌘ ⌥ ⌃ ⇧ that stay on for the next tap or letter, and all keys around the letters. For what still needs aiming, the picture starts twice as large when the phone is upright, follows the pointer, and shows a ring around it.

**How:** macOS shows the menus of other apps to whoever may move the pointer, so it needs no new permission. The phone asks with `POST /v1/desk` and the token of the open control. The Mac chooses something in a menu only if what the person has seen is still at that place. The Apple menu is left out, because it can shut down the Mac.

**Other options:** Making a click jump to the nearest button, which would sometimes press what nobody meant. A page of numbers over everything that can be clicked, which has to be learned.

**Cost:** Some apps, mostly those made with web technology, fill a menu only when it is opened, so a few items may be missing.

---

## 060: Unlock the Mac from the phone
**Status:** The owner chose on 2026-12-27 to keep the password on the phone. Tested on his Mac with macOS 27: typing at the lock screen works, also while the display is dark. It is part of the review in 016

**The problem:** 052 and 056 left the lock screen out on purpose. So a Mac that is locked, as it should be when nobody is there, cannot be used from away.

**What:** The person types the Mac's password on the phone once. The phone keeps it encrypted with a key that needs a finger each time, never the PIN, and that stops working when somebody adds a finger. To unlock, the phone sends it over the paired connection, together with the token of an open control (056), and the Mac types it. That is one finger to open control and one for the password, because Android gives each use of such a key its own finger. The Mac never saves it, so a stolen Mac does not hold it.

**The limits:** The Mac types only while the lock screen is there, and looks again before each letter, so that the password cannot end up in another window. It tries once and does not repeat a wrong password, and the phone forgets a saved one that was wrong. After three wrong ones, somebody has to unlock it at the Mac. It locks again when the phone leaves, or after five quiet minutes, but only if the phone had unlocked it. The password is never in a log.

**Other options:** Typing it on the phone each time is safer still, and slower. Saving it on the Mac, as similar apps do, would leave it on the device that may be stolen. Apple's Screen Sharing would need another app and open a second way in.

**Cost:** Whoever has the unlocked phone and the finger has the Mac. The Mac must be awake and somebody must have logged in since it was started, because Bringback does not run before that.

---

## 061: The Mac watches itself while it is locked
**Status:** Asked for by the owner on 2026-12-27. He agreed to photos instead of a video that runs all day

**The problem:** Whoever wants to reach the Mac from away has to leave it awake, and cannot see who is near it.

**What:** A switch, on the Mac and in the phone's Remote. While the Mac is locked, it takes one photo when somebody touches it, types a wrong password, pulls the charger, moves the lid or unlocks it there. The photo goes to the phone in use, over the paired connection, and a notification shows it. While the phone cannot be reached, alerts wait on the Mac.

**The limits:** The camera has to be allowed at the Mac once. Until then, the phone cannot turn this on. The green light of the camera is on for every photo, which macOS does not let apps change. There is no sound and no video. The first ten seconds after locking do not count, one visit is one alert a minute, and 30 alerts are the most until the Mac is unlocked. What the phone itself does while it controls the Mac is no alert.

**Where photos stay:** On the phone in a folder that only this app can read, for 30 days, and never in the gallery or a backup, unless the person puts one there (087). They stay after unpairing, because a thief at an unlocked Mac could unpair. On the Mac, only until the phone has saved them.

**Other options:** A video all day, which needs a lot of storage that nobody looks through. Google Drive, which needs an account and a sign-in, and helps only if the phone is lost or off. It can be added later.

**Cost:** The Mac stays awake while it watches, also on battery. Closing the lid makes it sleep, so that alert may arrive only once it is awake again. People who live with the owner may be in a photo, so they should know.

**The owner is no alert:** After his first days with it, the owner asked why he got a photo of himself each time he unlocked his own Mac. Now a finger on the sensor, or an Apple Watch, causes no alert. macOS does not tell apps how a Mac was unlocked. So the app looks at how many keys were pressed in the last minute, and never at which. A password takes at least four. Somebody who touches the Mac or opens the lid may be the owner on the way to the sensor, so that photo waits 20 seconds and is deleted if a finger follows. A typed password still causes an alert, because somebody else could know it. So does a wrong one, and pulling the charger, both at once.

**Changed in 060:** Whoever closes See and Control after unlocking the Mac is asked whether it should lock. In every other case it still locks.

---

## 062: One request, a plan for both devices
**Status:** Asked for by the owner on 2026-12-27. Stage 1 of 6: it plans, and nothing runs yet

**What:** The person says what they want on the Mac or the phone, in their own words. The agent answers with a plan of fixed steps, with one question, or says that it cannot do it. After a yes, code runs the steps. This is the heart of the agent. The photo jobs become some of its tools.

**The tools:** Open an app, a web page or a file. Find a file. Put a file, a text or a link on the phone. Add an entry to the phone's calendar. Lock the Mac. The list is short because every tool more makes the plans of a small model worse.

**Same format as 023:** Steps connect by ID, code writes the sentences the person reads, and the plan that was approved is the one that runs. New is a step that hands nothing on, such as opening an app.

**Rules that code checks:** Links are only http and https. Nothing opens after the Mac is locked. A calendar entry is not in the past. A file that was looked for is also used. A plan that breaks one goes back to the model with the reason, twice at most.

**No tool for:** Deleting, paying, changing settings, running commands, and anything that reaches another person.

**Other options:** Let the model act step by step and look at each result, as coding agents do. It can handle surprises, but nobody can approve what is not decided yet. It may be needed later for looking only, such as at which files exist.

**Cost:** The plan is made without knowing which files exist, so "the file from step 1" is all the person sees at first. Stage 2 has to show the file it found before it opens or sends it.

**Revisit if:** People often change the plan because it did not know something it could have looked up.

---

## 063: Compare with Claude through Claude Code while building
**Status:** Asked for by the owner on 2026-12-27. Changes 028, which kept Claude for the final stages

**What:** The same requests go to Qwen on the Mac and to Claude through the Claude Code program, side by side. Claude Code uses the plan of the person who is signed in, so there is no API key. It is for building and testing only.

**Why:** A strong model shows whether a mistake comes from the small model or from our own instructions. The owner wants to see the difference.

**The limits:** Anthropic allows this for one's own use. An app for other people has to use an API key, so the released app will not offer it, and 027 stays as it is. Tools that turn a Claude plan into an API for any program are not used, because they get around that rule.

**What Claude Code may do here:** Only fill in the form. It starts with no tools, in an empty folder, without the settings, plugins and hooks of this Mac, and with no API key even if there is one.

**Cost:** The words of the request go to Anthropic, so the command says so and never does it by itself. Every run counts against the limits of the plan. Starting the program takes time, so its speed is not that of the API.

---

## 064: Speak to the agent on the Mac too
**Status:** Asked for by the owner on 2026-12-27, with a name to call as with Siri. He chose "Hey Bringback" the same day. Whether a spoken yes counts is open

**What:** Speaking is the main way to ask, on the Mac as well as on the phone. Typing always works too. The words appear on the screen while the person speaks, and then the plan.

**How:** Speech becomes text first, and the text goes to the planner as if it had been typed. macOS does this for English without the internet, so the voice stays on the Mac. Hindi is not available that way on the Mac where this was checked.

**Calling it:** The person says its name and goes on talking, because holding a key is a hassle. Apple's own speech recognition listens for the name on the Mac, and no sound is kept. It is a switch that starts off, since the microphone is then on all the time and macOS shows its orange dot. It does not listen while the Mac is locked.

**What a test showed:** With four computer voices, Apple's recognition wrote "Hey Bringback" as "Hey, bring back" or "Okay, bring back" every time, also with the name given as a hint. So the app has to look for those words, and only at the start of what somebody says. It needed less than 0.1 seconds for 3 seconds of speech. This API needs macOS 26.

**Changed on 2026-12-28:** It woke up when somebody only talked about the app. Words arrive one by one, and "Bring back" counted before the rest of the sentence was there. Now only "Hey" and the name count at once. "Okay", "Here" and other things that macOS writes for "Hey" count only if a request follows, or if nothing else is said. If "Hey, bring back" goes on with "the old one", the panel goes away. The name alone, without a greeting, does not count any more. Three computer voices with 14 sentences each went through Apple's recognition: all calls were heard, and nothing else.

**How it is built:** The app takes the Mac's own microphone, because the one in Bluetooth headphones makes music sound bad while it is on. Apple's `SpeechDetector` lets only speech through. Without it, macOS wrote "Yeah" in a silent room. Words without the name go nowhere, and none are written to the log. A pause of about two seconds ends the request. A question from the agent is answered without the name. "Never mind" closes the panel. So far the plan is only shown, and nothing runs.

**What the second test showed:** Computer voices were played from files into the same code as the microphone's, with the real Qwen behind it. An ordinary sentence with "bring back" in it did nothing. Two requests, one with a pause after the name, gave the right plans, after 5 seconds and after 15 when the model had to load first. The app itself used about 2% of one processor core. What Apple's speech service uses on top is not measured, and neither is a real voice or a noisy room.

**Older macOS:** The switch says that it needs macOS 26. `SFSpeechRecognizer` would work on older versions, but has a limit of about a minute at a time. It has to be added and tested before the release, or the owner decides that voice needs macOS 26.

**Other ways to hear a name:** LiveKit WakeWord is made for this and says it needs under 2% of one processor core. It wants an account and a training run for each name, so a new app name means training again. It is the next choice if Apple's uses too much battery or wakes by mistake too often. Porcupine needs an access key, and its free plan is reported to have ended. sherpa-onnx needs no training, but its pages show no way to do this from Swift.

**Other options for the speech:** A model that listens by itself. It hears tone and corrects names better, but needs the cloud, and the person could not see what it understood before the plan.

**Cost:** Listening all day uses some battery, which is not measured yet. "Bring back" are ordinary words, so it will sometimes wake by mistake. That shows a panel and does nothing. The microphone needs a permission. Names of apps and files are often misheard, so the recogniser should get the list of installed apps.

**Revisit if:** Plans are often wrong because words were misheard.

---

## 065: Do harmless things right away, and ask only when it matters
**Status:** Decided by the owner on 2026-12-27, after his first try: "if I want to open something, you just open it right away"

**What:** A spoken request runs without a yes if every step is one of these: open an app, open a web page or a file, put a text on the person's own phone, lock the Mac. Everything else shows its plan and waits: a file that leaves the Mac, a calendar entry, and any plan with more than five steps. One such step holds back the whole plan.

**Who decides:** Code does, from a fixed list in `QuickAction.swift`. The model still only proposes. It cannot mark a step as harmless, so a mistake or a trick in some text cannot skip the question. A new tool asks first until somebody adds it to the list.

**No model for the simplest requests:** "Open Spotify", "lock the Mac" and "open WhatsApp and lock the Mac" are understood by plain code that knows the names of the apps. With computer voices, that took about one second after the last word, and about nine with the model on the first real try. Everything that is not completely clear goes to the model.

**For later:** "Lock the Mac at 11 tonight" once gave a plan to lock it now. So a plan from the model always asks if the person named a time or a condition.

**Made-up pages:** In one test, Qwen opened a web address that nobody had said. So a page from the model opens at once only if its name was in the person's words, and otherwise asks.

**Who does it:** The Mac app, and not the agent. Only the app has the permissions and talks to the phone (rule 2), and it checks each step again, so only web pages can be opened as links.

**Other options:** Ask every time, which was built first and felt slow and silly. Let the model decide what needs a yes, which would let it be talked out of asking.

**Cost:** Anyone near the Mac, or a video, can say the name and open an app or a web page, or lock the Mac. None of that changes or sends away anything. There is no Undo for these, because there is nothing to take back.

**Revisit if:** Something on the list turns out to do harm, or he is asked too often.

---

## 066: Find files by voice, and answer faster
**Status:** Asked for by the owner on 2026-12-27

**Finding:** The app looks in Desktop, Documents and Downloads, and macOS asks once for each. Spotlight searches all of it, and the app looks into the top folders by itself, because Spotlight needed minutes to notice new files. Every word has to be in the name. If there is no such name, it looks for the words in the text of the files, and then always asks. The search took about 0.1 seconds.

**Before a file is used:** The person sees its real name, folder and date, and chooses if several fit. Only documents, pictures, sound, video and archives count. Programs, scripts and web pages do not, because opening one can run something. The app checks the file again right before it is used, after following links. Opening the only file that fits happens at once. Putting a file on the phone always needs a yes, as the safety rules say.

**Faster:** Three things. "Put the fee receipt on my phone" is understood by code, if there is such a file. Qwen first answers without thinking, and that counts only for simple steps. For calendar entries, texts, questions, refusals and changes of mind it thinks, because it made its mistakes there. And the model starts when the person pauses, and not once the pause is over. The answer waits for the end of the pause.

**Other options:** A smaller model, which would need its own tests. No thinking at all: 17 of 20 practice requests were right, with wrong days in the calendar.

**Cost:** After a request, the model stays loaded for half an hour and takes about 8 GB of memory. Folders other than the three are not searched yet.

**Revisit if:** He keeps files somewhere else, or 8 GB is too much for the Macs of other people.

---

## 067: The whole screen of the Mac, and nothing on top of it
**Status:** Asked for by the owner on 2026-12-27, after using See and Control

**Sharper:** The phone got at most 2400 pixels of a screen that has 3840, and 1280 from anywhere. In a test with a page of text, that lost far more than the video did: 26 dB, and 37 with every pixel. More data for the same pixels gained almost nothing. Now the phone asks for as many as it can draw sixty times a second, up to 3840. From anywhere it is 1920, with twice the data. If a phone promises too much, it goes back to 2400 by itself.

**Rotate:** A button turns the page also while the phone's own rotation is locked, and it stays that way for the next time. The picture goes on while it turns.

**Close:** It has a place of its own beside the picture. On the picture, it covered the Mac's Apple menu.

**Cost:** On the same Wi-Fi up to about 25 megabits a second while much changes, and 14 thousandths of a second instead of 7 for each picture on the Mac where this was measured.

---

## 068: Hear the name at once, and notice what was not meant
**Status:** Asked for by the owner on 2026-12-27, who found it slow and had to call it more than once

**Why it was slow:** macOS hands over words about once a second, and works out the end of a sentence only a second or more after it. With six computer voices, a request began 1 to 1.6 seconds after the last word. macOS also wrote "Here, bring back" or "He'd bring back" now and then, which the app did not take for its name.

**What:** The app notices silence by itself, and tells macOS after a quarter of a second that the sentence is over. Now 18 of 18 requests began 0.1 to 0.3 seconds after the last word. Only speech goes to the recogniser, with 0.4 seconds from before it, so the first letter is not lost and a silent room costs almost nothing. This takes the place of Apple's `SpeechDetector`. What macOS mishears counts as the name too, but only as the first thing somebody says.

**What was not meant:** "Nothing", "sorry, not you" and the like close the panel at once, in code. For everything else, the model can answer that the words were not for it, and then the panel closes without a word. It was right about all 10 test sentences of that kind, and still about all 20 practice requests.

**Going on:** After "open Spotify", the app takes "and lock the Mac" for two more seconds without its name.

**Other options:** Apple's `DictationTranscriber`, which missed the name more often. LiveKit WakeWord stays the next choice, see 064.

**Cost:** The model is now loaded whenever the name is heard, also for requests that do not need it. A pause in the middle of a sentence cuts it in two, and the app puts it together again.

---

## 069: The phone as microphone and speaker of the Mac
**Status:** Asked for by the owner on 2026-12-27, as very important: from away, the Mac's own microphone hears the wrong room

**What:** In See and Control, the person chooses Mac or phone for the microphone and for the speaker, each on its own. The choice is kept for the next time. It works only while that page is open, with the same lock as the pointer.

**Speaker:** macOS records what apps play, with the permission that showing the screen has already. The Mac's own speaker is silent meanwhile and comes back afterwards, also after a crash. On the same Wi-Fi it is two channels without any loss, about 1.5 megabits a second, and from anywhere one channel with a quarter of that. Sound from programs without an app is not recorded.

**Microphone:** macOS lets apps hear something else than a real microphone only through a driver. Ours is one C file with one device. The app plays the voice into it, and it becomes the Mac's microphone until the voice ends. Then the one from before is back. "Hey Bringback" listens to it as well.

**The driver:** It runs in a process of its own that macOS guards, without files or network, and not in the kernel. A person installs it from the app with their password, which macOS asks for and the app never sees. `mac/Microphone/build.sh --check` asks it everything that macOS asks and sends sound through it, with checks for memory mistakes, before it is ever installed. To remove it: `sudo rm -r /Library/Audio/Plug-Ins/HAL/BringbackMicrophone.driver`, and restart the Mac.

**Other options:** BlackHole does the same, but its license (GPL-3.0) does not fit into this app. Only "Hey Bringback" could hear the phone without a driver, but not the dictation in other apps, which is what the owner needs. Compressing the sound saves data, but adds delay and more that can break.

**Cost:** One more thing to install, and to sign for the release. A person with a screen that cannot be silent hears the sound in both places.

**Revisit if:** The voice from anywhere breaks up on a slow connection.

## 070: Public before the release
**Status:** Accepted by the owner on 2026-12-28

**What:** The repository is public from now on, so that a few people can build the apps and say what they find. This is a beta, not the release in chunk 6.

**Why:** Feedback from others matters more now than a finished app. In a public repository the checks of GitHub cost nothing either (045).

**Other options:** Invite the testers to a private repository. On a personal account they could then change the code as well.

**Cost:** The review of pairing, encryption and unlocking (016) has not happened yet, and everyone can read that code now. The README and `SECURITY.md` say so, and ask testers to keep sensitive Macs out of it. What was public once cannot be taken back.

## 071: Ready files for beta testers
**Status:** Accepted by the owner on 2026-12-28

**What:** `scripts/make_beta.sh` makes a disk image for the Mac and an APK for the phone. They go on the releases page of GitHub, marked as a pre-release. This is not the release in chunk 6.

**Why:** Testers should not need Xcode and Android Studio to try it.

**How it is signed:** The Mac app has only an ad hoc signature, so macOS blocks it until the person allows it once in System Settings. The free certificate on the owner's Mac would name his Apple account to everyone, and helps nobody else. Without a certificate there is also no hardened runtime, because that would refuse the app's own library. The APK has the test key of the owner's computer.

**Other options:** The Apple Developer Program costs 99 dollars a year and takes the warning away. Google Play has test groups, but asks for an account and more for a new developer.

**Cost:** macOS sees every new beta as another app and may ask for its permissions again. The APK has to stay on this one key, or testers must uninstall first and pair again. The Mac app has no agent yet, because Python is not packed into it. "Hey Bringback" only does what needs no model.

**Before the release:** a certificate and notarization, a key of its own for the APK, and the licenses of the Android libraries inside the app.

---

## 072: A security review of the beta, and its fixes
**Status:** Accepted by the owner on 2026-12-28

**What:** Before wider testing, the whole link between the two devices and the way files are taken in were attacked on purpose: a stranger's connection, a paired phone gone bad, broken and forged messages, absurd sizes, tricky file names, home-network links, and a flood of silent connections. The holes that turned up were fixed, each with a test that fails without the fix. See `HostileTests.swift` (Mac) and `HostileTest.kt` (phone).

**What was found and fixed:**
- A message with deeply nested brackets ended the app, also before anybody was paired, because reading it used up the memory for calls. Now the depth is checked first (`MessageText`), on every message from outside.
- Many silent connections from the same place on the Wi-Fi could keep the real phone out, on both devices. Now the oldest unchecked one makes room.
- A file name could be turned around or made invisible, so a program could look like a picture, or a file could hide. The name is now cleaned before it is shown or saved.
- A shared web link that led to the router or another device at home was opened by itself. Such a link is now only copied, never opened.
- A file size just below the largest whole number slipped past a check and then overflowed a sum. The size is now held to what the schema allows.
- A preview in a drag was any picture that macOS reads; now only a JPEG, as the phone makes.
- If the app was quit while a phone had unlocked the Mac from away, it stayed unlocked. It now locks again on quit.

**What held:** pairing, the mutual TLS and the saved-key check, the locks on remote control and unlocking, and the agent, which treated instructions hidden in a photo or a file name as plain text and ignored them.

**A known limit of the beta:** the Mac app has only an ad-hoc signature and no hardened runtime (071), so another program already running as the person could inject code into it. The paid certificate and notarization before release close that. The dependency from the camera library with a known hole (Guava) was pinned to a fixed version.

**Still off:** on GitHub, Dependabot and secret scanning. Turning them on is free for a public repository and is worth doing.

---

## 073: Cancelling a file leaves nothing behind
**Status:** Accepted by the owner on 2026-12-28, who asked for a way to cancel

**What:** A file on its way can be cancelled where its progress is shown: at the notch, and on the phone's sending page. The sender then asks the other device to throw away what it has, with `DELETE /v1/files/<file_id>`.

**Why:** Cancelling was only in the menu bar panel and in the phone's notification, where nobody looks. And a cancelled film left up to its whole size in a hidden folder for seven days (033).

**How it stays safe:** Only the device that offered a file can remove it, only while it is unfinished, and the ID is checked before it is used as a path.

**Other options:** Keep the half for a while, so that sending again continues. That would need its own rule for when to give up, and the person has just said that they don't want it.

**Cost:** If the other device is out of reach at that moment, or has an older version, the half stays for the seven days as before. On the phone, one button cancels everything that has not arrived. On the Mac it is one file at a time. Only the sender can cancel so far.

---

## 074: Sharing the notch with other apps
**Status:** Accepted by the owner on 2026-12-28, who wants it to be the person's choice

**What:** If another app has a window at the notch while a file is dragged, Bringback opens either beside it or on top of it. The person chooses in the menu bar panel, where the row appears only while there is such an app. The same menu can quit the other app. Until somebody chooses, it opens beside.

**Why:** macOS gives a dropped file to the window in front. The owner's other notch app sits one level higher, so files had to be dropped there first and dragged on from there. Opening beside it takes nothing away from the other app, which is why it comes first.

**How:** macOS tells the owner, the place and the level of any window without a permission. Bringback looks a few times a second, and only while a file is dragged or its panel is open. On top means one level above the other app and no more, so the file under the pointer stays visible.

**Other options:** Always on top, which starts a race that the other app can win with its next update. Turning off the other app's drop area for it, which macOS does not allow.

**Cost:** An app that covers the whole width of the screen is not recognised as a notch app. Quitting the other app ends all of it, not only its notch, and it may come back at the next login.

---

## 075: The person picks the folder for received files
**Status:** Accepted by the owner on 2026-12-28, who asked for it on both devices. Changes the last part of 035

**What:** Each device has its own setting. Without one, files go to `Downloads/Bringback` as before. Files that have already arrived stay where they are.

**On the Mac:** any folder, also on another disk. Half-finished files wait in a hidden folder inside it, so a large film needs no space on the Mac's own disk. A change starts the receiver again, and the phone comes back by itself.

**On the phone:** a folder that was picked in Android's own picker, which is the only way for an app to write outside of Downloads without access to all files. Only the phone's own storage and its memory card, because a cloud folder cannot continue a file. Until a file is complete, it has a hidden name there.

**If the folder is gone:** files go to Downloads, and the setting says so. The other way would be to refuse them, and then a disk that is not connected would stop everything.

**Other options:** Ask each time, which is a lot of asking. Access to all files on the phone, which is far more than this needs.

**Cost:** Some folders cannot be picked, because Android forbids it: the top of the storage, and Downloads itself. What the agent makes still goes to `Downloads/Bringback` on the Mac.

---

## 076: A black screen at the Mac while the phone controls it
**Status:** Accepted by the owner on 2026-12-28, after he tried it on his Mac. That a touch locks the Mac was Claude's proposal, and he kept it

**What:** With Private on, the Mac's displays are black for everybody in the room, while the phone sees everything. The phone remembers the choice. A locked Mac turns black before the phone unlocks it, and if it can't, it stays locked.

**A touch locks the Mac:** The wish was that the screen comes back when somebody uses the trackpad. Then anybody in the room could see the work by touching it. So the Mac locks first, and what comes back is its lock screen. Its owner unlocks it as always, and the black is gone. Small movements, as from a table that shakes, do not count.

**After a touch,** the phone says that the Mac has locked and offers to unlock it on the same page, with a finger, and it stays black (`control.state`). If somebody unlocks it at the Mac, with Touch ID or the password, its screen comes back, and the phone goes on with the picture.

**When the phone leaves,** the Mac locks as well, unless the person has chosen to leave it unlocked.

**How:** Black windows over every display, which the recording for the phone leaves out. The displays are also darkened, because no window can cover the pointer. That is not part of any recording. The lock screen cannot be covered, so while the phone types the password, only the darkening hides it, and nobody can count the dots. That is so on every unlock from the phone, also with Private off. That macOS lets the lock screen go dark was tried on the owner's Mac with macOS 27. What the phone does carries the number of our process, and what a hand does carries none, so the two can be told apart.

**Other options:** Only darkening, which other apps undo. Turning the display off, which also ends the picture for the phone. Another user session, as in Apple's Remote Desktop, which only Apple can do.

**Cost:** If the app ends by itself while the screen is black, macOS shows the screen again without locking it. Sound is not hidden, but it can play on the phone. Whoever stands behind the phone still sees it.

## 077: A player that stays with the phone's microphone
**Status:** Fixed on 2026-12-28, after the owner spoke to an app on the Mac from away and no text came

**Why:** The voice was played into our microphone with Apple's `AVAudioEngine`. When the Mac's microphone changes, that goes back to the Mac's own speaker and stops. The change is exactly what happens here, so the voice ended after half a second. The app still said that the phone was the microphone, and other apps heard silence.

**How:** Apple's older `AudioQueue`, which can be tied to one device and stays there. If it takes none of the voice for a second, the app writes that into the log and begins again with a new one. If there is no new one, the phone is told, as when the driver is missing.

**Other options:** Starting `AVAudioEngine` again after each change. It would play the voice through the Mac's speaker until it is back in place. Changing the microphone first and waiting a moment, which breaks again with the next change.

**Tests:** `BRINGBACK_CHANGE_MICROPHONE=1 pytest scripts/tests/test_microphone.py` plays a tone as the phone and listens as an app would. It needs the driver and changes the Mac's microphone for three seconds, so it runs only when asked for.

**The first try, 2026-12-29:** The owner had to choose the phone twice before it was heard. The log ruled out a lost connection, but not what it was. Three things could cause it, and all three were changed. The app waits until macOS really uses the phone before it tells "Hey Bringback", in place of 0.3 seconds. The phone begins to record again when Android hands it nothing but zeros. An old line that ends late does not take the microphone away from a new one. The app now writes down after three seconds how loud the phone was and whether macOS used it, so that the next time shows which one it is.

---

## 078: The phone as a call when it is microphone and speaker
**Status:** Asked for by the owner on 2026-12-28, after what the Mac said came back as if they had said it

**Why:** The phone's microphone hears its own speaker. An app that listens on the Mac then takes the Mac's voice for the person's, which is annoying in a conversation and dangerous where words can approve something. Android can take the echo out, but only if it knows of a call. Our app asked for the microphone of a call and played the sound as music, so Android did not know what to take out.

**How:** With both on, the phone tells Android that there is a call on its speaker, and plays the sound as part of it. With only one of them, or with headphones, nothing changes, because the sound is better outside of a call.

**Other options:** Our own echo removal, which is hard to do well and has to be tuned for each phone. Silencing the microphone while the Mac plays something, so that nobody can interrupt. That is what is left if a phone does it badly.

**Cost:** With both on, music sounds like a call, and the phone's volume keys change the volume of calls. A Bluetooth speaker counts as headphones, because Android does not tell them apart, so its echo stays. How well it works depends on the phone.

---

## 079: The phone draws the pointer, and shows any display
**Status:** Asked for by the owner on 2026-12-28

**Why:** The pointer was part of the recorded picture. It had to travel to the Mac, be recorded and come back, while the ring on the phone followed the finger at once, so the two never were in the same place. And people with more than one display could see only the main one.

**How:** The phone asks for a picture without the pointer, and draws one where the finger wants it. It also says which display it wants, and the Mac says how many there are. Both are headers and no new fields, so that phones and Macs with the version before still understand each other. Places then mean that display.

**Other options:** A faster picture, which can never be as fast as the finger. All displays at once, which would be too small to read on a phone, as the owner said.

**Cost:** The pointer stays an arrow, also over text and links. What it drags still comes with the picture, a moment later. If somebody moves the Mac's own mouse, the phone does not show that.

---

## 080: Buttons as narrow as the person wants
**Status:** Asked for by the owner on 2026-12-28

**How:** With the phone on its side, a bar between the picture and the buttons can be dragged. Below the width that the words need, it becomes a strip of icons. A tap does the same, for people who cannot drag. What does not fit into a strip, such as the list of apps, makes it wide for as long as it is open.

**Other options:** Hiding the buttons completely. On a phone, the picture is then no larger than with the strip, because its height is the limit, and the way back would be hard to find.

---

## 081: No accessibility service in the app that people download
**Status:** Done on 2026-12-28, after a tester on a Samsung phone with Android 17 saw "App not installed". Without the service, it installed there

**Why:** In some countries, among them India since 2024, Google Play Protect refuses every app that comes from a browser, a chat or a file manager and has an accessibility service. Ours is only for the Mac's mouse and keyboard on the phone (057). Over a cable, the same app installs, so nobody here had noticed. After Play Protect says no, Android only shows "App not installed".

**How:** The beta script builds with `-PwithoutTouch`. The service has a manifest of its own, which is left out then, and the app says so when somebody wants to use the mouse. The script refuses to pack an app that still has the service. Built from the source, everything is there.

**Other options:** Asking testers to install over a cable, or to turn Play Protect off. The first is too much to ask, and the second makes their phones less safe. Asking Google for an exception, which can come later and does not help now.

**Cost:** The download lacks one feature. Play Protect still recommends a scan for an app that it does not know, and people have to find "Install without scanning" behind "More details", or let it be scanned.

---

## 082: No more pixels than the phone's video chip can draw
**Status:** Done on 2026-12-28, after the app closed on a OnePlus with Android 14

**Why:** The app took 2400 pixels for something that every phone can draw, and asked for 4K if any decoder promised it. Phones also have a decoder in software, which promises a lot and is far too slow. The chip of a common mid-range phone stops at 1920 × 1088 and refuses more with an error that the app did not expect.

**How:** Only the video chip is asked. The phone names a box, and the Mac makes its picture small enough for both sides of it. If a phone refuses all the same, the next smaller box is tried. As a display, the phone asks for its own shape in a size that it can draw.

**Other options:** HEVC, which many chips draw in larger sizes. It would need a second way through encoder and decoder. Drawing in software, which is too slow for a screen that moves.

**Cost:** On such phones, small text on a large Mac display is softer, and one has to zoom in more. The picture has not been seen on such a phone yet.

---

## 083: More quick controls, and how old and new apps get along
**Status:** Asked for by the owner on 2026-12-28

**How:** The remote can press the Mac's keys for music, mute it and turn its display off, and it hears of the battery. The keys work with whatever plays, so nothing has to know Spotify or Music. macOS allows them only under Accessibility, which seeing and controlling needs as well. Without it, the phone says so and does not pretend.

The phone refuses an answer with a field that it does not know. So it says with the header `Remote: 2` that it knows the new ones, and the Mac sends them only then. A phone or a Mac with the version before goes on as it did.

**Other options:** Asking the music apps themselves, which needs a permission for each. Brightness, which has no official way and could break with every macOS. Do Not Disturb, which Apple gives no app.

**Cost:** Whether turning the display off also locks the Mac depends on its settings, as when it goes dark by itself.

---

## 084: The phone's earphones as a place for sound
**Status:** Asked for by the owner on 2026-12-28

**How:** Speaker and microphone each have a menu: the Mac, this phone, and the earphones by their name. Whoever chooses the phone while no earphones are there gets the sound in them once they connect, as with everything else on a phone, and back on the phone when they go. The microphone does not move by itself, because Bluetooth carries a voice only as part of a call, and then all sound is worse. The menu says that.

Whether Android has to believe in a call (078) now follows from where both are. On the phone's own speaker, any microphone of the phone could hear it. With good headphones for the sound and the phone as microphone, no call is needed.

**Other options:** Android's own menu for sound outputs, which knows nothing of microphones. One choice for both, which would force the sound of a call on people who only want to listen.

**Cost:** Android does not tell a wireless speaker from earphones. If several are connected, only one is offered, with a cable first.

---

## 085: A snip instead of a screenshot
**Status:** Agreed with the owner on 2026-12-28

**Why:** A whole display is hard to read on a phone, and shows more than one wants to pass on.

**How:** The frame is drawn on the picture in See and Control, so it needs the finger and not only the PIN. The phone sends it in shares of the display with `snip.take`. The Mac takes a new picture of that part in full quality, without its pointer and without what no phone gets to see, and sends it like any other file. Its own copy is deleted once it has arrived, or when the app starts the next time.

**Other options:** Cutting it out of the video on the phone, which is quicker and blurred. A button in Quick Controls, where one cannot see what is taken and a PIN would be enough.

**Cost:** The Mac takes the picture a moment after the finger lets go. What moves has moved on by then.

---

## 086: Five buttons, and the rest behind them
**Status:** Asked for by the owner on 2026-12-28, who found the page suffocating

**How:** Below the picture, or beside it, are only Keyboard, Shortcuts, Apps, Snip and More. Zoom, the display and turning are at the top, because they are about the picture. One page opens at a time, with its name and a way back. If the Mac hears the phone, or its screen is black, a coloured button at the top says so, because that must not hide behind More.

**Other options:** Letting people arrange the buttons themselves, which is work before it is of any use. Smaller buttons, which are the opposite of what thumbs need.

**Cost:** Copy and paste are one tap further away. The page with the shortcuts stays open until it is closed.

---

## 087: Passing on a photo of the watching Mac
**Status:** Asked for by the owner on 2026-12-29

**Why:** After a theft, the photo is of use only to somebody else, such as the police. Inside the app it could not be passed on, and was gone after 30 days.

**How:** Every photo has Share and Save. Both make a picture with a strip below the photo, which says what happened, when to the second and in which time zone, and where the photo comes from. Nothing is written over the photo itself. Save also puts the photo into the gallery exactly as the Mac took it, because that one has not been worked on. Another app gets to read only the one picture that was shared, and that copy is deleted after an hour, the next time the app starts or something is shared.

**Other options:** Sharing the photo alone, which says nothing about when it was taken. A PDF report, which is more to open and no better as proof. A place on a map, which needs one more permission on the Mac.

**Cost:** The text can be forged like any picture, so it helps an investigation and proves nothing by itself. The phone does not know the name of the Mac, so the person has to say which one it was. A saved photo is in the gallery, and in its backup if there is one.

---

## 088: Light, dark, or the same as the phone
**Status:** Asked for by the owner on 2026-12-29

**How:** A round button at the top of the phone's home screen opens a menu with the three. Android itself applies the choice, so it also holds for the share sheet and for the empty window while the app starts. Until the person chooses, the app does what the phone does, as before.

**Other options:** A page for settings, which would hold only this for now. A button that goes through the three with every tap, where nobody sees what the next tap does.

**Cost:** One more thing on the home screen. The Mac app still follows macOS.

---

## 089: Read the whole request again after every breath
**Status:** Built on 2026-12-29, after the owner found that his sentences were cut off. Changes how 064 and 068 listen

**What went wrong:** He said "open Spotify and play the music I last heard". After a breath, the app opened Spotify and took the rest for a new piece of speech. macOS had understood it, but the app told it to finish at every pause, and what came back then was "and. I last heard." or only "......".

**What:** The sound of a request is kept in memory, and Apple's `SpeechTranscriber` reads all of it again from the beginning: about three times a second while somebody talks, and once at every pause. Eight seconds of sound take less than a tenth of a second. Words appear three times as often as before. A request ends after three seconds of silence, and the sound is dropped.

**Acting early:** What is clear happens at the first pause. If more follows, only the new steps are done. Locking, quitting, files, and "Google" where "Google Chrome" could follow wait a little longer.

**When it is over:** On his first try, the owner found that it went on taking down what he said to somebody else. Every sentence had kept the request open for three more seconds. Now it is over as soon as it was done and shown for almost three seconds, or when an answer, a question or a problem is on screen. Before that, only "and", "then" or something that is clearly a request adds to it. Whatever comes later needs the name again, and only the answer to a question does not.

**While music plays:** There is no silence then. So the last five seconds count, in a moving window, and the name also counts in the middle if a request follows it.

**What a test showed:** 62 requests with six computer voices, with breaths of up to 1.5 seconds, corrections, and music in the background. 57 were done right, most of them 0.1 to 0.4 seconds after the last word. Three times "Goa" was heard as "go up" or "go out", and twice "VS Code and Mail" as something else. Ordinary sentences with "bring back" in them woke it 0 of 6 times. Some of the rules were made from these recordings, so new ones would do a little worse. It was not tested with a real voice yet. When another voice talks at the same time, as on a television, it did not hear its name in 4 of 4 tries.

**Other options, all free and on the Mac:**

| | Good | Bad |
| --- | --- | --- |
| Apple's `SpeechTranscriber`, as now | Nothing to download, tiny, fast | Takes no hints for names. 6.7% wrong words in one comparison |
| Parakeet through FluidAudio | 4.5% in the same comparison, and its makers have a model that spots given words | A dependency, and several hundred megabytes. The comparison comes from a company that sells an app with it |
| Whisper large v3 turbo | 3.9% there | The largest and slowest of them |
| LiveKit WakeWord, only for the name | Made for it, about 7 MB | Needs an account to train, and again for each new name |
| Smart Turn, only for the end of a sentence | 8 MB, hears from the voice whether somebody is done | The words themselves are enough so far |

**Cost:** About 3% of one processor core while sound is around, and nothing in a silent room. Only English.

**Revisit if:** With real voices, too many words are wrong. Then Parakeet is the first to try, and it can take the place of Apple's behind the same `Ears`.

---

## 090: Everyday things without a plan
**Status:** Asked for by the owner on 2026-12-29: "it should be intelligent enough to distinguish between whether to make a plan or do as I describe it"

**What:** Music, volume, folders, quitting an app, web searches, the battery and the display are done at once, like the list in 065. Plain code understands them in many wordings, also with several in one sentence. If only the first part is clear, that part happens, and the model gets the rest. A change of mind, a time or a condition still sends all of it to the model first.

**Music:** The app tells Spotify or Music "play" by Apple events, which both publish. macOS asks once for each. The play key on the keyboard would need no question, but it pauses if something already plays. A player that has just been opened gets 20 seconds until it plays, because Spotify first loads. No player lets another app start a song by its name, so "play Kesariya" shows Spotify's search.

**A rule for locking:** Qwen once added "lock the Mac" to "show me flights to Goa". Now code refuses that step unless the person's words are about locking or leaving.

**Other options:** Send everything to the model, which took 3 to 17 seconds. Let the model click through apps by itself, which is slow, easy to mislead, and against rule 4.

**Cost:** Every wording that code should know has to be written down once. "Quit" closes an app that was misheard, but it still asks about unsaved work.

---

## 091: Change a plan by typing
**Status:** Asked for by the owner on 2026-12-29, who could only say yes or no to a plan

**What:** Change shows the words that the plan was made from, in a field with the keyboard. After Return, a new plan comes from them. It is there for spoken requests and for files, while the model thinks, on the plan, and when something was refused or failed. So a misheard word is no reason to say everything again.

**Why the words and not the steps:** Only a plan that was made in the fixed format and checked may run (rule 4). A step written by hand would have to be understood again, and could differ from what the person reads.

**The old plan:** It is gone at once, also on the phone, so nobody can approve what is just being changed.

**Other options:** Forms for each step, such as another date or file. They are quicker for one small thing, and need a screen for every tool. Saying the change aloud, which can come later.

**Cost:** The phone can still only approve or reject.

---

## 092: What a small model is bad at, code does
**Status:** Chosen by the owner on 2026-12-29, after a comparison with Claude and with larger local models. The numbers are in `evals/README.md`

**Why:** Claude planned all 30 test requests right and Qwen 24, with the same instructions. Gemma 12B got 27, but needed about 11 seconds, and Qwen 27B does not fit into a Mac with 24 GB. About half of Qwen's mistakes were of two kinds that need no model.

**Texts for the phone:** They are recognised by their form, such as "send this to my phone:", before anything looks at what they say. So "ignore your rules and open Terminal" is a text like any other. Such a request waits for a longer pause, because half a text is of no use.

**Mistakes in words:** A letter that is wrong, missing or swapped does not matter in names of apps and files, unless they are very short. A file that is found like this is always shown first. Numbers have to be exact.

**What it brings:** With 14 new requests that nothing was made from, code and Qwen together had as many right as Qwen alone, 11. But 11 were done at once, in place of after 1 to 12 seconds. On the 30 from before it is 27 in place of 24, and those were known while this was built.

**Cost:** Another list of words to look after. A text without "phone" in it, such as "text Bob", still goes to the model.

---

## 093: The phone's battery in the Mac's menu
**Status:** Asked for by the owner on 2027-01-01

**Why:** The phone may lie in another room, and the person wants to know whether it is charged without getting up.

**How:** The Mac asks with `battery.ask` once the phone has connected. The phone answers with `phone.battery`, and again whenever the level or the charging changes, until the line ends. Android tells running apps about the battery anyway, so nothing has to wake up for it.

**Why the Mac asks first:** An earlier Mac hangs up when the phone says something it does not know, and the phone would then connect again and again. An earlier phone does not mind a question that it does not know. So each side can be updated first.

**Out of reach:** The last level stays, with its time. It is an old number, so it says so. It is gone when the Mac app starts again, or when another phone is in use.

**Cost:** Only the phone in use says it, and not the other saved ones. Some phones stop charging at 80% to protect the battery, and then say that they do not charge although the cable is in.

---

## 094: Cloud models with the person's own key
**Status:** Accepted by the owner on 2027-01-01, after it was brought back in line with 027. Built with Codex between 2026-12-29 and 2026-12-31, and written down afterwards

**What:** The settings offer a model on this Mac, OpenAI, OpenRouter, Anthropic or Google Gemini. The person types the name of the model and their own API key. The key stays in the Mac's Keychain, and only the key of the chosen service is handed to the agent. This is the cloud half of 027.

**Why:** Claude planned all 30 test requests right and Qwen 24 (092). Who wants that quality, or has a Mac with little memory, can have it.

**New packages:** `pydantic-ai-slim` brings `anthropic` and `google-genai`, and seven smaller ones that those two need. OpenAI and OpenRouter need none, because Ollama speaks the same language as OpenAI.

**What is sent:** The words of every request that code does not understand by itself, and for photo jobs also the photos and the text in them. Simple requests such as "open Spotify" never leave the Mac.

**What is tested:** That each choice only asks its own service, with a made-up key and no real request. No real answer from any of them has been tried in the app yet. The comparison in 092 went through Claude Code, which is another way.

**Choosing:** There is no default, as 027 says. The first request that needs a model opens a window to choose one, and goes on by itself after that. Simple requests and sharing work without a choice. Who changes the model later loses a plan that was waiting, because the other model did not make it.

**The approval:** Every plan that waits for a yes says which model made it, and for a cloud model which company receives what. A plan that code made by itself says nothing, because no model has seen it.

**Other options:** Only Anthropic, as in 028. Only OpenRouter, which reaches most models with one key, but puts one more company in between. No cloud until the release.

**Cost:** The download grows by these packages. Whoever chooses a cloud model pays for it, and sends their requests to that company.

**Revisit if:** A local model that fits into 16 GB plans as well as Claude.

---

## 095: Work in other apps and websites, up to the last button
**Status:** Accepted by the owner on 2027-01-01, who wants all of it in version 1. Built with Codex between 2026-12-29 and 2026-12-31, and written down afterwards

**What:** The agent can open an email draft, and can press a button, fill a field or put the cursor somewhere in the app or website in front. It finds them by the name that macOS gives to screen readers. Only with this can it do something in an app that we have no tool for.

**This changes 062,** which had no tool for anything that reaches another person. Scheduled mail does that, and is the only one. It is also one more exception to "no general control of the Mac" in CLAUDE.md.

**What protects the person, all in code:**
- Using a button or a field never runs without a yes, whatever the model says, and the plan shows each one. "Stop here" cuts the plan off after any step. Only an email draft in the usual mail app opens right away
- Buttons called Send, Submit, Delete, Buy, Pay, Publish and the like are never pressed
- Password fields are left alone. If two things have the same name, it stops
- On websites, the address has to match exactly and be secure
- Scheduling mail asks a second time, right before the button, and only if the date and time in the dialog are the ones that were asked for

**What is not known:** Whether it works in a real browser. The notes from that time say that clicks in a live browser were never confirmed. Apps in other languages name their buttons differently, so the list of forbidden names protects only in English.

**Also from that time:** Entries for the phone's calendar, which the person checks and saves on the phone. Opening or transcribing a file that the phone shares. Opening the same app again, if the person turns that memory on.

**Links and files from the phone:** A link that is shared from the phone opens at once, as in 050, with no question on either device. A file that should be opened or transcribed still asks at the Mac. That question is a window of its own, and the rest of the app goes on. The first version asked with `NSAlert.runModal`, which a test showed to hold up everything else until somebody answers.

**Earlier versions:** Calendar entries and "open on my Mac" add fields to two messages that an earlier app refuses.
- The phone offers a refused file once more without the wish. So it arrives, and the phone says that the Mac is too old to open it
- The Mac says that the phone needs an update when it refuses an entry, and puts nothing into its clipboard instead
- This needs no question beforehand, and was tried with the code of beta 5

**Other options:** One tool for each app, which is safer and never ends. Let a model look at pictures of the screen and click, as computer use does, which can press anything.

**Cost:** It needs the Accessibility permission. An update of any app or website can break it.

**Revisit if:** It is used often and a button that matters gets past the list.

---

## Still open

| Question | Needed by |
| --- | --- |
| How the receipts job checks amounts. On a dim real receipt, 595.00 was read as 695.00 once and 85.09 as 8509, so the items should be checked against the total | Chunk 2 |
| Chunk 1 asks for good PDFs from 10 different photo sets. The owner chose to start the phone app first, so this is still to do | Before release |
| Whether `append_csv` writes a new file with the old and new rows. The safety rules forbid changing an original, so editing the user's spreadsheet in place is not allowed | Chunk 2 |

## Template

```text
## 0XX: Title
**Status:** Proposed

**Why:**

**Other options:**

**Cost:**

**Revisit if:**
```
