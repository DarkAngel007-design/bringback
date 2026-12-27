# Android app

Kotlin and Jetpack Compose, for Android 12 and later. See decision 043.

| Start with | For |
| --- | --- |
| `link/.../PairingClient.kt` | How the phone pairs: send the secret, show the digits, wait for the click |
| `link/.../LinkTls.kt` | Why only the Mac we know can answer |
| `link/.../PairingOffer.kt` | What the QR code says, and how the six digits are made |
| `link/.../FileSender.kt` | How a file is offered, continued and checked |
| `link/.../LiveLine.kt` | The line that stays open to the Mac |
| `link/.../PhoneServer.kt`, `FileReceiver.kt` | How files from the Mac get in, and nothing else |
| `app/.../SendService.kt` | Keeps sending while the person does something else |
| `app/.../ConnectionService.kt`, `StayConnected.kt` | Keeps the two connected, and looks again when they are not |
| `app/.../HoldPage.kt` | Sliding something up to the Mac |
| `app/.../MacFinder.kt` | Finds the Mac on the Wi-Fi |
| `app/.../PairingModel.kt` | Decides which screen is shown. The screens only draw it |
| `app/.../KeystoreIdentity.kt` | This phone's key, which nobody can read |
| `app/.../CodeScanner.kt` | The camera |
| `app/.../BringbackTheme.kt` | The colours and letters, for dark and light |
| `app/.../Glow.kt`, `Wave.kt` | The light behind every screen, and the wavy shape |
| `app/.../Floaters.kt`, `Motion.kt` | What floats, bounces and flies |
| `app/.../MyMac.kt` | Pulling the phone and the Mac apart to unpair |
| `app/.../Home.kt`, `SendingPage.kt` | The two screens you see every day |

## Run the tests

```bash
./gradlew test ktlintCheck :app:lintDebug
```

To also pair with the real Mac code, build it first:

```bash
swift build --package-path ../mac/Core
BRINGBACK_LINK_CHECK=../../mac/Core/.build/debug/link-check ./gradlew :link:test
```
