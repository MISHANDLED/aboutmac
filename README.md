# aboutmac

A fastfetch-style system summary for macOS, written in Swift with no dependencies. Colors follow your macOS accent color. Output is plain text without logo or colors when piped or when `NO_COLOR` is set.

![aboutmac --animate](docs/animate.gif)

`--logo icon` draws your Mac's own device icon:

![aboutmac --logo icon](docs/icon.png)

`--live` keeps running like `top`, with CPU and network traffic:

![aboutmac --live](docs/live.gif)

## Install

aboutmac runs on Apple silicon Macs with macOS 14 or later.

With Homebrew:

```sh
brew install MISHANDLED/tap/aboutmac
```

From source (Xcode 16 or later):

```sh
git clone https://github.com/MISHANDLED/aboutmac && cd aboutmac
swift build -c release
mkdir -p ~/.local/bin && cp "$(swift build -c release --show-bin-path)/aboutmac" ~/.local/bin/
```

## Usage

Flags: `--logo <value>`, `--no-logo` (same as `--logo none`), `--animate`, `--no-animate`, `--live`, `--copy`, `--help`, `--version`. The env var `ABOUTMAC_LOGO` sets the logo too; the flag wins.

Logo values:
- `apple` (default): ASCII Apple in the six classic stripes. Falls back to `apple-small`, then no logo, on a narrow terminal.
- `apple-small`: a smaller ASCII Apple.
- `icon`: this Mac's own device icon in half-blocks.
- `none`: no logo.
- a file path: an image (png, jpg, jpeg, heic, gif, tiff, webp, icns) drawn in half-blocks, or a text file. Text with ANSI colors is printed as is, plain text gets the accent gradient.

Animation (needs a color terminal; piped output stays plain):
- `--animate` (or env `ABOUTMAC_ANIMATE=1`) plays a 1.2 s intro. `--no-animate` wins over the env var.
- Animated logos: a GIF, APNG or WebP image, or a text file split by lines of `---` (an optional first line `fps=N`, 1 to 60, sets the rate; default 10). They play with `--animate` and show frame 0 otherwise.
- `--live` runs like `top` on the alternate screen: memory, swap, battery, uptime, Wi-Fi, Local IP, CPU and Traffic refresh every second, disk every 10 s. Bars ease to new values, animated logos loop, the Apple stripes cycle. `q`, Esc or Ctrl-C quits. It needs a color terminal (exit 2 otherwise).
- `--copy` copies the plain report (no colors, logo or bars) to the clipboard, then prints as usual. With `--live` the confirmation line is printed after you quit.

Wi-Fi shows the SSID only when macOS exposes it. To allow that, run `sudo ipconfig setverbose 1` yourself.

The recordings were made with [agg](https://github.com/asciinema/agg). The user, host and IP in them are placeholders.
