# MacVitals

A native Mac app that shows CPU (per core), GPU, temperature, memory, disk, network, battery and process usage, live and over the last 30 days.

- **Build:** `./build.sh` creates `dist/MacVitals.app`. It needs macOS 14+ and Apple's Command Line Tools (`xcode-select --install`), not Xcode.
- **Install:** `./install.sh` builds, checks the readings and replaces the copy in Applications.
- **Run:** open `dist/MacVitals.app`, or drag it to Applications first.
- **Check the readings:** `dist/MacVitals.app/Contents/MacOS/MacVitals --self-check`
- **Draw every page to PNG:** `dist/MacVitals.app/Contents/MacOS/MacVitals --snapshot <folder>`

History is recorded only while the app is running. Closing the window leaves it in the menu bar; quit from there.
Records stay on this Mac in `~/Library/Application Support/MacVitals/history.jsonl`.

Temperatures come from Apple's built-in sensors, read through calls Apple doesn't document (see `Thermals.swift`). The app is always dark.

Views use observable objects instead of `@State`, because the `@State` macro in recent SDKs needs full Xcode.
