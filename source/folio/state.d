/// Application state & root UI builder for Folio Visual Typst Studio.
module folio.state;

import app_essentials;
import dew;
import dui;
import dui.icons_lucide;
import dui.settings_shell;
import dui.theme_paint : hintSurface, SurfaceRole;
import folio.buffer;
import folio.canvas_view;
import folio.history_panel;
import folio.probe;
import folio.settings;
import folio.settings_view;
import folio.source_view;
import folio.symbols_panel;
import repodrive.vfs_client;
import repodrive.versioning;
import std.algorithm : clamp, max, min;
import std.conv : to;
import std.file : exists, thisExePath, write;
import std.format : format;
import std.path : buildPath, dirName;
import std.string : strip;
import typst;

enum string embeddedInstallerKdl = import("installer.kdl");

/// Folio brand tile icon (mirrors assets/icons/folio-mark.svg).
static immutable IconGlyph appIconFolio = IconGlyph("folio-app", 128f, [
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba(0x11, 0x16, 0x22, 255), [
        IconPrim.rect(0f, 0f, 128f, 128f, 28f),
    ]),
    IconLayer(IconColorSlot.custom, false, 2f, true, ColorRgba(0x25, 0x30, 0x47, 255), [
        IconPrim.rect(1f, 1f, 126f, 126f, 27f),
    ]),
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba(0xF8, 0xFA, 0xFC, 255), [
        IconPrim.rect(31f, 22f, 66f, 84f, 6f),
    ]),
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba(0x14, 0xB8, 0xA6, 255), [
        IconPrim.rect(41f, 39f, 6f, 52f, 2f),
        IconPrim.rect(53f, 39f, 16f, 7f, 2f),
    ]),
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba(0x11, 0x16, 0x22, 255), [
        IconPrim.rect(53f, 55f, 33f, 7f, 2f),
        IconPrim.rect(53f, 70f, 26f, 7f, 2f),
    ]),
    IconLayer(IconColorSlot.custom, true, 0f, true, ColorRgba(0x38, 0xBD, 0xF8, 255), [
        IconPrim.rect(74f, 85f, 12f, 6f, 1f),
    ]),
]);

enum StudioMode : ubyte
{
    page,
    split,
    source,
}

enum SidebarPanel : ubyte
{
    outline,
    symbols,
    history,
    diagnostics,
    settings,
}

private ClickHandler makeModeClick(FolioState st, StudioMode m) @trusted
{
    return () @trusted { st.setMode(m); };
}

private ClickHandler makePanelClick(FolioState st, SidebarPanel p) @trusted
{
    return () @trusted { st.setPanel(p); };
}

private ClickHandler makeOutlineJump(FolioState st, size_t line) @trusted
{
    return () @trusted {
        st.scrollLine = line > 0 ? line - 1 : 0;
        st.caretOffset = st.buffer.offsetAt(st.scrollLine, 0);
        if (st.mode == StudioMode.page)
            st.setMode(StudioMode.split);
        st.app.requestRebuild();
    };
}

final class FolioState
{
    DuiApp app;
    FolioSettings settings;
    AppEssentials essentials;
    SettingsShellState settingsShell;
    FolioProbeBridge probe;

    FolioBuffer buffer;
    TypstSession session;
    TypstWorkerClient worker;
    CompileResult lastCompile;
    CachedPageTile[] pageCache;
    ulong lastCompiledVersion = 0;

    HitTestResult activeHit;
    bool lensOpen = false;
    State!string lensText;
    State!string symbolSearch;
    string activeSymbolCategory = "all";
    SymbolEntry[] symbols;

    IVersionProvider versionProvider;
    VfsDaemonClient vfsDaemon;
    RevisionEntry[] revisions;
    BranchEntry[] branches;
    WorktreeEntry[] worktrees;
    string selectedRevId;
    bool vfsMounted = false;
    string historyStatus;

    StudioMode mode = StudioMode.page;
    SidebarPanel panel = SidebarPanel.outline;
    size_t currentPage = 0;
    size_t scrollLine = 0;
    size_t caretOffset = 0;
    bool isDark = true;
    string statusMessage = "Ready";

    State!bool autoCheckState;
    State!bool verboseLogState;

    void delegate(string url) @trusted onOpenUrl;
    void delegate(bool dark) @trusted onThemeChanged;
    void delegate() @trusted onRequestOpenFile;
    void delegate() @trusted onRequestQuit;
    void delegate() @trusted onMinimize;
    void delegate() @trusted onMaximizeRestore;
    bool delegate() @trusted isMaximized;
    WindowChromeMode chromeMode = WindowChromeMode.native_;

    this() @trusted
    {
        bool isUpgrade;
        settings = loadFolioSettings(isUpgrade);
        isDark = settings.darkMode;
        settingsShell.activeCategoryId = isUpgrade ? "whatsnew" : "general";
        if (isUpgrade)
            panel = SidebarPanel.settings;

        buffer = new FolioBuffer(defaultWelcomeDoc(), "Welcome.typ");
        session = new TypstSession();

        app.bind(lensText);
        app.bind(symbolSearch);
        autoCheckState = State!bool(settings.autoCheckUpdates);
        verboseLogState = State!bool(false);
        app.bind(autoCheckState);
        app.bind(verboseLogState);

        symbols = loadTypstSymbols();
        initEssentials();
        recompileAndCache(true);
    }

    static string defaultWelcomeDoc() @safe pure nothrow
    {
        return "= Folio Visual Typst Studio\n\n"
            ~ "Click any text on the page to open its inline *Source Lens*, or switch to _Split_ mode to edit source beside the live preview.\n\n"
            ~ "== Typography & Math\n\n"
            ~ "Inline formulas like $E = m c^2$ and display equations typeset natively via Typst 0.15:\n\n"
            ~ "$ integral_0^oo e^(-x^2) dif x = sqrt(pi) / 2 $ <eq:gauss>\n\n"
            ~ "== Generic Version History\n\n"
            ~ "Open *History* in the sidebar to inspect commits, branches, and worktrees via `repodrive-vfsd` without running `git checkout`.\n";
    }

    private void initEssentials() @trusted
    {
        string exePath;
        try exePath = thisExePath(); catch (Exception) {}
        const dir = folioDataDir();
        BuildInfo bi;
        bi.appId = "folio";
        bi.appName = "Folio";
        bi.appVersion = folioVersion;
        bi.toolkit = "D + dui / dew / tgc + typst-d";
        bi.repoSlug = "Desktop-Tooling/folio";
        bi.wingetId = "DesktopTooling.Folio";
        bi.issuesUrl = "https://github.com/Desktop-Tooling/folio/issues";
        bi.homepageUrl = "https://github.com/Desktop-Tooling/folio";
        bi.logsDir = buildPath(dir, "logs");
        bi.configDir = dir;
        bi.dataDir = dir;
        bi.executablePath = exePath;
        bi.quietInstallerArgs = ["/S"];
        bi.relaunchAfterInstall = true;
        auto decl = loadBundledUpdateConfig(exePath, embeddedInstallerKdl);
        applyDeclarativeUpdateConfig(bi, decl);
        essentials = new AppEssentials(bi, false);
        essentials.setAutoCheck(settings.autoCheckUpdates);
        essentials.daemonStatusProvider = () @trusted => vfsDaemon !is null ? "repodrive-vfsd attached" : "standalone";
        essentials.onStateChanged = () @trusted { app.requestRebuild(); };
    }

    void openDocument(string path) @trusted
    {
        buffer = FolioBuffer.openFile(path);
        auto dir = dirName(path);
        session.setRootDir(dir);
        attachVersioning(dir);
        currentPage = 0;
        scrollLine = 0;
        caretOffset = 0;
        lensOpen = false;
        activeHit = HitTestResult.init;
        recompileAndCache(true);
        statusMessage = "Opened " ~ buffer.displayName();
        app.requestRebuild();
    }

    void attachVersioning(string dir) @trusted
    {
        if (vfsDaemon !is null)
        {
            vfsDaemon.unsubscribe();
            vfsDaemon = null;
        }
        versionProvider = autoDetectVersionProvider(dir, settings.externalGitClientCmd, settings.externalGitClientName);
        if (versionProvider.providerKind() == "git")
        {
            vfsDaemon = new VfsDaemonClient(versionProvider.rootPath());
            vfsDaemon.ensureRunning(true);
        }
        refreshHistory();
    }

    void refreshHistory() @trusted
    {
        if (versionProvider is null) return;
        revisions = versionProvider.listRevisions(80);
        branches = versionProvider.listBranches();
        worktrees = versionProvider.listWorktrees();
        if (revisions.length && !selectedRevId.length)
            selectedRevId = revisions[0].id;
    }

    void setMode(StudioMode m) @trusted
    {
        mode = m;
        probe.activeMode = m == StudioMode.page ? "page" : (m == StudioMode.split ? "split" : "source");
        if (m != StudioMode.source)
            recompileAndCache(false);
        app.requestRebuild();
    }

    void setPanel(SidebarPanel p) @trusted
    {
        panel = p;
        probe.activePanel = to!string(p);
        if (p == SidebarPanel.history && versionProvider is null && buffer.filePath.length)
            attachVersioning(dirName(buffer.filePath));
        app.requestRebuild();
    }

    void setZoom(float z) @trusted
    {
        settings.userZoom = clamp(z, 0.7f, 2.5f);
        app.dew.setUserZoom(settings.userZoom);
        saveFolioSettings(settings);
        statusMessage = format("Zoom %.0f%%", settings.userZoom * 100f);
        app.requestRebuild();
    }

    void toggleTheme() @trusted
    {
        isDark = !isDark;
        settings.darkMode = isDark;
        saveFolioSettings(settings);
        app.theme.reset(isDark ? ThemeMode.dark : ThemeMode.light);
        if (onThemeChanged !is null)
            onThemeChanged(isDark);
        app.requestRebuild();
    }

    void recompileAndCache(bool force) @trusted
    {
        if (!force && lastCompiledVersion == buffer.contentVersion() && pageCache.length)
            return;
        auto mainName = buffer.displayName();
        session.setSource(mainName, buffer.fullText());
        lastCompile = session.compile(mainName);
        lastCompiledVersion = buffer.contentVersion();
        probe.pageCount = lastCompile.pageCount;

        if (lastCompile.ok && lastCompile.pageCount > 0)
        {
            if (currentPage >= lastCompile.pageCount)
                currentPage = lastCompile.pageCount - 1;
            pageCache.length = lastCompile.pageCount;
            foreach (i; 0 .. lastCompile.pageCount)
            {
                auto img = session.renderPageRgba(i, settings.previewPpi);
                pageCache[i] = CachedPageTile(i, lastCompiledVersion, settings.previewPpi, img);
            }
            statusMessage = format("Compiled %d page(s) in %d ms", lastCompile.pageCount, lastCompile.compileMs);
        }
        else if (lastCompile.diagnostics.length)
        {
            statusMessage = "Compile error: " ~ lastCompile.diagnostics[0].message;
        }
    }

    void previewRevision(string revId) @trusted
    {
        selectedRevId = revId;
        if (versionProvider is null || !buffer.filePath.length)
            return;
        auto root = versionProvider.rootPath();
        auto rel = buffer.filePath.length > root.length ? buffer.filePath[root.length .. $] : buffer.displayName();
        while (rel.length && (rel[0] == '/' || rel[0] == '\\')) rel = rel[1 .. $];

        // Multi-file VFS callback compiles historical revision directly from repodrive-vfsd / object store!
        auto vp = versionProvider;
        auto histSess = new TypstSession("", (string rpath) @trusted => vp.readFileAt(revId, rpath));
        auto mainBytes = vp.readFileAt(revId, rel);
        if (mainBytes is null)
        {
            historyStatus = "File not present in revision " ~ revId;
            app.requestRebuild();
            return;
        }
        histSess.setSource(rel, cast(string) mainBytes);
        auto rep = histSess.compile(rel);
        if (rep.ok && rep.pageCount > 0)
        {
            lastCompile = rep;
            pageCache.length = rep.pageCount;
            foreach (i; 0 .. rep.pageCount)
                pageCache[i] = CachedPageTile(i, 0, settings.previewPpi, histSess.renderPageRgba(i, settings.previewPpi));
            currentPage = 0;
            historyStatus = format("Viewing revision %s (%d page(s))", revId.length > 7 ? revId[0 .. 7] : revId, rep.pageCount);
        }
        else
        {
            historyStatus = "Revision compile failed";
        }
        app.requestRebuild();
    }

    void openLensAt(size_t pageIdx, double xPt, double yPt) @trusted
    {
        auto hit = session.hitTest(pageIdx, xPt, yPt);
        activeHit = hit;
        if (hit.matched && hit.editable)
        {
            lensOpen = true;
            lensText = hit.text;
            statusMessage = format("Selected %s at L%d:%d", hit.kind, hit.line, hit.col);
        }
        else if (hit.matched)
        {
            lensOpen = false;
            statusMessage = "Element is template-generated or locked (" ~ hit.kind ~ ")";
        }
        else
        {
            lensOpen = false;
        }
        app.requestRebuild();
    }

    void applyLensEdit(bool convertLatex = false) @trusted
    {
        if (!activeHit.matched || !activeHit.editable) return;
        auto rep = convertLatex ? latexToTypst(lensText.value) : lensText.value;
        auto mainName = activeHit.file.length ? activeHit.file : buffer.displayName();
        auto outRes = session.patchSpan(mainName, activeHit.spanStart, activeHit.spanEnd, rep, true);
        if (outRes.ok)
        {
            buffer.replaceAll(outRes.newSource);
            recompileAndCache(true);
            lensOpen = false;
            statusMessage = "Applied edit safely";
        }
        else
        {
            statusMessage = "Rolled back: " ~ outRes.error;
        }
        app.requestRebuild();
    }

    void insertSymbol(string symName) @trusted
    {
        if (lensOpen)
        {
            lensText = lensText.value ~ " " ~ symName;
            app.requestRebuild();
            return;
        }
        buffer.insert(caretOffset, symName);
        caretOffset += symName.length;
        recompileAndCache(true);
        statusMessage = "Inserted " ~ symName;
        app.requestRebuild();
    }

    void saveCurrent() @trusted
    {
        string err;
        if (buffer.save(null, err))
            statusMessage = "Saved " ~ buffer.displayName();
        else
            statusMessage = "Save failed: " ~ err;
        app.requestRebuild();
    }

    void exportPdf(string outPath) @trusted
    {
        recompileAndCache(false);
        string err;
        auto bytes = session.exportPdf(err);
        if (bytes is null)
        {
            statusMessage = "PDF export failed: " ~ err;
            return;
        }
        write(outPath, bytes);
        statusMessage = "Exported PDF: " ~ outPath;
    }

    bool handleKey(KeyEvent ev) @trusted
    {
        if (ev.phase != KeyPhase.Down) return false;
        if (ev.ctrl && (ev.key == "=" || ev.key == "+")) { setZoom(settings.userZoom + 0.1f); return true; }
        if (ev.ctrl && ev.key == "-") { setZoom(settings.userZoom - 0.1f); return true; }
        if (ev.ctrl && ev.key == "0") { setZoom(1.0f); return true; }
        if (ev.ctrl && (ev.key == "s" || ev.key == "S")) { saveCurrent(); return true; }
        if (ev.ctrl && (ev.key == "o" || ev.key == "O")) { if (onRequestOpenFile !is null) onRequestOpenFile(); return true; }
        if (ev.ctrl && ev.key == ",") { setPanel(SidebarPanel.settings); return true; }
        if (ev.key == "Escape")
        {
            if (lensOpen) { lensOpen = false; app.requestRebuild(); return true; }
            if (panel == SidebarPanel.settings) { setPanel(SidebarPanel.outline); return true; }
        }
        if (panel == SidebarPanel.settings)
        {
            return handleSettingsHotkeys(ev, settingsShell, (string fk) @safe {}, () @trusted {
                setPanel(SidebarPanel.outline);
            });
        }
        if (mode != StudioMode.page && !lensOpen)
        {
            if (ev.ctrl && (ev.key == "z" || ev.key == "Z")) { if (buffer.undo()) { recompileAndCache(true); app.requestRebuild(); } return true; }
            if (ev.ctrl && (ev.key == "y" || ev.key == "Y")) { if (buffer.redo()) { recompileAndCache(true); app.requestRebuild(); } return true; }
            if (ev.key == "Backspace" && caretOffset > 0) { buffer.removeRange(caretOffset - 1, 1); caretOffset--; recompileAndCache(true); app.requestRebuild(); return true; }
            if (ev.key == "Enter") { buffer.insert(caretOffset, "\n"); caretOffset++; recompileAndCache(true); app.requestRebuild(); return true; }
        }
        return false;
    }

    bool handleTextInput(string text) @trusted
    {
        if (panel == SidebarPanel.settings || mode == StudioMode.page || lensOpen || !text.length)
            return false;
        buffer.insert(caretOffset, text);
        caretOffset += text.length;
        recompileAndCache(true);
        app.requestRebuild();
        return true;
    }

    Widget buildRoot(ref UiBuilder ui) @trusted
    {
        auto topBar = buildTitleBar();
        if (panel == SidebarPanel.settings)
        {
            SettingsChromeActions chrome;
            chrome.onBack = () @trusted { setPanel(SidebarPanel.outline); };
            chrome.backLabel = "Back to Studio";
            chrome.onToggleLightDark = () @trusted { toggleTheme(); };
            chrome.isDark = isDark;
            chrome.onOpenUniConfig = () @trusted {
                if (!openFolioSettingsInUniConfig()) statusMessage = "UniConfig not installed.";
                app.requestRebuild();
            };
            chrome.title = "Settings";
            chrome.appBadge = "Folio v" ~ folioVersion;

            auto catBody = buildFolioSettingsCategoryBody(
                settingsShell.activeCategoryId,
                settings,
                essentials,
                autoCheckState,
                verboseLogState,
                () @trusted { saveFolioSettings(settings); app.requestRebuild(); },
                (float z) @trusted { setZoom(z); },
                () @trusted { toggleTheme(); },
                (string m) @trusted { settings.vfsExposeMode = m; saveFolioSettings(settings); app.requestRebuild(); },
                (string target) @trusted {
                    if (target == "versioning.client") settingsShell.selectCategory("versioning");
                    else if (target == "appearance.zoom") settingsShell.selectCategory("appearance");
                    app.requestRebuild();
                },
                (string url) @trusted { if (onOpenUrl !is null) onOpenUrl(url); }
            );
            return SettingsShell(folioSettingsCategories, settingsShell, catBody, chrome,
                (string id) @safe { app.requestRebuild(); });
        }

        auto sidebar = buildSidebar();
        auto center = buildCenterWorkspace();
        auto bodyRow = HStack(sidebar, Separator(true), center)
            .flexGrow(1).width(Length.percent(100)).clipContent(true).alignItems(AlignItems.Stretch);
        return VStack(topBar, Separator(), bodyRow, Separator(), buildStatusBar())
            .width(Length.percent(100)).height(Length.percent(100)).clipContent(true).alignItems(AlignItems.Stretch);
    }

    private Widget buildTitleBar() @trusted
    {
        const dirtyDot = buffer.dirty ? " ●" : "";
        Widget[] leftKids = [
            VectorIcon(&appIconFolio, 20),
            Label("Folio", LabelStyle.title3),
            Badge(buffer.displayName() ~ dirtyDot, BadgeVariant.outline),
        ];

        Widget[] modeBtns = [
            StyledButton("Page", mode == StudioMode.page ? ButtonVariant.accent : ButtonVariant.plain, makeModeClick(this, StudioMode.page)),
            StyledButton("Split", mode == StudioMode.split ? ButtonVariant.accent : ButtonVariant.plain, makeModeClick(this, StudioMode.split)),
            StyledButton("Source", mode == StudioMode.source ? ButtonVariant.accent : ButtonVariant.plain, makeModeClick(this, StudioMode.source)),
        ];

        Widget[] rightKids = [
            HStack(modeBtns).spacing(2).alignItems(AlignItems.Center),
            Separator(true).height(18),
            StyledButton(settings.previewOnLeft ? "Flip: L|R" : "Flip: R|L", ButtonVariant.plain, () @trusted {
                settings.previewOnLeft = !settings.previewOnLeft;
                saveFolioSettings(settings);
                app.requestRebuild();
            }),
            StyledButton(settings.twoPageSpread ? "2-Page" : "1-Page", ButtonVariant.plain, () @trusted {
                settings.twoPageSpread = !settings.twoPageSpread;
                saveFolioSettings(settings);
                app.requestRebuild();
            }),
        ];

        WindowControlActions winActs;
        if (onMinimize !is null || onMaximizeRestore !is null || onRequestQuit !is null)
            winActs = WindowControlActions(onMinimize, onMaximizeRestore, onRequestQuit, isMaximized !is null ? isMaximized() : false);
        return WindowTitleBar(chromeMode, leftKids, rightKids, winActs, 42f);
    }

    private Widget buildSidebar() @trusted
    {
        // Calm zero-jitter NavRow strip; Settings pinned strictly at bottom-left!
        Widget[] navItems = [
            NavRow(lucideListTodo(), "Outline", panel == SidebarPanel.outline, makePanelClick(this, SidebarPanel.outline), "nav:outline"),
            NavRow(lucideSparkles(), "Symbols", panel == SidebarPanel.symbols, makePanelClick(this, SidebarPanel.symbols), "nav:symbols"),
            NavRow(lucideListTodo(), "History", panel == SidebarPanel.history, makePanelClick(this, SidebarPanel.history), "nav:history"),
            NavRow(lucideInfo(), "Diagnostics", panel == SidebarPanel.diagnostics, makePanelClick(this, SidebarPanel.diagnostics), "nav:diagnostics",
                null, lastCompile.diagnostics.length ? to!string(lastCompile.diagnostics.length) : null),
        ];

        Widget drawerContent;
        final switch (panel)
        {
        case SidebarPanel.outline:
            drawerContent = buildOutlineDrawer();
            break;
        case SidebarPanel.symbols:
            drawerContent = SymbolsPanelWidget(
                symbols, symbolSearch, activeSymbolCategory,
                (string c) @safe { activeSymbolCategory = c; app.requestRebuild(); },
                (string s) @safe { insertSymbol(s); }
            );
            break;
        case SidebarPanel.history:
            drawerContent = HistoryPanelWidget(
                versionProvider, revisions, branches, worktrees, selectedRevId, historyStatus, vfsMounted,
                (string rv) @safe { previewRevision(rv); },
                () @trusted {
                    if (versionProvider is null) { historyStatus = "Open a file first."; app.requestRebuild(); return; }
                    string newId, err;
                    if (versionProvider.createCheckpoint("Folio checkpoint", newId, err)) {
                        refreshHistory();
                        historyStatus = "Saved checkpoint " ~ (newId.length > 7 ? newId[0 .. 7] : newId);
                    } else historyStatus = "Checkpoint failed: " ~ err;
                    app.requestRebuild();
                },
                () @trusted {
                    if (versionProvider is null || !selectedRevId.length || !buffer.filePath.length) return;
                    auto root = versionProvider.rootPath();
                    auto rel = buffer.filePath.length > root.length ? buffer.filePath[root.length .. $] : buffer.displayName();
                    while (rel.length && (rel[0] == '/' || rel[0] == '\\')) rel = rel[1 .. $];
                    string bkp, err;
                    if (versionProvider.restorePath(selectedRevId, rel, bkp, err)) {
                        openDocument(buffer.filePath);
                        historyStatus = "Restored (backup saved)";
                    } else historyStatus = "Restore failed: " ~ err;
                    app.requestRebuild();
                },
                () @trusted {
                    vfsMounted = !vfsMounted;
                    historyStatus = vfsMounted ? "VFS mount requested (" ~ settings.vfsExposeMode ~ ")" : "VFS unmounted";
                    app.requestRebuild();
                },
                () @trusted {
                    if (versionProvider !is null) versionProvider.openInExternalClient(versionProvider.rootPath());
                }
            );
            break;
        case SidebarPanel.diagnostics:
            drawerContent = buildDiagnosticsDrawer();
            break;
        case SidebarPanel.settings:
            drawerContent = Spacer();
            break;
        }

        return hintSurface(
            VStack(
                VStack(navItems).spacing(2).paddingXY(8, 8).width(Length.percent(100)).alignItems(AlignItems.Stretch),
                Separator(),
                VStack(drawerContent).flexGrow(1).width(Length.percent(100)).clipContent(true).alignItems(AlignItems.Stretch),
                Separator(),
                VStack(
                    NavRow(lucideSettings(), "Settings", false, makePanelClick(this, SidebarPanel.settings), "nav:settings")
                ).paddingXY(8, 6).width(Length.percent(100)).alignItems(AlignItems.Stretch)
            ).width(248).height(Length.percent(100)).clipContent(true).alignItems(AlignItems.Stretch),
            SurfaceRole.sidebar
        );
    }

    private Widget buildOutlineDrawer() @trusted
    {
        Widget[] rows = [Label("Outline", LabelStyle.headline)];
        if (!lastCompile.outline.length)
            rows ~= Label("No headings yet.", LabelStyle.tertiary);
        foreach (ref item; lastCompile.outline)
        {
            auto prefix = item.level <= 1 ? "H1" : ("H" ~ to!string(item.level));
            auto title = item.title.length > 26 ? item.title[0 .. 25] ~ "…" : item.title;
            rows ~= hintSurface(
                HStack(
                    Badge(prefix, BadgeVariant.outline),
                    Label(title, LabelStyle.caption).flexGrow(1)
                ).spacing(6).paddingXY(6, 4).width(Length.percent(100)).alignItems(AlignItems.Center)
                    .focusable().cursor(CursorShape.Pointer)
                    .onClick(makeOutlineJump(this, item.line)),
                SurfaceRole.listRow, false, 4
            );
        }
        return ScrollView(VStack(rows).spacing(4).padding(10).width(Length.percent(100)).alignItems(AlignItems.Stretch))
            .width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Start);
    }

    private Widget buildDiagnosticsDrawer() @trusted
    {
        Widget[] rows = [Label("Diagnostics", LabelStyle.headline)];
        if (!lastCompile.diagnostics.length)
            rows ~= Label("No errors or warnings.", LabelStyle.tertiary);
        foreach (ref d; lastCompile.diagnostics)
        {
            auto msg = d.message.length > 60 ? d.message[0 .. 59] ~ "…" : d.message;
            rows ~= Card(
                HStack(
                    Badge(d.severity, d.severity == "error" ? BadgeVariant.accent : BadgeVariant.outline),
                    Label("L" ~ to!string(d.line), LabelStyle.tertiary)
                ).spacing(6),
                Label(msg, LabelStyle.caption)
            );
        }
        return ScrollView(VStack(rows).spacing(6).padding(10).width(Length.percent(100)).alignItems(AlignItems.Stretch))
            .width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Start);
    }

    private Widget buildCenterWorkspace() @trusted
    {
        Widget lensBar;
        if (lensOpen)
        {
            lensBar = hintSurface(
                HStack(
                    Badge("Lens", BadgeVariant.accent),
                    SearchField(lensText, "Edit or paste LaTeX…").width(320).flexGrow(1),
                    StyledButton("Apply", ButtonVariant.accent, () @trusted { applyLensEdit(false); }),
                    StyledButton("→Typst", ButtonVariant.bordered, () @trusted { applyLensEdit(true); }),
                    StyledButton("×", ButtonVariant.plain, () @trusted { lensOpen = false; app.requestRebuild(); })
                ).spacing(6).paddingXY(10, 6).alignItems(AlignItems.Center).width(Length.percent(100)).clipContent(true),
                SurfaceRole.toolbar
            );
        }

        auto pageView = PageCanvasWidget(
            pageCache, lastCompile.pages, currentPage, settings.twoPageSpread,
            settings.userZoom, isDark, activeHit,
            (size_t pIdx, double xPt, double yPt) @safe { openLensAt(pIdx, xPt, yPt); }
        );
        auto srcView = TypstSourceWidget(buffer, isDark, 13.5f * settings.userZoom, scrollLine, caretOffset);

        Widget mainPane;
        final switch (mode)
        {
        case StudioMode.page:
            mainPane = pageView;
            break;
        case StudioMode.source:
            mainPane = srcView;
            break;
        case StudioMode.split:
            mainPane = settings.previewOnLeft
                ? HStack(pageView, Separator(true), srcView).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch)
                : HStack(srcView, Separator(true), pageView).flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Stretch);
            break;
        }

        Widget[] stack = lensBar.id.valid ? [lensBar, Separator(), mainPane] : [mainPane];
        return VStack(stack).spacing(0).flexGrow(1).height(Length.percent(100)).clipContent(true).alignItems(AlignItems.Stretch);
    }

    private Widget buildStatusBar() @trusted
    {
        auto lc = buffer.lineColAt(caretOffset);
        return hintSurface(
            HStack(
                Label(format("Page %d/%d", lastCompile.pageCount ? currentPage + 1 : 0, lastCompile.pageCount), LabelStyle.tertiary),
                StyledButton("◀", ButtonVariant.plain, () @trusted {
                    if (currentPage > 0) { currentPage--; app.requestRebuild(); }
                }),
                StyledButton("▶", ButtonVariant.plain, () @trusted {
                    if (currentPage + 1 < lastCompile.pageCount) { currentPage++; app.requestRebuild(); }
                }),
                Label(format("Ln %d, Col %d", lc.line + 1, lc.column + 1), LabelStyle.tertiary),
                Label("·  " ~ statusMessage, LabelStyle.tertiary),
                Spacer(),
                StyledButton(format("%.0f%%", settings.userZoom * 100f), ButtonVariant.plain, () @trusted { setZoom(1.0f); }),
                Label("v" ~ folioVersion, LabelStyle.tertiary)
            ).spacing(8).paddingXY(12, 2).height(34f).clipContent(true).alignItems(AlignItems.Center).width(Length.percent(100)),
            SurfaceRole.toolbar
        );
    }
}
