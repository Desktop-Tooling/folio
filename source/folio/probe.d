/// Compile-time testable UI probe bridge (`protorpc` + `DewTestProbe` / `UiTestProbe`).
module folio.probe;

import folio.settings : folioVersion;
import protorpc;

@probeAnchor("mode.page")
@probeAnchor("mode.split")
@probeAnchor("mode.source")
@probeAnchor("nav.outline")
@probeAnchor("nav.symbols")
@probeAnchor("nav.history")
@probeAnchor("nav.diagnostics")
@probeAnchor("nav.settings")
struct FolioProbeBridge
{
    mixin AssertTestableUi!FolioProbeBridge;

    string activeMode = "page";
    string activePanel = "outline";
    size_t pageCount = 1;
    ulong frameSeq = 0;

    UiSnapshot probeSnapshot() @safe
    {
        UiSnapshot snap;
        snap.appTitle = "Folio";
        snap.appVersion = folioVersion;
        snap.root.kind = "window";
        snap.root.text = activeMode ~ ":" ~ activePanel;
        snap.frameSeq = frameSeq;
        return snap;
    }

    UiCommandResult probeDispatch(const UiCommand cmd) @safe
    {
        UiCommandResult r;
        frameSeq++;
        r.frameSeq = frameSeq;
        switch (cmd.kind)
        {
        case UiCommandKind.navigate:
            if (cmd.anchorId == "mode.page" || cmd.anchorId == "mode.split" || cmd.anchorId == "mode.source")
            {
                activeMode = cmd.anchorId[5 .. $];
                r.accepted = true;
                r.message = "mode=" ~ activeMode;
                return r;
            }
            if (cmd.anchorId.length > 4 && cmd.anchorId[0 .. 4] == "nav.")
            {
                activePanel = cmd.anchorId[4 .. $];
                r.accepted = true;
                r.message = "panel=" ~ activePanel;
                return r;
            }
            r.accepted = false;
            r.message = "unknown anchor: " ~ cmd.anchorId;
            return r;
        case UiCommandKind.clickAnchor:
            activePanel = cmd.anchorId;
            r.accepted = true;
            r.message = "clicked=" ~ cmd.anchorId;
            return r;
        case UiCommandKind.requestFrame:
            r.accepted = true;
            r.message = "frame";
            return r;
        default:
            r.accepted = false;
            r.message = "unsupported command kind";
            return r;
        }
    }
}

unittest
{
    FolioProbeBridge b;
    auto snap = b.probeSnapshot();
    assert(snap.appTitle == "Folio");
    UiCommand cmd;
    cmd.kind = UiCommandKind.navigate;
    cmd.anchorId = "mode.split";
    auto res = b.probeDispatch(cmd);
    assert(res.accepted && b.activeMode == "split");
}
