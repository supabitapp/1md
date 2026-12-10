# 1md

1md is a local-first Markdown notebook for macOS, Windows, Linux, and iOS. The
desktop app uses GPUI Kit for editing, SQLite for storage, and iroh to connect
paired devices. Yrs merges edits made to the same note, including edits made
while a device is offline.

Start typing to create a note. Type `# Trip plan` and press Return to see the
heading in bold. Move the caret back to the heading to edit its Markdown.
Use **Find a note** (⌘K on macOS, Ctrl+K elsewhere) to search the notebook,
pin a note, or recover one from **Recently deleted**. **New note** (⌘N or
Ctrl+N) opens a blank note. Edits are saved as you type.

To sync two desktops, open **Devices → Copy invitation** on one and paste the
invitation into **Devices → Join device** on the other. The single-use
invitation expires after five minutes. Pairing combines both notebooks,
including future notes and edits. Each paired desktop keeps its own copy.
The footer confirms when a peer has saved your changes. If the other desktop
is offline, the two catch up the next time they are running together.

When two paired desktops have the same note open, each sees the other's
colored cursor and selection. Hover over a cursor to see the device name.
Open **Devices → Jump to [device name]** to move to its current note and
cursor once. You can then keep editing independently. Cursor positions travel
over the live connection and expire when a device goes away.

Cargo package names can't start with a digit, so the crate, the Swift module
and the Kotlin package are `onemd`; the binary and the app's name are `1md`.

[mise](https://mise.jdx.dev) installs the pinned Rust toolchain and
[mr boxington](https://mr-boxington.jdx.dev), a shared compile cache that
`cargo` runs through, so other checkouts and worktrees reuse compiled crates.

```sh
mise install          # Rust 1.99.1 with clippy and rustfmt, plus mbx
mise run dev          # open the window
mise run snap         # render headless to hello.png
mise run lint         # rustfmt check and clippy with -D warnings
mise run ci           # everything CI runs
mise run ios          # build the iOS app for the simulator
mise run android      # build the Android debug APK
```

The desktop component library is pinned in `Cargo.toml`. Run `mise exec -- cargo test`
to exercise the editor and pair two isolated notebooks over iroh. Set
`ONEMD_DATA_DIR` to choose a separate profile for a second app instance.

Headless snapshots run on macOS and Linux with the `capture` Cargo feature.
They use a temporary empty notebook unless you specify a profile. Close that
profile's window before taking the snapshot.

Windows builds link the C runtime statically (`.cargo/config.toml`), so the
executable runs without the Visual C++ Redistributable.

CI installs the same tools through `jdx/mise-action`, restores the compile
cache with `jdx/mr-boxington-action` (pushes to `main` save it, pull requests
only restore), runs `mise run ci` on all three OSes, and uploads desktop renders from macOS and Linux.

On Linux, install the [GPUI Kit build dependencies](https://gpui-kit.com/docs/installation).
Headless rendering also needs a Vulkan driver such as Mesa lavapipe.

## Native Mac notebook

Run `./apple-editor/run.sh` to open the AppKit editor. It uses the same
local notebook and paired devices as the GPUI desktop app. Close one Mac
app before opening the other. Use **Devices** to pair with another Mac,
iPhone, Windows, or Linux notebook. Local edits save while offline and
sync over iroh when paired apps are connected again.

**File → New note** creates a synced note. **Find a note** switches between
notes in the library. **Import Markdown** or opening a file in Finder adds
its text to the notebook. Reopening that path selects the imported note.
**Export Markdown** writes a snapshot to a file. Local file links and image
paths sync as Markdown references.

Click a checkbox to toggle it. Click a rendered table, formula, or diagram
to edit its source. Press ⌘⇧M to show the entire document’s Markdown. Use
**Formatting** in the title bar to show formatting controls and **Document
outline** to navigate by heading.

The `MarkdownEditing` Swift package shares Markdown commands and heading
navigation with iPhone. Run `swift test --package-path apple-editor` for
formatting and range-mapping tests. `mise run macos` builds the Mac app with
the Rust notebook bridge. The build requires Xcode with Swift 6.2 or later
and npm. To import the example, run `./apple-editor/run.sh apple-editor/Example.md`.

## Mobile

To pair an iPhone, open **Devices → Show QR code** on the desktop notebook or
**More actions → Devices → Show QR code** on another iPhone. On the joining
iPhone, open **More actions → Devices → Scan QR code**. Point the camera at
the code or choose a screenshot from Photos or Files, then tap **Join notebook**.
Opening the QR code’s link on iPhone takes you to the same confirmation.
You can also copy and paste the invitation. Each invitation works once and
expires after five minutes. Joining combines both notebooks.

Paired devices exchange edits and cursor positions while both apps are open.
Reopening the phone app catches up on offline edits.

Tap **Formatting** in the navigation bar or use the controls above the keyboard
to style the current selection. The editor reveals Markdown on the line you're
editing. Tap a checkbox to mark a task complete. **More actions → Outline**
lists the note's headings. Tap one to move the insertion point there.

- `ios/` uses SwiftUI and a native text view. It accesses the same Rust notebook as the desktop app through UniFFI. [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  generates `OneMD.xcodeproj` from `project.yml`; edit `project.yml`, not
  the project. `mise run ios` generates the Rust XCFramework and Swift bindings, then builds for the simulator
  without signing. Open the generated project in Xcode to run it.
- `android/` is a Jetpack Compose starter app built with the Gradle wrapper.
  `mise run android` installs Java 17 and builds a debug APK. Gradle finds the
  Android SDK through `ANDROID_HOME` or `android/local.properties`
  (Android Studio writes it).

Both use the placeholder ID `com.example.onemd`. CI builds each on
every push and pull request.
