# Became Repo — Design Specification

Built with the `/unslop` craft system (credit: unslop by Damir Sokolovsky, [@heydamir](https://x.com/heydamir), CC BY 4.0).

## Direction

- **Product.** A quiet iPhone code reader for browsing Bitbucket repositories and tracing unfamiliar codebases with a built-in Gemini agent.
- **Character.** Exact, nocturnal, unhurried.
- **World.** Late-night code review desk — matte graphite instruments, crisp monospace contrast, and a single cobalt ink accent drawn from Git and Bitbucket markers.
- **Moments.**
  1. **Code Canvas** — syntax-highlighted source lines with tabular line gutter and line-range selection that surfaces an inline Ask Gemini action.
  2. **Agent Trace Card** — real-time Gemini tool-call trace (`search_code`, `read_file`, `list_files`) with tappable `file:line` reference keycaps that jump straight into the Code Canvas.
- **Signature.** Monospace branch and `file:line` reference keycaps (`main`, `auth.go:142`) with a 1px hairline border, used consistently across repo cards, breadcrumbs, search hits, and AI citations.

## Color System (Graphite Ramp + Cobalt Accent)

### Dark (Default)

| Token | Hex | Role |
| --- | --- | --- |
| `surfaceDeepest` | `#0F0F10` | Tab bar backing, recessed code gutter |
| `background` | `#141415` | Page canvas |
| `surfaceCard` | `#19191B` | Cards, trace panels, list containers |
| `surfaceRaised` | `#232325` | Active rows, inputs, keycaps, secondary buttons |
| `hairline` | `#EDEDED` @ 8% | 1px quiet borders and dividers |
| `hairlineStrong` | `#EDEDED` @ 14% | Selected keycap border, focused input |
| `textPrimary` | `#EDEDED` | Headings, code body, primary labels |
| `textSecondary` | `#A1A1A6` | Descriptions, secondary metadata |
| `textMuted` | `#85858B` | Line numbers, timestamps, muted icons |
| `accent` | `#3B82F6` | Selection, active indicator, code links |
| `accentSoft` | `#3B82F6` @ 14% | Selected line highlight, active keycap tint |
| `accentInk` | `#60A5FA` | Accent text on dark surfaces (high contrast) |
| `positive` | `#4CC38A` | Connected status, added diff lines |
| `negative` | `#E5484D` | Error status, removed diff lines, AI lock warning |

### Light

| Token | Hex | Role |
| --- | --- | --- |
| `surfaceDeepest` | `#F1F1F3` | Recessed gutter and bars |
| `background` | `#FAFAFA` | Page canvas |
| `surfaceCard` | `#FFFFFF` | Cards, trace panels |
| `surfaceRaised` | `#F4F4F5` | Active rows, inputs, keycaps |
| `hairline` | `#171717` @ 8% | 1px quiet borders |
| `hairlineStrong` | `#171717` @ 14% | Focused input, active keycap border |
| `textPrimary` | `#171717` | Primary text |
| `textSecondary` | `#525252` | Secondary text |
| `textMuted` | `#737373` | Line numbers, meta, muted icons |
| `accent` | `#1D4ED8` | Primary interactive accent |
| `accentSoft` | `#1D4ED8` @ 10% | Selected line tint |
| `accentInk` | `#1D4ED8` | Accent text on light surfaces (>= 4.5:1) |
| `positive` | `#16A34A` | Connected status, added lines |
| `negative` | `#DC2626` | Error status, removed lines |

### Syntax Palette (Tuned to Graphite)

| Token | Dark | Light |
| --- | --- | --- |
| Keyword | `#93C5FD` | `#1D4ED8` |
| Type | `#C4B5FD` | `#6D28D9` |
| String | `#6EE7B7` | `#047857` |
| Number | `#FCD34D` | `#B45309` |
| Comment | `#6E6E73` | `#8A8A8E` |
| Function | `#EDEDED` | `#171717` |

## Spacing Scale (4pt Grid)

`4, 8, 12, 16, 20, 24, 32, 40, 48`

- Control inner padding: `8` to `12`
- List row gap: `4` to `8`
- Card inner padding: `16`
- Page horizontal edge padding: `16` (iPhone)
- Section separation: `24`
- Touch target row height: `44` minimum

## Corner Radii (Nested: inner = outer - padding)

- Keycap / small tag: `6`
- Input / button / row highlight: `10`
- Card: `14`
- Sheet / modal panel: `18`

## Typography

- Interface family: SF Pro (system sans), weights `400` (regular) and `500` (medium), `600` (semibold) only for rare emphasis. Sentence case everywhere. Zero uppercase tracked labels. Zero italic emphasis.
- Code and figures: SF Mono (`monospaced`), `.monospacedDigit()` for tabular counts, line numbers, and commit hashes.

## Motion

- Single easing curve: `cubic-bezier(0.22, 1, 0.36, 1)`.
- Durations: `150ms` feedback/toggles, `200ms` popovers, `320ms` sheet/panel transitions.
- Zero looping glows, zero pulsing orbs, zero bouncy springs.
