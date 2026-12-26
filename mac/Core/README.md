# Core

Everything in the Mac app that is not drawing, so it can be tested without opening the app.

`Sources/Core` talks to the phone. `Sources/AppModel` decides what the app shows, and `mac/App` draws it.

So far `Core` holds the secure link, pairing and file transfers:

| File | What it does |
| --- | --- |
| `DeviceIdentity.swift` | Makes this device's permanent key and the certificate that shows it |
| `Fingerprint.swift` | The short form of a key, which the other device saves when pairing |
| `LinkTLS.swift` | The rule for who may connect. Both directions use it |
| `LinkServer.swift` | Accepts connections. Answers `GET /v1/hello` for now |
| `LinkConnection.swift`, `LinkRequest.swift` | Answer one request, piece by piece and with time limits |
| `FileReceiver.swift` | Takes files from the phone. Start here for transfers |
| `IncomingFile.swift` | One file that is still arriving |
| `FileSender.swift` | Sends a file to the phone, and tries again when the connection is lost |
| `FileMessages.swift` | What the two sides say about a file |
| `LinkClient.swift` | Opens connections to the phone |
| `PairingSession.swift` | One attempt to pair, from the QR code to the click. Start here |
| `PairingCode.swift` | The one-time secret and the six digits |
| `PairingMessages.swift` | What the QR code, the phone and the Mac say |
| `PairedPhones.swift` | Which phone is trusted |
| `SecretStore.swift` | Saves secrets in the Keychain |
| `AppModel/PairingModel.swift` | Which pairing screen to show, and what each button does |
| `AppModel/QRCode.swift` | Draws the QR code |
| `AppModel/SendModel.swift` | The files on their way to the phone, and what the notch says about them |
| `AppModel/ReceiveModel.swift` | Listens for the phone while it is paired, and says what the notch shows about its files |
| `AppModel/PhoneFinder.swift`, `AppModel/MacAnnouncer.swift` | How the two find each other on the network |
| `AgentService.swift`, `AgentMessages.swift` | Run the agent as a program of its own and talk to it |
| `AppModel/JobModel.swift` | One job for the agent, from the dropped files to the result |
| `AppModel/NetworkAccess.swift` | Explains the local network once, before macOS asks |

`Sources/TextReader` reads the text in photos with Apple's Vision. The agent runs it as a program of its own, `read-text`, so a photo that breaks it cannot take the app down. Start with `ReadingOrder.swift` for how columns and receipts are told apart. The agent now asks the model to read first (decision 039), and uses this when the model gets stuck. `PictureMaker.swift`, run as `photo-for-model`, prepares the photo for the model.

`Sources/DocumentWriter` lays out a PDF, with the photos on pages of their own at the end. `Ink.swift` takes the paper away from a photographed page, and `PageCopy.swift` types words in their places, and the agent runs it as `write-pdf`.

`link-check` is a development tool that lets `scripts/tests/test_link.py` drive this code.


## Run the tests

```bash
swift test
```

## Libraries

All are maintained by Apple. Nothing here implements its own cryptography.

| Library | Why |
| --- | --- |
| [SwiftNIO](https://github.com/apple/swift-nio) | Networking and HTTP, chosen in the project brief |
| [SwiftNIO SSL](https://github.com/apple/swift-nio-ssl) | TLS, with control over which certificate is accepted |
| [Swift Certificates](https://github.com/apple/swift-certificates) and [SwiftASN1](https://github.com/apple/swift-asn1) | Make the device's certificate |
| [Swift Crypto](https://github.com/apple/swift-crypto) | Keys and SHA-256 |

The pretend phone uses [cryptography](https://github.com/pyca/cryptography), the standard Python library for keys and certificates. It is a development tool only.
