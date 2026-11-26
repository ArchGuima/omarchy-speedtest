# Speed Test (`archguima.speedtest`)

Minimalist internet connection measurement widget for the [Omarchy](https://omarchy.org/) bar. Features side-by-side logarithmic download and upload gauges, directional particle animations scaled to live throughput, latency and jitter readouts, and a persistent local measurement history.

![Speed Test Preview](preview.png)

## Features

- **Side-by-side Download & Upload Gauges:** Logarithmic `0 – 1 Gbps` arc dials with distinct directional animations (inward cyan streaks for download, outward violet particles for upload).
- **Latency & Jitter:** Unloaded HTTPS/TLS round-trip latency and jitter with outlier filtering, plus PoP location and ISP detection.
- **Measurement History:** Click the gear icon in the top-right corner to inspect averages, past runs (up to 100 entries), and clear history with two-step confirmation.
- **Zero External Binaries:** Uses a pure Python 3 standard-library HTTPS runner (`scripts/speedtest-runner.py`) with full TLS verification — works out of the box on `x86_64` and `aarch64` with no proprietary CLI or EULA required.
- **Theme & Motion Aware:** Follows Omarchy's active theme typography/surfaces, live language switching (`en`, `pt`, `pt-BR`), and `omarchy toggle animations`.

## Installation

```bash
omarchy plugin add https://github.com/ArchGuima/omarchy-speedtest --enable
omarchy bar put archguima.speedtest --section right
```

## Removal

```bash
omarchy plugin remove archguima.speedtest
```

Optional cleanup of local measurement history:

```bash
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/speedtest"
```

## Dependencies

- `python3` (standard library only: `http.client`, `ssl`, `json`, `threading`, `statistics` — pre-installed on Omarchy / Arch Linux; no external packages or third-party binaries required)
- `bash` and coreutils (`mkdir`, `chmod`, `touch`, `rm`) for initial `0700`/`0600` local state preparation

No sudo or pkexec is required.

## Usage & IPC Commands

- **Left-click** bar icon: open or close the Speed Test panel.
- **Middle-click** bar icon: start or stop a measurement in the background.
- **Keyboard:** `Enter` / `Space` starts or stops a measurement; `Esc` exits history view or closes the panel; `Tab` navigates panel controls.

Control from scripts or keybindings via `omarchy-shell`:

```bash
omarchy-shell archguima.speedtest toggle
omarchy-shell archguima.speedtest.run start
omarchy-shell archguima.speedtest.run stop
omarchy-shell archguima.speedtest.run toggle
omarchy-shell archguima.speedtest.run history
```

Optional Hyprland keybinding in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + S", "Speed Test", { panel = "archguima.speedtest" })
```

## Privacy & Security

- **On-demand only:** Never generates background network traffic on a timer. Network requests happen exclusively when you start a test.
- **Endpoints:** Connects over HTTPS (`TLS 1.2+` with certificate and hostname verification) to `https://speed.cloudflare.com` (`/meta`, `/cdn-cgi/trace`, `/__down`, `/__up`) to measure latency, download, and upload throughput. Your public IP address is visible to Cloudflare as part of normal HTTPS communication; no public shareable result URLs are created.
- **UI & Input Hardening:** Every QML `Text` element explicitly enforces `Text.PlainText`, all external strings are sanitized and length-capped in `Model.js`, and history files are capped at `256 KB` / `100` entries.
- **Local Storage:** History is stored locally in `${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/speedtest/history.json` with `0700` directory and `0600` file permissions.

## Development & Tests

```bash
node --test tests/model.test.mjs
python3 -B -m unittest discover -s tests -p 'test_*.py'
omarchy plugin validate .
```

## License

[MIT](LICENSE)
