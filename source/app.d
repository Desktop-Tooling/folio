/// Entry point for Folio Visual Typst Studio (`Desktop-Tooling/folio`).
module app;

import dew;
import dew.inspect : auditLayout;
import dui;
import folio.settings;
import folio.state;
import prohelp.config : InterceptConfig;
import prohelp.intercept : intercept;
import std.conv : to;
import std.file : exists, write;
import std.stdio : stderr, stdout, writeln;
import std.string : strip;
import tgc.gcobj;
import typst;

version (FolioWindowed)
    version (Windows)
        import folio.win32_host;

enum string embeddedHelpKdl = import("help.kdl");

int main(string[] args)
{
    bool showVersion;
    bool selfTest;
    bool headless;
    string fileArg;

    foreach (i; 1 .. args.length)
    {
        auto a = args[i];
        if (a == "--version" || a == "-V") showVersion = true;
        else if (a == "--self-test") selfTest = true;
        else if (a == "--headless") headless = true;
        else if (a == "?" || a == "help" || a == "-h" || a == "-help" || a == "--help")
        {
            auto cfg = InterceptConfig.fromContent(embeddedHelpKdl).withVersion(folioVersion);
            if (intercept([args[0], a], cfg))
                return 0;
            writeln("Folio ", folioVersion);
            return 0;
        }
        else if (a == "export" && i + 2 < args.length)
        {
            auto inPath = args[i + 1];
            auto outPath = args[i + 2];
            auto sess = new TypstSession();
            if (exists(inPath))
            {
                import std.path : baseName, dirName;
                import std.file : readText;
                sess.setRootDir(dirName(inPath));
                sess.setSource(baseName(inPath), readText(inPath));
                auto rep = sess.compile(baseName(inPath));
                if (!rep.ok)
                {
                    stderr.writeln("Compile failed: ", rep.diagnostics.length ? rep.diagnostics[0].message : "unknown error");
                    return 1;
                }
                string err;
                auto pdf = sess.exportPdf(err);
                if (pdf is null)
                {
                    stderr.writeln("PDF export failed: ", err);
                    return 1;
                }
                write(outPath, pdf);
                writeln("Exported ", pdf.length, " bytes to ", outPath);
                return 0;
            }
            stderr.writeln("Input file not found: ", inPath);
            return 1;
        }
        else if (a == "open" && i + 1 < args.length)
        {
            fileArg = args[i + 1];
            break;
        }
        else if (!a.length || a[0] != '-')
        {
            fileArg = a;
        }
    }

    if (showVersion)
    {
        writeln(folioVersion);
        return 0;
    }
    if (selfTest)
        return runSelfTest();
    if (headless)
        return runHeadlessSmoke();

    auto st = new FolioState();
    if (fileArg.length && exists(fileArg))
        st.openDocument(fileArg);

    version (FolioWindowed)
    {
        version (Windows)
        {
            auto host = new FolioWin32Host(st);
            return host.run(args);
        }
        else
            return runHeadlessSmoke();
    }
    else
        return runHeadlessSmoke();
}

private int runHeadlessSmoke() @trusted
{
    auto st = new FolioState();
    st.app.init((ref UiBuilder ui) @trusted => st.buildRoot(ui));
    st.app.theme.reset(ThemeMode.dark);
    st.app.dew.resize(1280, 820);
    st.app.rebuild();
    layoutTree(st.app.dew.ui.store, st.app.dew.root, 1280, 820);
    st.app.frame(0);
    writeln("Folio headless OK (", st.app.dew.ui.store.length, " nodes, pages=", st.lastCompile.pageCount, ")");
    return 0;
}

private int runSelfTest() @trusted
{
    auto st = new FolioState();
    st.app.init((ref UiBuilder ui) @trusted => st.buildRoot(ui));
    st.app.dew.resize(1280, 820);

    int issuesTotal;
    void check(string label)
    {
        st.app.rebuild();
        layoutTree(st.app.dew.ui.store, st.app.dew.root, 1280, 820);
        st.app.frame(0);
        auto iss = auditLayout(st.app.dew.ui.store, st.app.dew.root, st.app.dew.list);
        if (iss.length)
        {
            writeln("ISSUE (", iss.length, ") on ", label);
            foreach (ref x; iss)
                writeln("  [", x.kind, "] ", x.detail, " text=", x.text);
            issuesTotal += cast(int) iss.length;
        }
        else
            writeln("ok    ", label, " (", st.app.dew.ui.store.length, " nodes)");
        stdout.flush();
    }

    assert(st.lastCompile.ok && st.lastCompile.pageCount >= 1);
    check("Page mode + Outline");

    st.lensOpen = true;
    st.lensText = "Updated Heading";
    check("Page mode + Floating Source Lens");
    st.lensOpen = false;

    st.setMode(StudioMode.split);
    check("Split mode");

    st.settings.previewOnLeft = true;
    check("Split mode (flipped L|R)");

    st.setMode(StudioMode.source);
    check("Source mode");

    st.setMode(StudioMode.page);
    st.setPanel(SidebarPanel.symbols);
    check("Symbols panel (codex)");

    st.setPanel(SidebarPanel.history);
    check("History panel (IVersionProvider)");

    st.setPanel(SidebarPanel.diagnostics);
    check("Diagnostics panel");

    st.setPanel(SidebarPanel.settings);
    foreach (cat; ["general", "appearance", "versioning", "updates", "whatsnew"])
    {
        st.settingsShell.selectCategory(cat);
        check("Settings -> " ~ cat);
    }

    writeln(issuesTotal ? "SELF-TEST FAILED: " : "SELF-TEST PASSED: ", issuesTotal, " layout issue(s)");
    return issuesTotal ? 1 : 0;
}
