/// Persistent settings & UniConfig handoff for Folio.
module folio.settings;

import std.algorithm : clamp;
import std.file : exists, mkdirRecurse, readText, write;
import std.json;
import std.path : buildPath, dirName;
import std.process : Config, environment, execute, spawnProcess;
import std.string : splitLines, strip;

enum string folioVersion = strip(import("VERSION"));

struct FolioSettings
{
    bool darkMode = true;
    float userZoom = 1.0f;
    float previewPpi = 120.0f;
    bool twoPageSpread = false;
    bool previewOnLeft = false;
    string fontFace = "Cascadia Mono";
    string externalGitClientCmd = "";
    string externalGitClientName = "RepoLab / Git Client";
    string vfsExposeMode = "none"; /// none | auto | projfs | winfsp | fuse3
    bool autoCheckUpdates = true;
    bool showWhatsNewAfterUpdate = true;
    string lastSeenChangelogVersion;
}

string folioDataDir() @trusted
{
    version (Windows)
    {
        auto la = environment.get("LOCALAPPDATA", "");
        if (!la.length)
            la = buildPath(environment.get("USERPROFILE", "."), "AppData", "Local");
        return buildPath(la, "DesktopTooling", "Folio");
    }
    else
    {
        auto xdg = environment.get("XDG_CONFIG_HOME", "");
        if (xdg.length) return buildPath(xdg, "folio");
        return buildPath(environment.get("HOME", "."), ".config", "folio");
    }
}

string folioSettingsPath() @trusted
{
    return buildPath(folioDataDir(), "settings.json");
}

FolioSettings loadFolioSettings(out bool isUpgrade) @trusted
{
    isUpgrade = false;
    FolioSettings s;
    const p = folioSettingsPath();
    if (!exists(p))
    {
        s.lastSeenChangelogVersion = folioVersion;
        saveFolioSettings(s);
        return s;
    }
    try
    {
        auto j = parseJSON(readText(p));
        if (j.type == JSONType.object)
        {
            if (auto v = "darkMode" in j) s.darkMode = v.boolean;
            if (auto v = "userZoom" in j) s.userZoom = clamp(v.type == JSONType.float_ ? cast(float) v.floating : cast(float) v.integer, 0.7f, 2.5f);
            if (auto v = "previewPpi" in j) s.previewPpi = clamp(v.type == JSONType.float_ ? cast(float) v.floating : cast(float) v.integer, 72.0f, 240.0f);
            if (auto v = "twoPageSpread" in j) s.twoPageSpread = v.boolean;
            if (auto v = "previewOnLeft" in j) s.previewOnLeft = v.boolean;
            if (auto v = "fontFace" in j)
                if (v.str.strip.length) s.fontFace = v.str.strip;
            if (auto v = "externalGitClientCmd" in j) s.externalGitClientCmd = v.str;
            if (auto v = "externalGitClientName" in j)
                if (v.str.strip.length) s.externalGitClientName = v.str.strip;
            if (auto v = "vfsExposeMode" in j)
                if (v.str.strip.length) s.vfsExposeMode = v.str.strip;
            if (auto v = "autoCheckUpdates" in j) s.autoCheckUpdates = v.boolean;
            if (auto v = "showWhatsNewAfterUpdate" in j) s.showWhatsNewAfterUpdate = v.boolean;
            if (auto v = "lastSeenChangelogVersion" in j) s.lastSeenChangelogVersion = v.str;
        }
    }
    catch (Exception) {}
    if (!s.lastSeenChangelogVersion.length)
    {
        s.lastSeenChangelogVersion = folioVersion;
        saveFolioSettings(s);
    }
    else if (s.lastSeenChangelogVersion != folioVersion && s.showWhatsNewAfterUpdate)
    {
        isUpgrade = true;
        s.lastSeenChangelogVersion = folioVersion;
        saveFolioSettings(s);
    }
    return s;
}

void saveFolioSettings(const ref FolioSettings s) @trusted
{
    try
    {
        const p = folioSettingsPath();
        const d = dirName(p);
        if (!exists(d)) mkdirRecurse(d);
        JSONValue j = JSONValue([
            "darkMode": JSONValue(s.darkMode),
            "userZoom": JSONValue(cast(double) s.userZoom),
            "previewPpi": JSONValue(cast(double) s.previewPpi),
            "twoPageSpread": JSONValue(s.twoPageSpread),
            "previewOnLeft": JSONValue(s.previewOnLeft),
            "fontFace": JSONValue(s.fontFace),
            "externalGitClientCmd": JSONValue(s.externalGitClientCmd),
            "externalGitClientName": JSONValue(s.externalGitClientName),
            "vfsExposeMode": JSONValue(s.vfsExposeMode),
            "autoCheckUpdates": JSONValue(s.autoCheckUpdates),
            "showWhatsNewAfterUpdate": JSONValue(s.showWhatsNewAfterUpdate),
            "lastSeenChangelogVersion": JSONValue(s.lastSeenChangelogVersion),
        ]);
        write(p, j.toPrettyString());
    }
    catch (Exception) {}
}

bool openFolioSettingsInUniConfig() @trusted
{
    try
    {
        version (Windows)
            auto r = execute(["where", "uniconfig"], null, Config.suppressConsole);
        else
            auto r = execute(["which", "uniconfig"], null, Config.suppressConsole);
        if (r.status == 0)
        {
            foreach (line; r.output.splitLines)
            {
                auto cand = line.strip;
                if (cand.length && exists(cand))
                {
                    spawnProcess([cand, folioSettingsPath()], null, Config.suppressConsole | Config.detached);
                    return true;
                }
            }
        }
    }
    catch (Exception) {}
    return false;
}
