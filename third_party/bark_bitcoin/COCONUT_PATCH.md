# Coconut patch to bark_bitcoin

This is `bark_bitcoin 0.30.0+bark-0.9.2` from pub.dev (without its `example/`), with these changes.

## Logcat logger (`rust/src/lib.rs`, `rust/Cargo.toml`)

bark's `log` records go straight to Android logcat with the tag `bark`: debug level for
`bark`, `bark_ffi`, `ark`, `server_rpc` and `bitcoin_ext`, info for everything else. Panics are
logged too. It is installed when the library loads (`.init_array`), on Android only.

Off by default: the logs carry invoices, addresses, amounts, VTXO ids and the wallet fingerprint,
and a release build must not write them. Turn them on in a local, uncommitted `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    bark_bitcoin:
      logcat: true
```

`hook/build.dart` then passes `BARK_LOGCAT=1` to cargo and `install()` sets the logger up.

```bash
adb logcat -s bark
```

Why: the SDK's only log sink is `setLogger`, which bark-ffi calls synchronously on whichever
thread logs, usually a tokio worker. The Dart bindings implement that callback with
`Pointer.fromFunction`, which Dart only allows on the isolate's own thread, so the SDK's own
`barkAttachPrintLogger()` aborts the process with SIGABRT on the first log record (in
`Wallet.open`, from `bark_ffi::muniffi::db::open_sqlite_db`). Don't call `setLogger` with this
patch: the `log` crate accepts a single logger per process.

## rustls crypto provider (`rust/src/lib.rs`, `rust/Cargo.toml`)

bark 0.9.2's dependencies turn on both rustls providers: `ureq` (default features, via
`bark-bitcoin-ext`) enables aws-lc-rs and `reqwest` enables ring. With both on, rustls can't pick a
process default, so the first https connection to the Ark server panics in
`server_rpc::client::transport::create_endpoint` and the process aborts (`panic = "abort"`). bark's
CLI installs ring itself; bark-ffi doesn't. The library now installs ring when it is loaded
(`.init_array`, `__mod_init_func` on Apple platforms). Plain http servers (local regtest) never hit it.

## Error messages (`lib/src/generated/bark.dart`)

bark-ffi's errors are a uniffi `flat_error`: the variant index followed by the error's message
(`Display`, the full anyhow chain). The uniffi-dart generated reader only reads the index, so
every bark error reached Dart as the bare `ErrorException.inner`, with no way to tell a parked
offboard from a refused board. `ErrorExceptionErrorHandler.lift` now returns a `BarkException`
carrying the message (`toString()` is the message).

## iOS deployment target (`hook/build.dart`, `pubspec.yaml`)

`native_toolchain_rust` passes no iOS deployment target to cargo. The C code that crates build
with `cc` (zstd, sqlite, ring) then targets the Xcode SDK's version (e.g. iOS 26.2) while rustc
links for iOS 10, and the link fails (`___chkstk_darwin` undefined). The hook now sets
`IPHONEOS_DEPLOYMENT_TARGET` to the app's iOS version through `extraCargoEnvironmentVariables`.

## Updating

Copy the new release from the pub cache (or the `dart/` directory of
https://gitlab.com/ark-bitcoin/bark-ffi-bindings at the matching tag), drop `example/`, and
re-apply the `COCONUT PATCH` hunks (two in `rust/`, one in `lib/src/generated/bark.dart`, one in `hook/build.dart`). The bark version must match the Ark server's.
