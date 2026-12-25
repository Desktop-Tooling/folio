# Folio

Visual Typst document studio built with D, `dew`/`dui`, `tgc`, `typst-d` (Typst `0.15.1`), and `repo-drive` (`repodrive-vfsd`).

Public label: `0.1.0+typst.0.15`

## Features

- **Three calm editing modes** (`Page` | `Split` | `Source`):
  - **Page (default):** cached RGBA8 page sheets rendered via `dew`'s `DisplayList.imageBlit`, single or two-page spread, click-to-edit floating **Source Lens** with syntax-safe span patching and automatic rollback, locked-element indicators, and built-in **LaTeX-to-Typst** paste conversion.
  - **Split:** virtualized Typst syntax-highlighted source editor beside the live preview, with a **flip-sides** toggle (`L|R` ↔ `R|L`) and bidirectional jump.
  - **Source:** focused code editing backed by `text-engine-d` `PieceTable`.
- **Crash-isolated Typst engine (`typst-d`)** with official searchable `codex::SYM` math & Greek symbols.
- **Generic version history (`repo-drive` `IVersionProvider`)**: browse revisions, branches, and worktrees through `repodrive-vfsd` (auto-closing when Folio exits), preview historical multi-file Typst pages with zero `git checkout`, create checkpoints, restore safely, optionally request ProjFS/WinFsp/FUSE virtual mounting, or hand off to your dedicated Git client.
- **Standardized `SettingsShell`**, 3-card **Updates & Diagnostics** (`app-essentials`), revisitable **What's new** changelog, `protorpc` UI test probe (`test-probe` / `minimal` configs), and FreeCLI `help.kdl` rendered by `prohelp`.

## Build & Test

```bash
prohelp check help.kdl
dub test -c unittest --compiler=ldc2
dub build -c test-probe --compiler=ldc2
dub build -c minimal --compiler=ldc2
dub build -c windowed --compiler=ldc2 --build=release
```

## License

MIT — see [LICENSE](LICENSE).
