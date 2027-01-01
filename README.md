# MacVitals

A native Mac app that shows CPU (per core), GPU, temperature, memory, disk, network, battery and process usage, live and over the last 30 days.

**[Download the latest version](https://github.com/gourabpatra/MacVitals/releases/latest)** for Macs with an Apple chip and macOS 14 or later.

![The Overview page: a dial with one spoke per CPU core around the chip temperature, tiles for CPU, memory, GPU, disk, download and battery, and a CPU usage chart](docs/overview.png)

**Temperature:** the chip, its hottest spot, storage and battery, plus every sensor the Mac reports.

![The Temperature page: four gauges, a five-minute chart of the chip temperature, and a list of 16 sensors](docs/temperature.png)

**CPU and GPU:** usage over time and for each core.

![The CPU and GPU page: processor facts, a CPU usage chart and one bar per core](docs/cpu-gpu.png)

## Install

1. Download the zip from the [latest release](https://github.com/gourabpatra/MacVitals/releases/latest) and unzip it.
2. Drag **MacVitals** to your Applications folder.
3. Try to open it. macOS blocks it the first time, because the app isn't notarized by Apple. Close the warning.
4. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**, then confirm. You only need to do this once for each copy you download.

### Or build it yourself

You need macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`). You don't need Xcode.

```
git clone https://github.com/gourabpatra/MacVitals.git
cd MacVitals
./install.sh
```

This builds the app, checks its readings, puts it in Applications and opens it. If you already have MacVitals there, it is replaced.

## Good to know

- **Temperatures have only been tested on an M5 Pro.** Other Apple chips name their sensors differently, so some readings may be missing or grouped differently. Macs with Intel chips probably won't show a chip temperature. If yours looks wrong, please open an issue with the output of the self-check below.
- **History** is recorded only while the app is running. Closing the window leaves it in the menu bar; quit from there. Records stay on your Mac in `~/Library/Application Support/MacVitals/history.jsonl`.

## For developers

- **Build only:** `./build.sh` creates `dist/MacVitals.app`.
- **Self-check:** `dist/MacVitals.app/Contents/MacOS/MacVitals --self-check` tests the readings and lists every sensor.
- **Draw every page to PNG:** `dist/MacVitals.app/Contents/MacOS/MacVitals --snapshot <folder>`

Temperatures come from Apple's built-in sensors, read through calls Apple doesn't document (see `Thermals.swift`). The app is always dark.

Views use observable objects instead of `@State`, because the `@State` macro in recent SDKs needs full Xcode.

## License

[MIT](LICENSE). Free to use, change and share, as long as you keep the copyright notice.
