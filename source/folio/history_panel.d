/// Generic, VCS-agnostic version history panel backed strictly by `repodrive.versioning.IVersionProvider`.
/// Leaves Git plumbing out of the UI while offering revision preview, diff, checkpoint, restore,
/// optional ProjFS/WinFsp/FUSE mount toggle, and external Git client handoff.
module folio.history_panel;

import dew;
import dui;
import dui.theme_paint : hintSurface, SurfaceRole;
import repodrive.versioning;
import std.conv : to;

private ClickHandler makeRevClick(void delegate(string revId) @safe cb, string revId) @trusted
{
    return () @trusted { if (cb !is null) cb(revId); };
}

private ClickHandler makeSimpleClick(void delegate() @safe cb) @trusted
{
    return () @trusted { if (cb !is null) cb(); };
}

Widget HistoryPanelWidget(
    IVersionProvider provider,
    const(RevisionEntry)[] revisions,
    const(BranchEntry)[] branches,
    const(WorktreeEntry)[] worktrees,
    string selectedRevId,
    string statusNote,
    bool vfsMounted,
    void delegate(string revId) @safe onSelectRevision,
    void delegate() @safe onCreateCheckpoint,
    void delegate() @safe onRestoreSelected,
    void delegate() @safe onToggleVfsMount,
    void delegate() @safe onOpenExternalVcs,
) @trusted
{
    string kindBadge = provider !is null ? provider.providerKind() : "none";
    string extLabel = "Open Git client…";

    Widget[] topKids = [
        HStack(
            Label("History", LabelStyle.headline),
            Spacer(),
            Badge(kindBadge, BadgeVariant.outline)
        ).width(Length.percent(100)).alignItems(AlignItems.Center),
        HStack(
            StyledButton("Save", ButtonVariant.accent, makeSimpleClick(onCreateCheckpoint)),
            StyledButton(vfsMounted ? "Unmount" : "Mount", ButtonVariant.bordered, makeSimpleClick(onToggleVfsMount))
        ).spacing(6).width(Length.percent(100)).flexWrap(FlexWrap.Wrap),
        StyledButton(extLabel, ButtonVariant.plain, makeSimpleClick(onOpenExternalVcs))
    ];

    if (branches.length)
    {
        string brSummary = "";
        foreach (i, ref b; branches)
        {
            if (b.remote.length) continue;
            if (brSummary.length) brSummary ~= ", ";
            brSummary ~= b.current ? ("*" ~ b.name) : b.name;
            if (i >= 4) break;
        }
        if (brSummary.length)
            topKids ~= Label("Branches: " ~ brSummary, LabelStyle.tertiary);
    }
    if (worktrees.length > 1)
        topKids ~= Label("Worktrees: " ~ to!string(worktrees.length), LabelStyle.tertiary);

    if (selectedRevId.length)
    {
        topKids ~= StyledButton("Restore selected file", ButtonVariant.bordered, makeSimpleClick(onRestoreSelected));
    }
    if (statusNote.length)
        topKids ~= Label(statusNote, LabelStyle.tertiary);

    Widget[] revRows;
    if (!revisions.length)
    {
        revRows ~= Label("No saved revisions yet. Save a Checkpoint to start tracking history.", LabelStyle.tertiary).wrap(true).width(Length.percent(100));
    }
    else
    {
        foreach (ref rv; revisions)
        {
            const sel = (rv.id == selectedRevId);
            auto shortTitle = rv.label.length > 34 ? rv.label[0 .. 33] ~ "…" : rv.label;
            revRows ~= hintSurface(
                VStack(
                    HStack(
                        Badge(rv.shortId, sel ? BadgeVariant.accent : BadgeVariant.outline),
                        Label(rv.author, LabelStyle.tertiary).flexGrow(1)
                    ).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Center),
                    Label(shortTitle, LabelStyle.caption)
                ).spacing(2).paddingXY(8, 6).width(Length.percent(100)).alignItems(AlignItems.Stretch)
                    .focusable().cursor(CursorShape.Pointer)
                    .onClick(makeRevClick(onSelectRevision, rv.id)),
                sel ? SurfaceRole.card : SurfaceRole.listRow, sel, 5
            );
        }
    }

    return VStack(
        VStack(topKids).spacing(6).width(Length.percent(100)).alignItems(AlignItems.Stretch),
        Separator(),
        ScrollView(VStack(revRows).spacing(4).width(Length.percent(100)).alignItems(AlignItems.Stretch))
            .flexGrow(1).width(Length.percent(100)).alignItems(AlignItems.Start)
    ).spacing(8).padding(10).width(Length.percent(100)).height(Length.percent(100)).alignItems(AlignItems.Stretch);
}
