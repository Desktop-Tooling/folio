/// Standardized Folio Settings (`SettingsShell`), 3-card Updates & Diagnostics, and What's new.
module folio.settings_view;

import app_essentials;
import dew;
import dui;
import dui.icons_lucide;
import dui.settings_shell;
import dui.updates_diagnostics;
import folio.changelog_data;
import folio.settings;
import std.format : format;

static immutable SettingsCategorySpec[] folioSettingsCategories = [
    SettingsCategorySpec("general", "General", "Document defaults and startup behavior", null, "Filter general settings…"),
    SettingsCategorySpec("appearance", "Appearance", "Theme mode, zoom, and layout spread", null, "Filter appearance…"),
    SettingsCategorySpec("versioning", "Versioning", "External Git client and virtual filesystem mount mode", null, "Filter versioning…"),
    SettingsCategorySpec("updates", "Updates & Diagnostics", "Updates, redacted debug info, and application logs", null, "Filter diagnostics…"),
    SettingsCategorySpec("whatsnew", "What's new", "Curated release highlights and links to full release notes", null, "Filter release notes…"),
];

private ClickHandler makeTargetClick(void delegate(string target) @safe cb, string target) @trusted
{
    return () @trusted { if (cb !is null) cb(target); };
}

private ClickHandler makeSimpleClick(void delegate() @safe cb) @trusted
{
    return () @trusted { if (cb !is null) cb(); };
}

private ClickHandler makeVfsModeClick(void delegate(string mode) @safe cb, string mode) @trusted
{
    return () @trusted { if (cb !is null) cb(mode); };
}

Widget buildFolioWhatsNewView(void delegate(string target) @safe onOpenSetting, void delegate(string url) @safe onOpenUrl) @trusted
{
    const rel = folioChangelogReleases[0];
    Widget[] cards;
    cards ~= Card(
        HStack(
            VectorIcon(lucideSparkles(), 18),
            Label("Folio " ~ rel.version_, LabelStyle.caption),
            Spacer()
        ).spacing(6).alignItems(AlignItems.Center),
        Label("What's new in " ~ rel.version_, LabelStyle.title2).wrap(true).width(Length.percent(100)),
        Label(rel.summary, LabelStyle.secondary).wrap(true).width(Length.percent(100))
    );
    foreach (ref item; rel.items)
    {
        Widget[] body = [
            Label(item.title, LabelStyle.headline).wrap(true).width(Length.percent(100)),
            Label(item.body, LabelStyle.secondary).wrap(true).width(Length.percent(100))
        ];
        if (item.settingTarget.length && item.actionLabel.length)
        {
            body ~= StyledButton(item.actionLabel, ButtonVariant.bordered, makeTargetClick(onOpenSetting, item.settingTarget));
        }
        cards ~= Card(body);
    }
    cards ~= StyledButton("Read the full release notes on " ~ rel.fullNotesHost, ButtonVariant.plain,
        makeSimpleClick(() @trusted { if (onOpenUrl !is null) onOpenUrl(rel.fullNotesUrl); }));
    return VStack(cards).spacing(10).width(Length.percent(100)).alignItems(AlignItems.Stretch);
}

Widget buildFolioSettingsCategoryBody(
    string catId,
    ref FolioSettings settings,
    AppEssentials essentials,
    ref State!bool autoCheckState,
    ref State!bool verboseLogState,
    void delegate() @safe onSave,
    void delegate(float z) @safe onSetZoom,
    void delegate() @safe onToggleTheme,
    void delegate(string mode) @safe onSetVfsMode,
    void delegate(string target) @safe onOpenSetting,
    void delegate(string url) @safe onOpenUrl,
) @trusted
{
    switch (catId)
    {
    case "general":
        return VStack(
            Card(
                Label("Editing & Startup", LabelStyle.title3),
                CheckBox("Two-page spread in Page mode by default", settings.twoPageSpread).onClick(makeSimpleClick(() @trusted {
                    settings.twoPageSpread = !settings.twoPageSpread;
                    onSave();
                })),
                CheckBox("Preview pane on left side in Split mode", settings.previewOnLeft).onClick(makeSimpleClick(() @trusted {
                    settings.previewOnLeft = !settings.previewOnLeft;
                    onSave();
                })),
                CheckBox("Show What's new after an update", settings.showWhatsNewAfterUpdate).onClick(makeSimpleClick(() @trusted {
                    settings.showWhatsNewAfterUpdate = !settings.showWhatsNewAfterUpdate;
                    onSave();
                }))
            )
        ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    case "appearance":
        return VStack(
            Card(
                Label("Theme & Zoom", LabelStyle.title3),
                HStack(
                    Label("Color mode:", LabelStyle.body),
                    StyledButton(settings.darkMode ? "Switch to Light" : "Switch to Dark", ButtonVariant.bordered, makeSimpleClick(onToggleTheme))
                ).spacing(10).alignItems(AlignItems.Center),
                HStack(
                    Label(format("UI + Document Zoom: %.0f%%", settings.userZoom * 100f), LabelStyle.body),
                    StyledButton("−", ButtonVariant.bordered, makeSimpleClick(() @trusted { onSetZoom(settings.userZoom - 0.1f); })),
                    StyledButton("100%", ButtonVariant.bordered, makeSimpleClick(() @trusted { onSetZoom(1.0f); })),
                    StyledButton("+", ButtonVariant.bordered, makeSimpleClick(() @trusted { onSetZoom(settings.userZoom + 0.1f); }))
                ).spacing(8).alignItems(AlignItems.Center)
            )
        ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    case "versioning":
        const(char)[][] vfsLabels = ["none", "auto", "projfs", "winfsp", "fuse3"];
        Widget[] vfsBtns;
        foreach (mode; vfsLabels)
        {
            const ms = mode.idup;
            vfsBtns ~= StyledButton(ms, settings.vfsExposeMode == ms ? ButtonVariant.accent : ButtonVariant.bordered,
                makeVfsModeClick(onSetVfsMode, ms));
        }
        return VStack(
            Card(
                Label("External VCS Handoff", LabelStyle.title3),
                Label("Folio uses a generic versioning interface backed by repodrive-vfsd so Git plumbing stays outside the editor.", LabelStyle.secondary),
                Label("Configured client: " ~ settings.externalGitClientName, LabelStyle.body),
                Label("Virtual FS mount expose backend:", LabelStyle.headline),
                ButtonWrap(vfsBtns, vfsLabels, 0f, 6f)
            )
        ).spacing(12).width(Length.percent(100)).alignItems(AlignItems.Stretch);

    case "whatsnew":
        return buildFolioWhatsNewView(onOpenSetting, onOpenUrl);

    case "updates":
    default:
        auto snap = essentials !is null ? essentials.snapshot() : UpdatesDiagnosticsSnapshot.init;
        UpdatesDiagnosticsModel m;
        m.appName = "Folio";
        m.currentVersion = snap.currentVersion.length ? snap.currentVersion : folioVersion;
        m.buildId = snap.buildId;
        m.installChannel = snap.installChannel.length ? snap.installChannel : "dev";
        m.updatePolicy = snap.updatePolicy.length ? snap.updatePolicy : "auto";
        m.updateStatus = snap.updateStatus;
        m.statusMessage = snap.statusMessage;
        m.latestVersion = snap.latestVersion;
        m.managedCommand = snap.managedCommand;
        m.releaseNotesUrl = snap.releaseNotesUrl;
        m.canApply = snap.canApply;
        m.busy = snap.busy;
        m.osVersion = snap.osVersion;
        m.toolkit = "D + dui / dew / tgc + typst-d";
        m.daemonStatus = snap.daemonStatus;
        m.configDir = snap.configDir;
        m.dataDir = snap.dataDir;
        m.executablePath = snap.executablePath;
        m.logFilePath = snap.logFilePath;
        m.logsDir = snap.logsDir;
        m.debugPreview = "Redacted diagnostics ready — use Copy debug info or Export debug dump.";

        UpdatesDiagnosticsActions acts;
        acts.onCheckForUpdates = () @trusted { if (essentials !is null) essentials.checkForUpdates(); };
        acts.onInstallUpdate = () @trusted { if (essentials !is null) essentials.installUpdate(); };
        acts.onOpenReleaseNotes = () @trusted { if (onOpenUrl !is null && snap.releaseNotesUrl.length) onOpenUrl(snap.releaseNotesUrl); };
        acts.onCopyDebugInfo = () @trusted { if (essentials !is null) essentials.copyDebugInfo(); };
        acts.onExportDebugDump = () @trusted { if (essentials !is null) essentials.exportDebugDumpFile(); };
        acts.onOpenLogFile = () @trusted { if (essentials !is null) essentials.openLogFile(); };
        acts.onOpenLogsFolder = () @trusted { if (essentials !is null) essentials.openLogsFolder(); };
        return UpdatesDiagnosticsSection(m, acts, autoCheckState, verboseLogState);
    }
}
