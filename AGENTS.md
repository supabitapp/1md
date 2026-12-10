# 1md agent guide

1md is a Rust desktop app on [GPUI Kit](https://github.com/longbridge/gpui-kit) for macOS,
Windows and Linux, plus native iOS and Android apps. `README.md` covers setup
and commands; this file covers the rules.

## Layout

- `src/` is the desktop UI, Rust on GPUI Kit. `crates/notebook/` handles storage, sync and presence for desktop and iOS.
- `apple-editor/` contains the native macOS notebook and the Markdown editing package shared with iOS. Run `mise run macos` after changing the Mac app.
- `ios/` is a SwiftUI app. XcodeGen generates the Xcode project from
  `ios/project.yml`; edit that file, never the generated `.xcodeproj` or
  `Info.plist`.
- `android/` is a Jetpack Compose app built with the Gradle wrapper.
- Rust, Swift and Kotlin identifiers can't start with a digit, so the crate,
  the Xcode target and the Android package are `onemd` or `OneMD`. The binary
  and every name a person sees are `1md`.
- `ios/bridge/` exposes the notebook to both Apple apps through UniFFI. Keep the desktop and mobile UIs separate.
  Add shared code only when a feature needs the same logic on both clients.

## Checks

- Push verified changes directly to `origin/main`.
- Run `mise run ci` before every push: rustfmt check, clippy with
  `-D warnings`, and the release build. Run `mise run ios` or
  `mise run android` when you touch those directories. CI runs all of them.
- Read build and lint output whole. Filtering it through `grep` or `head`
  hides the failure you are looking for.
- `unwrap` and `expect` warn, and CI turns warnings into errors: handle the
  error or restructure. `dbg!` is denied. Tests may unwrap, expect, panic and
  `dbg!` (`clippy.toml`).

## Desktop UI

- Use GPUI Kit for desktop UI and its components for editing, inputs,
  buttons and window chrome. Reach for platform APIs where the kit has no
  equivalent.
- Use the active theme for colours and fonts. Write copy in sentence case
  and use "1md" as the product name.
- Verify visual changes with `mise run snap out.png` on macOS or Linux.
  Open the PNG and inspect it. Use `ONEMD_DATA_DIR` to render an existing
  closed profile. Check input, focus and window behaviour with `mise run dev`.
- Keep GPUI Kit pinned in `Cargo.toml`. When updating it, run the editor
  tests, `mise run ci` and a snapshot.

## Mobile

- Each phone app is native: SwiftUI on iOS (Swift 6, iOS 18+), Jetpack
  Compose on Android (minSdk 31, targetSdk 36). Don't bring a
  cross-platform UI framework to the phones.
- `mise run ios` generates the project and builds for the simulator without
  signing. `mise run android` builds a debug APK with Java 17; Gradle finds the
  SDK through `ANDROID_HOME` or `android/local.properties`.
- iOS inherits system tints and appearance. Android defines its dark theme colours locally.
- `com.example.onemd` is a placeholder app ID.

## Code shape

- Keep source files under 800 lines, not counting tests. 1,500 is a hard cap.
  Split by capability.
- No speculative seams. Add a trait, platform abstraction or plugin point only
  when there are two real implementations or a current test needs the
  substitution. Per-platform modules stay concrete.
