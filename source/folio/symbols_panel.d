/// Searchable official Typst math & Greek symbol palette sourced from `codex::SYM`.
module folio.symbols_panel;

import dew;
import dui;
import dui.theme_paint : hintSurface, SurfaceRole;
import std.algorithm : min;
import std.string : indexOf, strip, toLower;
import typst.types : SymbolEntry;

private ClickHandler makeCatClick(void delegate(string) @safe onCat, string cat) @trusted
{
    return () @trusted { if (onCat !is null) onCat(cat); };
}

private ClickHandler makeInsertClick(void delegate(string) @safe onInsert, string text) @trusted
{
    return () @trusted { if (onInsert !is null) onInsert(text); };
}

Widget SymbolsPanelWidget(
    const(SymbolEntry)[] allSymbols,
    ref State!string searchQuery,
    string activeCategory,
    void delegate(string cat) @safe onCategoryChanged,
    void delegate(string insertText) @safe onInsertSymbol,
) @trusted
{
    static immutable string[] cats = ["all", "greek", "operators", "relations", "arrows", "logic"];
    const(char)[][] catLabels = ["All", "Greek", "Ops", "Rel", "Arrows", "Logic"];
    Widget[] catBtns;
    foreach (i, c; cats)
    {
        catBtns ~= StyledButton(
            catLabels[i].idup,
            activeCategory == c ? ButtonVariant.accent : ButtonVariant.plain,
            makeCatClick(onCategoryChanged, c),
        );
    }

    auto q = searchQuery.value.strip.toLower;
    SymbolEntry[] filtered;
    foreach (ref s; allSymbols)
    {
        if (activeCategory != "all" && s.category != activeCategory)
            continue;
        if (q.length)
        {
            bool hit = s.name.toLower.indexOf(q) >= 0
                || s.utf8 == q
                || (s.shorthand.length && s.shorthand.toLower.indexOf(q) >= 0);
            if (!hit) continue;
        }
        filtered ~= s;
        if (filtered.length >= 90)
            break;
    }

    Widget[] rows;
    if (!filtered.length)
    {
        rows ~= Label("No matching symbols.", LabelStyle.tertiary);
    }
    else
    {
        foreach (ref sym; filtered)
        {
            const insertVal = sym.name;
            const labelTxt = sym.utf8 ~ "  " ~ sym.name ~ (sym.shorthand.length ? ("  (" ~ sym.shorthand ~ ")") : "");
            rows ~= hintSurface(
                HStack(
                    Label(labelTxt, LabelStyle.caption).flexGrow(1)
                ).paddingXY(8, 5).width(Length.percent(100)).alignItems(AlignItems.Center)
                    .focusable().cursor(CursorShape.Pointer)
                    .onClick(makeInsertClick(onInsertSymbol, insertVal)),
                SurfaceRole.listRow, false, 4
            );
        }
    }

    return VStack(
        Label("Math Symbols", LabelStyle.headline),
        SearchField(searchQuery, "Search alpha, arrow…").width(Length.percent(100)),
        ButtonWrap(catBtns, catLabels, 228f, 4f),
        ScrollView(VStack(rows).spacing(3).width(Length.percent(100)).alignItems(AlignItems.Stretch))
            .minHeight(0).flexGrow(1).width(Length.percent(100)).clipContent(true).alignItems(AlignItems.Start)
    ).spacing(6).padding(8).width(Length.percent(100)).flexGrow(1).minHeight(0).clipContent(true).alignItems(AlignItems.Stretch);
}
