# Coconut Wallet

[![GitHub tag](https://img.shields.io/badge/dynamic/yaml.svg?url=https://raw.githubusercontent.com/noncelab/coconut_wallet/main/pubspec.yaml&query=$.version&label=Version)](https://github.com/noncelab/coconut_wallet)
[![License](https://img.shields.io/badge/License-X11-green.svg)](https://github.com/noncelab/coconut_wallet/blob/main/LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.29-blue?logo=flutter)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-iOS%20%7C%20Android-lightgrey)](https://github.com/noncelab/coconut_wallet)

<p align="center">
  <img src="./assets/readme/wallet.png" alt="Coconut Wallet Logo" width="96"/>
</p>

<p align="center">
  <a href="https://apps.apple.com/kr/app/%EC%BD%94%EC%BD%94%EB%84%9B-%EC%9B%94%EB%A0%9B-%EB%B9%84%ED%8A%B8%EC%BD%94%EC%9D%B8-%EC%A7%80%EA%B0%91/id6745778545"><img src="./assets/readme/app-store-badge.png" alt="App Store" height="40"/></a>&nbsp;&nbsp;
  <a href="https://play.google.com/store/apps/details?id=onl.coconut.wallet"><img src="./assets/readme/google-play-badge.png" alt="Google Play" height="40"/></a>
</p>

<p align="center">
  <a href="https://apps.apple.com/kr/app/%EC%BD%94%EC%BD%94%EB%84%9B-%EC%9B%94%EB%A0%9B-%EB%B9%84%ED%8A%B8%EC%BD%94%EC%9D%B8-%EC%A7%80%EA%B0%91/id6745778545">Download iOS App</a>
  &nbsp;&nbsp;|&nbsp;&nbsp;
  <a href="https://play.google.com/store/apps/details?id=onl.coconut.wallet">Download Android App</a>
</p>

<p align="center">
  Watch-only Bitcoin Wallet for iOS & Android
</p>


> **Try it risk-free!** A **REGTEST VERSION** is available on both app stores, allowing you to practice transactions with an offline signing device using test bitcoin — no real funds required.</br>
> [Download iOS App(ver.regtest)](https://apps.apple.com/app/id6654902298) · [Download Android App(ver.regtest)](https://play.google.com/store/apps/details?id=onl.coconut.wallet.regtest)

---

**Coconut Wallet** is a Bitcoin wallet focused on the **watch-only experience** and designed to work with [Coconut Vault](https://github.com/noncelab/coconut_vault). By operating the vault and wallet on two physically separate devices, it implements a **secure offline transaction signing architecture** where private keys never touch an online device. Coconut Wallet also aims to make Bitcoin easy for newcomers to use, providing optional **hot wallet support** for a simpler way to get started.

## Features

Watch-only first, with optional hot wallet support.

- **Supported hardware wallets** — Keystone 3 Pro, Seedsigner, Jade, Coldcard, Krux, Trezor, BitBox02
- **Watch-only with offline signing** — Use an offline signing device so private keys never touch an online device
- **Optional hot wallet** — Create or restore a wallet in the app for a simpler way to get started with Bitcoin
- **SegWit** — Native SegWit (Bech32) address support
- **Multisig** — Multi-signature wallet support
- **RBF (Replace-By-Fee)** — Fee bumping for unconfirmed transactions
- **CPFP (Child-Pays-For-Parent)** — Fee acceleration via child transactions
- **Batch sending** — Send to multiple recipients in a single transaction
- **UTXO management** — Coin control with UTXO locking and tagging
- **PSBT** — BIP-174 Partially Signed Bitcoin Transactions
- **Draft transactions** — Save transactions as drafts for later signing or sending
- **Multilingual** — 한국어, English, 日本語, Español, Deutsch, ไทย, Bahasa Indonesia

## Architecture

```
      OFFLINE                                        ONLINE
┌─────────────────┐          QR Code         ┌─────────────────┐
│  Coconut Vault  │ ◄──────────────────────► │ Coconut Wallet  │
│                 │                          │                 │
│  · Key storage  │                          │  · Balance sync │
│  · Tx signing   │                          │  · Tx creation  │
│                 │                          │  · Broadcasting │
└─────────────────┘                          └─────────────────┘
```

The wallet stays online to keep your wallet data up to date and broadcasts signed transactions to the Bitcoin network.

## Hot Wallet Security

Hot wallets are optional. Each hot wallet has its own randomly generated 256-bit data encryption key (DEK), and its mnemonic and saved BIP39 passphrase are encrypted with AES-256-GCM. The encrypted payload—not the plaintext mnemonic—is stored in platform Secure Storage. The DEK is protected by the best device-backed key storage available. If the device does not provide a supported hardware-backed key, Coconut Wallet uses a separate random key stored in platform Secure Storage as a fallback.

```mermaid
flowchart LR
    A[Mnemonic<br/>and saved passphrase] -->|AES-256-GCM| B[Encrypted wallet payload]
    C[Per-wallet<br/>256-bit DEK] -->|Encrypts| B
    B --> S[Platform Secure Storage<br/>encrypted payload and wrapped DEK]

    C --> W[Wrapped DEK]
    E[Android<br/>StrongBox or TEE] -->|Wraps| W
    F[iOS<br/>Secure Enclave] -->|Wraps| W
    G[Fallback key<br/>in platform Secure Storage] -->|Wraps| W
    W --> S

    H[Later signing or backup access] --> I{App lock enabled?}
    I -->|Yes| J[Biometrics or app PIN]
    I -->|No| K[Continue]
    J --> L[Unwrap DEK and decrypt temporarily]
    K --> L
    L --> M{Requested operation}
    M -->|Sign| O[Verify wallet identity and sign]
    M -->|Backup| P[Display mnemonic]
    O --> N[Best-effort memory wipe]
    P --> N
```

After setup, the stored mnemonic is decrypted only when it is needed for signing or backup display. The backup shown immediately after creation or restoration uses the mnemonic already held in memory. When app lock is enabled, later access requires biometric authentication or the app PIN first. A hot wallet still keeps signing keys on an online device, so it does not provide the same isolation as a watch-only wallet used with an offline signer.

See [Hot Wallet Security Architecture](./docs/security/hot_wallet_security.md) for implementation details, platform behavior, passphrase handling, deletion, and security boundaries.

## Coconut Projects

| Project | Description |
|---------|-------------|
| [coconut_lib](https://pub.dartlang.org/packages/coconut_lib) | [![pub](https://img.shields.io/pub/v/coconut_lib.svg?label=coconut_lib&color=blue)](https://pub.dartlang.org/packages/coconut_lib) — Bitcoin wallet development library |
| [coconut_vault](https://github.com/noncelab/coconut_vault) | [![tag](https://img.shields.io/badge/dynamic/yaml.svg?url=https://raw.githubusercontent.com/noncelab/coconut_vault/main/pubspec.yaml&query=$.version&label=coconut_vault)](https://github.com/noncelab/coconut_vault) — Offline signer |
| [coconut_wallet](https://github.com/noncelab/coconut_wallet) | [![tag](https://img.shields.io/badge/dynamic/yaml.svg?url=https://raw.githubusercontent.com/noncelab/coconut_wallet/main/pubspec.yaml&query=$.version&label=coconut_wallet)](https://github.com/noncelab/coconut_wallet) — Watch-only-focused wallet with optional hot-wallet support |
| [coconut_design_system](https://github.com/noncelab/coconut_design_system) | [![tag](https://img.shields.io/badge/dynamic/yaml.svg?url=https://raw.githubusercontent.com/noncelab/coconut_design_system/main/pubspec.yaml&query=$.version&label=coconut_wallet)](https://github.com/noncelab/coconut_wallet) — Design System |

## Build & Run

### Prerequisites

- [Flutter SDK](https://docs.flutter.dev/get-started/install) (3.29+)
- Dart 3.7+
- Android Studio or Xcode
- [Go](https://go.dev/dl/) (1.26+) — required to build the BitBox02 bridge
- [Rust](https://www.rust-lang.org/tools/install) (stable) — required to build the Trezor bridge
- [protoc](https://grpc.io/docs/protoc-installation/) (Protocol Buffers compiler) — required to build the Trezor bridge
  - macOS: `brew install protobuf`
  - Linux: `apt-get install -y protobuf-compiler`
  - Windows: `choco install protoc` (or download from the [releases page](https://github.com/protocolbuffers/protobuf/releases))

```bash
flutter --version
go version
rustc --version
```

### Clone & Install Dependencies

```bash
git clone https://github.com/noncelab/coconut_wallet.git
cd coconut_wallet
flutter pub get
```

### Native Bridge (gomobile)

This project uses [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile) to generate native bindings for the BitBox02 hardware wallet bridge. See [docs/bitbox02-dev-guide.md](./docs/bitbox02-dev-guide.md) for the full setup guide.

Quick steps:

```bash
# 1. Install Go (if not already installed)
brew install go

# 2. Install gomobile and add to PATH
go install golang.org/x/mobile/cmd/gomobile@latest
echo 'export PATH=$PATH:$(go env GOPATH)/bin' >> ~/.zshrc && source ~/.zshrc

# 3. Initialize gomobile (re-run if you upgrade Go, Xcode, or Android NDK)
gomobile init

# 4. Sync Go dependencies (fetches the pinned bitbox02-api-go fork automatically, no manual clone needed)
cd go && go mod tidy && cd ..

# 5. Build native bindings (16KB page-aligned for Android 15+)
make gomobile-bind   # both iOS and Android
# make gomobile-ios
# make gomobile-android
```

### Native Bridge (Trezor)

This project uses [UniFFI](https://mozilla.github.io/uniffi-rs/) + [cargo-ndk](https://github.com/bbqsrc/cargo-ndk) to generate native bindings for the Trezor Safe 7 BLE (THP v2) hardware wallet bridge.

Quick steps:

```bash
# 1. Install Rust (if not already installed)
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh

# 2. Install protoc (required by trezor-connect-rs to compile .proto files)
brew install protobuf   # macOS; see Prerequisites above for Linux/Windows

# 3. Install cargo-ndk
cargo install cargo-ndk

# 4. Add Android/iOS Rust targets
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios

# 5. Build native bindings
make trezor-bind   # both iOS and Android
# make trezor-android
# make trezor-ios
```

> The build scripts are at `rust/trezor-bridge/scripts/build_android.sh` and `rust/trezor-bridge/scripts/build_ios.sh`.
> 16KB page-size alignment is configured via `rust/trezor-bridge/.cargo/config.toml` (Android) and linker flags (iOS).

### Payjoin (built from source)

The [`payjoin`](https://pub.dev/packages/payjoin) package ships prebuilt native libraries, but its iOS prebuilt has no `LC_ENCRYPTION_INFO_64` load command, so App Store Connect rejects the upload with a 409 validation error. The app therefore builds the library from source with Rust during `flutter build`, set in `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    payjoin:
      build: source
```

Building from source needs Rust and the same targets as the Trezor bridge above:

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
```

The first build takes a few extra minutes while Cargo compiles the library.

#### iOS 27 and misaligned libraries

Rust's strip step can leave a library's string table misaligned ([rust-lang/rust#157750](https://github.com/rust-lang/rust/issues/157750)). iOS 27 and macOS 27 refuse to load such a library when it was built with Xcode 27 or later, and payjoin then fails as if its server were unreachable.

- `ios/scripts/rust/rustup` wraps `rustup` to skip that step. The Xcode build puts it first in `PATH`.
- `ios/scripts/check_library_alignment.sh` runs at the end of the Xcode build and fails it if any bundled library is misaligned. If it fails on a build cached before this change, run `flutter clean` and build again.
- To run the payjoin tests on macOS 27, use the same wrapper:

```bash
PATH="$PWD/ios/scripts/rust:$PATH" fvm flutter test test/services/payjoin
```

Remove both scripts once the payjoin package builds with a Rust version that includes the fix.

### Code Generation

```bash
dart run build_runner build --delete-conflicting-outputs
dart run realm generate
flutter pub run slang
```

Or run all at once:

```bash
make ready
```

> If Realm generation fails, run `dart run build_runner clean` first.

### Environment Variables

This project requires environment variables configured via `flutter_dotenv`. Create the file for the flavor you're building (`regtest.env` for local development, `mainnet.env` for mainnet builds) in the project root.

`regtest.env` (used by the default `flutter run --flavor regtest` in Quick Start, no secrets required):

```env
NETWORK_TYPE=regtest
```

`mainnet.env` (only needed if you build with `--flavor mainnet`; the `FIREBASE_*` values below are only read when building with `--dart-define=USE_FIREBASE=true`, so they can be left blank for local builds):

```env
NETWORK_TYPE=mainnet

# ------- Bark Wallet (Second's public Ark server) --------
ARK_SERVER_URL=https://ark.second.tech
ARK_ESPLORA_URL=https://mempool.second.tech

# ------- Firebase (leave blank unless you have your own Firebase project) --------
FIREBASE_MESSAGING_SENDER_ID=
FIREBASE_PROJECT_ID=
FIREBASE_STORAGE_BUCKET=

# Android
FIREBASE_API_KEY_ANDROID=
FIREBASE_APP_ID_ANDROID=

# iOS
FIREBASE_API_KEY_IOS=
FIREBASE_APP_ID_IOS=
FIREBASE_IOS_BUNDLE_ID=
# ------- Firebase End --------
```

### Android Keystore Setup

Generate a local keystore for Android builds:

```bash
keytool -genkey -v -keystore android/app/local.jks \
  -storepass android -alias local -keypass android \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=Local Dev,O=Coconut,C=KR"
```

Create `key_regtest.properties` and `key_mainnet.properties` under the `android/` directory:

```properties
keyAlias=local
storeFile=../app/local.jks
```

Release signing passwords are not stored in these files. For local Android release builds, run:

```bash
./android/scripts/build_android_release.sh
```

The script prompts once for the keystore/key password and uses it for both `storePassword` and `keyPassword` during the build.

For local Android release runs on a connected device, run:

```bash
./android/scripts/run_android_release.sh
```

This uses the Android debug keystore for the local release run only.

### Run

```bash
# Debug
flutter run --flavor regtest

# Release on a connected Android device
./android/scripts/run_android_release.sh
```

### Flavors

| Flavor | Description |
|--------|-------------|
| `mainnet` | Real Bitcoin mainnet — production release distributed via app stores |
| `regtest` | Local testnet — for learning and development |

### IDE Configuration

**Android Studio / IntelliJ**

Run → Edit Configurations... → Set Build Flavor to `regtest`

**VS Code** — `.vscode/launch.json`:

```json
{
  "name": "coconut_wallet (debug)",
  "request": "launch",
  "type": "dart",
  "args": ["--flavor", "regtest"]
}
```

> **⚠️ Mainnet Self-Build Disclaimer**: If you build and run the app from source on mainnet outside of official distribution channels (App Store / Google Play), we assume no responsibility for any loss of funds or errors that may occur. Please use `regtest` mode for development and testing.

## Coconut Open Store (CCOS)

Coconut Wallet is opening up to external contributors through **CCOS (Coconut Contribution Open Store)** — the path for proposing new features and extensions, not fixes or improvements to something that already exists. Every proposal is classified as 🟢 Green (open to propose freely), 🟡 Yellow (needs pre-review), or 🔴 Red (not accepted) before implementation starts.

- [CCOS docs](./docs/ccos/README.md) — start here
- [Feature boundary (Green/Yellow/Red)](./docs/ccos/getting_started/feature_boundary.md)
- [Contributor quickstart](./docs/ccos/getting_started/contributor_quickstart.md)

## Contributing

Please refer to [CONTRIBUTING.md](https://github.com/noncelab/coconut_wallet/blob/main/CONTRIBUTING.md) for details.

If you're proposing a new feature or extension (not a fix or improvement to something that already exists), start with the [CCOS docs](./docs/ccos/README.md) instead.

- [Issues](https://github.com/noncelab/coconut_wallet/issues) — Bug reports and feature requests
- [Pull Requests](https://github.com/noncelab/coconut_wallet/pulls) — New features, documentation improvements, and bug fixes

## Responsible Disclosure

If you discover a critical security vulnerability, please report it directly to [hello@noncelab.com](mailto:hello@noncelab.com) instead of opening a public issue.

## License

MIT License. See [LICENSE](https://github.com/noncelab/coconut_wallet/blob/main/LICENSE) for details.

The MIT license covers the source code only. It does not grant rights to the "Coconut Wallet" or "Nonce Lab" names or logos — see [TRADEMARK.md](https://github.com/noncelab/coconut_wallet/blob/main/TRADEMARK.md) for the separate trademark and brand usage policy.

### Dependencies

All third-party libraries used in this project are licensed under MIT, BSD, or Apache. See the [full list](https://github.com/noncelab/coconut_wallet/blob/main/lib/oss_licenses.dart) for details.

## Community & Links

| | |
|---|---|
| **Website** | [coconut.onl](https://coconut.onl)|
| **X (Twitter)** | [@CoconutWallet 🌐](https://x.com/CoconutWallet) / [@Coconut 🇰🇷](https://x.com/Coconut_BTC) |
| **Discord** | [Join our Discord](https://discord.gg/VjZxYaQCRj) |
| **Documentation** | [Tutorials & Docs](https://tutorial.coconut.onl) |
| **GitHub** | [github.com/noncelab](https://github.com/noncelab) |
| **Company Site** | [NonceLab](https://noncelab.com) |


</br>
<img src="./assets/readme/coconut-logo.png" alt="Coconut Logo" width="320"/>
