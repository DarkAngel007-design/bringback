# Protocol, version 1

The messages the phone, the Mac and the agent agree on. The schemas are the source of truth.

- `schemas/` has one JSON Schema per message type, plus `common.schema.json` for shared parts
- `examples/valid/` has one message of each type that must be accepted
- `examples/invalid/` has one message of each type that must be refused, each with exactly one mistake

## Messages

| Type | Direction | Says |
| --- | --- | --- |
| `file.offer` | Either way | I have a file for you. Here are its name, size and SHA-256 |
| `job.create` | Phone to Mac | Do this with these files |
| `job.status` | Mac to phone | The job is now in this state |
| `plan.review` | Mac to phone | Here is the plan and the model it uses. Approve it? |
| `plan.decision` | Phone to Mac | Approve or reject that exact plan |
| `job.result` | Mac to phone | The job is done, and these are its files |
| `error` | Either way | This went wrong, and here is what to do next |
| `phone.ready` | Phone to Mac | I can take files now, at this port |
| `phone.turn` | Mac to phone | I use you now, or you wait because I use another one of my saved phones |
| `phone.take` | Phone to Mac | Use me from now on |
| `battery.ask` | Mac to phone | How full are you? Tell me again whenever that changes |
| `phone.battery` | Phone to Mac | My battery is this full, and it charges or not. Only after `battery.ask`, because an earlier Mac hangs up when it hears something new |
| `drag.start` | Phone to Mac | A finger picked this up. Here is its name and a small picture |
| `drag.move` | Phone to Mac | It is here now, and this far on its way to you |
| `drag.end` | Phone to Mac | The finger let go, and it was dropped or not |
| `text.send` | Either way | Put this text into your clipboard. If it is a link, open it too. Sent with `POST /v1/text` |
| `remote.hello` | Phone to Mac | May this phone control you? This and the next three are sent with `POST /v1/remote` |
| `remote.enroll` | Phone to Mac | Here is the key that opens the remote. Ask your person |
| `remote.open` | Phone to Mac | My person has unlocked it, and here is the proof |
| `remote.command` | Phone to Mac | Lock the screen, stay awake, watch, set the volume, mute, play or skip, or turn the display off |
| `remote.reply` | Mac to phone | The remote is off, ready, refused or open |
| `anywhere.hello` | Phone to Mac | This is how you find me from anywhere |
| `anywhere.reply` | Mac to phone | You may come from anywhere, and find me like this. Or not |
| `screen.ask` | Mac to phone | My person wants to see your screen, or does not any more. Ask yours |
| `display.ask` | Mac to phone | My person wants to use you as a display, or does not any more |
| `display.open` | Phone to Mac | This is how large my screen is. Sent with `POST /v1/display`, and the answer is the picture |
| `sound.open` | Phone to Mac | Let me play your sound. Sent with `POST /v1/sound`, and the answer is the sound |
| `control.input` | Phone to Mac | Move the pointer, click, scroll or type this |
| `control.state` | Mac to phone | I have locked, or I am open again, while you control me |
| `touch.input` | Mac to phone | Put a finger here, move it, lift it, or type this, while I show your screen |
| `desk.ask` | Phone to Mac | Which apps are open, or what is in the menus? This and the next one are sent with `POST /v1/desk` |
| `desk.do` | Phone to Mac | Bring this app to the front, or choose this in its menu |
| `desk.state` | Mac to phone | The open apps, or the menus of the one in front |
| `snip.take` | Phone to Mac | Send me a picture of this part of the screen. Sent with `POST /v1/snip` |
| `unlock.ask` | Phone to Mac | Type this password at your lock screen. Sent with `POST /v1/unlock` |
| `unlock.reply` | Mac to phone | It is unlocked, or why it is not |
| `guard.alert` | Mac to phone | Somebody is at the locked Mac, with a photo. Sent with `POST /v1/guard` |
| `pair.end` | Either way | The person has unpaired here, so you are not paired any more either. Said on the open line, and with `POST /v1/unpair` in either direction if there is none |

A phone that knows `media`, `muted`, `battery` and `charging` in `remote.reply` says so with the header `Remote: 2`. The Mac leaves them out otherwise, because earlier versions refuse what they do not know. If they are missing although the phone has asked, the Mac is the older one.

## The phone's screen

After a yes on the phone, it sends its screen as the body of one `POST /v1/screen`, which goes on for as long as the person shares. The Mac takes it only after it has asked with `screen.ask`, and answers 409 otherwise. The body is not JSON. It is a row of parts, each with one byte for the kind, four bytes for the length of what follows (big-endian, at most 4 MiB), and then the content:

| Kind | Content |
| --- | --- |
| 0 | Nothing. The screen has not changed, and the phone is still here. At least one part comes every second |
| 1 | The H.264 settings (SPS and PPS). They come first, and again after the phone was turned |
| 2 | A picture that needs no other one |
| 3 | A picture that builds on the one before |

Everything H.264 is in the form of Annex B, as Android's encoder makes it.

## The phone as a display

The same parts go the other way when the phone is a display for the Mac. After `display.ask`, the phone sends `display.open` with `POST /v1/display`, and the Mac's answer is the row of parts. The Mac answers 409 if its person has not asked for it. Whoever ends it hangs up.

## Seeing and controlling the Mac

This has a lock of its own. The phone uses `remote.hello`, `remote.enroll`, `remote.open` and `remote.command` with `POST /v1/control` in place of `/v1/remote`, and signs `bringback control 1` in place of `bringback remote 1`, with another key that only a finger can use, and not the PIN. The only commands there are `status`, `close` and `keep_unlocked`.

With the token from that, `control.input` goes over the open line. `width` and `height` in `display.open` are the most that the phone can draw, and the Mac's picture fits into both, however its display is turned. `POST /v1/display` with the header `Control-Token` answers with the picture of the Mac's main display, without anybody having to ask for it at the Mac. With the header `Pointer: phone`, the Mac leaves its pointer out of the picture, because the phone draws it where the finger wants it. A Mac that does not know this header still shows it. The header `Display` says which of the Mac's displays to show, with 0 for the main one. The Mac's answer says in `Displays` how many there are, and from then on `at` in `control.input` means a place on the one it shows

`snip.take` with `POST /v1/snip` and the header `Control-Token` asks for a picture of a part of a display. The Mac answers 200 once it has taken it, and then sends it with `file.offer` like any other file. It answers 409 if macOS does not let it take the picture

## Sound

While the control is open, the phone can be the Mac's speaker, its microphone, or both. Each is a request of its own with the header `Control-Token`, made of the same parts as the phone's screen, with one more kind:

| Kind | Content |
| --- | --- |
| 4 | Samples. Each has two bytes with a sign, the lower byte first |

- `POST /v1/sound` with `sound.open` answers with everything the Mac plays, except by the app itself. High quality has two channels, one after the other in each sample, and 48,000 samples a second. Low quality has one channel and 24,000. While the Mac plays nothing, a part of kind 0 comes every second. The Mac's own speaker is silent until the phone hangs up
- `POST /v1/microphone` carries the phone's voice as its body, with one channel and 24,000 samples a second. The Mac answers 409 if its microphone driver is not installed. Every app on the Mac hears the phone until the body ends or the control is closed

## Pairing

These come before the two devices trust each other, so they do not use the envelope. They travel over HTTPS on a port that exists only while pairing.

| Type | Direction | Says |
| --- | --- | --- |
| `pair.qr` | On the Mac's screen | Where the Mac is, its key fingerprint and a one-time secret |
| `pair.request` | Phone to Mac | I saw your screen, and this is my name |
| `pair.reply` | Mac to phone | Compare the digits, paired, or refused and why |

Both devices work out the six digits themselves and never send them:

1. Take HMAC-SHA256 with the secret's 16 bytes as the key. The message is the text `bringback pairing v1`, then the 32 bytes of the Mac's fingerprint, then the 32 bytes of the phone's
2. Read the first 8 bytes as a big-endian number
3. The code is that number modulo 1,000,000, padded with zeros to six digits

`examples/pairing-codes.json` holds worked examples that every language must match.

## Transport

The phone opens one WebSocket to the Mac, at `/v1/live`, and keeps it open. Its first message is `phone.ready`. If a second one comes, the Mac keeps the newest. The phone sends a ping every 20 seconds, and the Mac hangs up after 60 seconds of silence.

Messages about sliding, `job.status` and `anywhere.*` travel over that WebSocket. `job.status` says nothing about what a job is. What a plan says goes only to a phone whose person has unlocked the remote: `GET /v1/job` answers with the current `job.status` and `plan.review`, and `POST /v1/job` takes the `plan.decision`, both with the token of the open remote in the header `Remote-Token`. Files travel over HTTPS, from the sender to the other device's server:

1. `POST /v1/files` with a `file.offer`. The answer is a `file.reply`
2. If its state is `send`, `PUT /v1/files/<file_id>` with the bytes from `offset` on, and that offset in the header `Upload-Offset`. The answer is a `file.reply` again
3. If the connection is lost, start again at step 1 with the same `file_id`
4. If the person cancels, `DELETE /v1/files/<file_id>`. The receiver throws away what it has and answers 200 with `{"v":1}`, or 404 if it has no unfinished file with that ID from this device. A finished file stays

An app that is older than `share_action` refuses an offer with it. The phone then offers the file again without it, and says that it was only saved. In the same way, an older phone answers 400 to a `text.send` with `calendar_day`, and the Mac tells the person to update it.

| `file.reply` | Says |
| --- | --- |
| `send` | Send the bytes from `offset` on. An offset of 0 after a full upload means it arrived damaged |
| `done` | The file was checked and saved |
| `refused` | Not possible, why, and what the person can do |

## Rules

- **Unknown fields are refused.** A typo fails at once. The price is that any new field, even an optional one, needs a new `v`
- **The phone picks the `job_id`.** Sending `job.create` again after a lost connection cannot start a second job
- **IDs and file names cannot contain a path.** The receiver must still check a name before writing to disk
- **An approval names its plan.** A changed plan gets a new `plan_id`, so an old approval cannot start it
- **Some rules are beyond a schema.** For example, `step` must not be larger than `total_steps`. The code that reads a message must check those

Patterns avoid `$`, because in Python it also matches just before a final line break. `not` with a list of forbidden characters means the same thing in every language.

## Changing a message

1. Change the schema and both of its examples
2. Raise `v`, and keep the old version working for one release. Before the first release, version 1 can still change
3. Run `uv run pytest`
4. Add a line to `CHANGELOG.md`

The test uses [`jsonschema`](https://github.com/python-jsonschema/jsonschema), the standard Python validator with full support for the 2020-12 draft. It is a development tool only and ships with nothing.
