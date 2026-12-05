# Became Repo

iPhone code reader for browsing Bitbucket Server / Data Center and Bitbucket Cloud repositories, paired with a read-only Gemini 2.5 agent that cites source lines directly into the code canvas.

## Features

- **Bitbucket Server/DC + Cloud**: Connect self-hosted Bitbucket Server (`/rest/api/1.0`) or Bitbucket Cloud (`/2.0`) with tokens stored in iOS Keychain. Works immediately offline with built-in demo repositories.
- **File Explorer & Branch Switcher**: Browse directory trees, switch branches, inspect commit history, and search across repository files.
- **Code Canvas**: Native syntax highlighting, tabular line gutter, line-wrap toggle, bookmarks, and tap-to-select line range with inline **Ask Gemini**.
- **Gemini Agent Tab**: Uses Gemini 2.5 Flash/Pro function calling (`list_files`, `search_code`, `read_file`, `list_commits`) with a live Agent Trace Card and tappable `file:line` citation keycaps.
- **Code Privacy Controls**: Per-repository AI lock toggle and automatic **Secret File Guard** blocking `.env`, `*.pem`, `*.key`, `*.p12`, `id_rsa`, and credential files from agent reads.

## Preview the UI right now

Open `prototype/index.html` in your browser to interact with all four tabs, dark/light mode, line selection, and Gemini trace jump links before installing Xcode.

## Run on iPhone / Simulator

1. Install **Xcode** (15.4 or newer, iOS 17+ SDK) from the Mac App Store.
2. Open `BecameRepo.xcodeproj` in Xcode.
3. Select the `BecameRepo` target -> **Signing & Capabilities** -> pick your Apple ID / Personal Team.
4. Choose an iPhone Simulator or connected iPhone and press `Cmd + R`.

Optional: if you add new files later and use XcodeGen, regenerate the project with:

```bash
xcodegen generate
```

## Design Credit

UI direction and token architecture follow `/unslop` by Damir Sokolovsky ([@heydamir](https://x.com/heydamir), CC BY 4.0). See `DESIGN.md` for full token definitions.
