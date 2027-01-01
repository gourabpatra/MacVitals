# MacVitals

A native Mac app that shows CPU (per core), GPU, temperature, memory, disk, network, battery and process usage, live and over the last 30 days.

![The Overview page: a dial with one spoke per CPU core around the chip temperature, tiles for CPU, memory, GPU, disk, download and battery, and a CPU usage chart](docs/overview.png)

**Temperature:** the chip, its hottest spot, storage and battery, plus every sensor the Mac reports.

![The Temperature page: four gauges, a five-minute chart of the chip temperature, and a list of 16 sensors](docs/temperature.png)

**CPU and GPU:** usage over time and for each core.

![The CPU and GPU page: processor facts, a CPU usage chart and one bar per core](docs/cpu-gpu.png)

## Build and install

- **Build:** `./build.sh` creates `dist/MacVitals.app`. It needs macOS 14+ and Apple's Command Line Tools (`xcode-select --install`), not Xcode.
- **Install:** `./install.sh` builds, checks the readings and replaces the copy in Applications.
- **Run:** open `dist/MacVitals.app`, or drag it to Applications first.
- **Check the readings:** `dist/MacVitals.app/Contents/MacOS/MacVitals --self-check`
- **Draw every page to PNG:** `dist/MacVitals.app/Contents/MacOS/MacVitals --snapshot <folder>`

History is recorded only while the app is running. Closing the window leaves it in the menu bar; quit from there.
Records stay on this Mac in `~/Library/Application Support/MacVitals/history.jsonl`.

Temperatures come from Apple's built-in sensors, read through calls Apple doesn't document (see `Thermals.swift`). The app is always dark.

Views use observable objects instead of `@State`, because the `@State` macro in recent SDKs needs full Xcode.

## License

[MIT](LICENSE). Free to use, change and share, as long as you keep the copyright notice.
