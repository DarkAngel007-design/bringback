# Core

The part of the Mac app that talks to the phone. It has no interface, so it can be tested alone.

So far it holds the secure link:

| File | What it does |
| --- | --- |
| `DeviceIdentity.swift` | Makes this device's permanent key and the certificate that shows it |
| `Fingerprint.swift` | The short form of a key, which the other device saves when pairing |
| `LinkTLS.swift` | The rule for who may connect. Both directions use it |
| `LinkServer.swift` | Accepts connections. Answers `GET /v1/hello` for now |
| `LinkClient.swift` | Opens connections to the phone |

`link-check` is a development tool that lets `scripts/tests/test_link.py` drive this code.

The key is not stored yet. It moves to the Keychain together with pairing.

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
