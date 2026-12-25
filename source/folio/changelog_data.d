/// Structured in-app changelog highlights for Folio ("What's new").
module folio.changelog_data;

struct ChangelogHighlight
{
    string icon; /// "sparkles" | "layout" | "math" | "history" | "shield" | "zap"
    string title;
    string body;
    string settingTarget;
    string actionLabel;
}

struct ChangelogRelease
{
    string version_;
    string summary;
    string fullNotesHost;
    string fullNotesUrl;
    immutable(ChangelogHighlight)[] items;
}

static immutable ChangelogRelease[] folioChangelogReleases = [
    ChangelogRelease(
        "0.1.0",
        "First release of Folio — a visual Typst document studio with direct on-page editing, split live preview, searchable math symbols, and generic version history.",
        "GitHub",
        "https://github.com/Desktop-Tooling/folio/releases/tag/v0.1.0",
        [
            ChangelogHighlight(
                "layout",
                "Page, Split, and Source modes",
                "Edit directly on typeset pages in Page mode with a floating Source Lens, pair code and preview side-by-side in Split mode with flip-sides, or focus in Source mode."
            ),
            ChangelogHighlight(
                "math",
                "Math symbol palette and LaTeX paste",
                "Browse and search official Typst math, Greek, operator, and arrow symbols from codex, and paste LaTeX equations directly into Typst math syntax."
            ),
            ChangelogHighlight(
                "history",
                "Generic version history with live VFS previews",
                "Browse revisions, branches, and worktrees through repodrive-vfsd without running git checkout, preview historical multi-file Typst pages, or open your dedicated Git client.",
                "versioning.client",
                "Open this setting"
            ),
            ChangelogHighlight(
                "shield",
                "Syntax-safe edits and crash isolation",
                "On-page edits validate markup before applying and roll back automatically if they break compilation. Rendering runs in a supervised worker process."
            ),
            ChangelogHighlight(
                "zap",
                "Cached page bitmaps and zoom",
                "Unchanged pages stay cached as RGBA8 textures so cursor movement and typing stay calm. Use Ctrl++ / Ctrl+- / Ctrl+0 or Ctrl+Wheel to scale cleanly.",
                "appearance.zoom",
                "Open this setting"
            ),
        ]
    ),
];
