# Bringback

You send it, it brings back the result.

Bringback makes a Mac and an Android phone act as one device, with an agent on the Mac that does work on whatever you send. Share three whiteboard photos from the phone, type "make notes", approve the plan, and get a clean PDF back on the phone.

**Status:** early. There is no app to install yet. So far there is the message protocol that all three parts will share, and the code that pairs a phone with the Mac and connects them securely.

## Try what exists

You need [uv](https://docs.astral.sh/uv/). It installs the right Python for you.

```bash
uv run pytest
```

This checks every example message in [`protocol/`](protocol/README.md) against its schema. It also builds [`mac/Core`](mac/Core/README.md) and connects a pretend phone to it, which needs a Mac with Xcode. Without one, run `uv run pytest -m "not mac"`.

## Where things are

| Folder | What it holds |
| --- | --- |
| `protocol/` | Message schemas and examples, shared by all three parts |
| `mac/` | Mac app in Swift, macOS 14 or later, Apple Silicon only |
| `android/` | Android app in Kotlin, Android 12 or later |
| `agent/` | The agent, in Python |
| `scripts/` | The pretend phone and other helpers |
| `evals/` | Test jobs and results |

[`DECISIONS.md`](DECISIONS.md) explains why each choice was made.

## How it is written

The project owner builds the agent. The Swift and Kotlin code, and the first version of the protocol, are written with Claude, an AI model.

## License

[Apache 2.0](LICENSE)
