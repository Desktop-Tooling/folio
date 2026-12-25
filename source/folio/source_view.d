/// Virtualized Typst syntax-highlighted code editor viewport (`typst.lexer` + `PieceTable`).
module folio.source_view;

import dew;
import dui;
import dui.theme_paint : hintCustomPaint;
import folio.buffer;
import std.algorithm : max, min;
import std.conv : to;
import std.format : format;
import typst.lexer;

struct TypstSyntaxColors
{
    ColorRgba bg;
    ColorRgba gutterBg;
    ColorRgba gutterFg;
    ColorRgba activeLine;
    ColorRgba caret;
    ColorRgba plain;
    ColorRgba heading;
    ColorRgba keyword;
    ColorRgba funcCall;
    ColorRgba math;
    ColorRgba str;
    ColorRgba comment;
    ColorRgba label;
    ColorRgba ref_;
    ColorRgba number;
    ColorRgba punctuation;
}

TypstSyntaxColors typstPalette(bool dark) @safe @nogc pure nothrow
{
    TypstSyntaxColors p;
    if (dark)
    {
        p.bg = ColorRgba.rgb(17, 22, 34);
        p.gutterBg = ColorRgba.rgb(13, 17, 27);
        p.gutterFg = ColorRgba.rgb(100, 116, 139);
        p.activeLine = ColorRgba.rgba(20, 184, 166, 22);
        p.caret = ColorRgba.rgb(20, 184, 166);
        p.plain = ColorRgba.rgb(226, 232, 240);
        p.heading = ColorRgba.rgb(56, 189, 248);
        p.keyword = ColorRgba.rgb(192, 132, 252);
        p.funcCall = ColorRgba.rgb(96, 165, 250);
        p.math = ColorRgba.rgb(45, 212, 191);
        p.str = ColorRgba.rgb(52, 211, 153);
        p.comment = ColorRgba.rgb(100, 116, 139);
        p.label = ColorRgba.rgb(251, 191, 36);
        p.ref_ = ColorRgba.rgb(244, 114, 182);
        p.number = ColorRgba.rgb(251, 146, 60);
        p.punctuation = ColorRgba.rgb(148, 163, 184);
    }
    else
    {
        p.bg = ColorRgba.rgb(250, 251, 253);
        p.gutterBg = ColorRgba.rgb(241, 245, 249);
        p.gutterFg = ColorRgba.rgb(100, 116, 139);
        p.activeLine = ColorRgba.rgba(20, 184, 166, 18);
        p.caret = ColorRgba.rgb(13, 148, 136);
        p.plain = ColorRgba.rgb(24, 30, 44);
        p.heading = ColorRgba.rgb(2, 132, 199);
        p.keyword = ColorRgba.rgb(124, 58, 237);
        p.funcCall = ColorRgba.rgb(37, 99, 235);
        p.math = ColorRgba.rgb(13, 148, 136);
        p.str = ColorRgba.rgb(5, 150, 105);
        p.comment = ColorRgba.rgb(115, 128, 148);
        p.label = ColorRgba.rgb(180, 83, 9);
        p.ref_ = ColorRgba.rgb(190, 24, 93);
        p.number = ColorRgba.rgb(194, 65, 12);
        p.punctuation = ColorRgba.rgb(71, 85, 105);
    }
    return p;
}

ColorRgba tokenTint(const ref TypstSyntaxColors p, TypstTokenKind k) @safe @nogc pure nothrow
{
    final switch (k)
    {
    case TypstTokenKind.plain: return p.plain;
    case TypstTokenKind.heading: return p.heading;
    case TypstTokenKind.keyword: return p.keyword;
    case TypstTokenKind.funcCall: return p.funcCall;
    case TypstTokenKind.math: return p.math;
    case TypstTokenKind.str: return p.str;
    case TypstTokenKind.comment: return p.comment;
    case TypstTokenKind.label: return p.label;
    case TypstTokenKind.ref_: return p.ref_;
    case TypstTokenKind.emphasis: return p.heading;
    case TypstTokenKind.number: return p.number;
    case TypstTokenKind.punctuation: return p.punctuation;
    }
}

Widget TypstSourceWidget(
    FolioBuffer buf,
    bool dark,
    float fontSize,
    size_t scrollLine,
    size_t caretOffset,
) @trusted
{
    const pal = typstPalette(dark);
    const totalLines = max(cast(size_t) 1, buf.lineCount());
    const digits = max(cast(size_t) 3, to!string(totalLines).length);
    const charW = max(6.5f, fontSize * 0.59f);
    const lineH = fontSize * 1.54f;
    const gutterW = cast(float)(digits * charW + 22f);

    auto w = Container()
        .flexGrow(1)
        .clipContent(true)
        .focusable(true)
        .focusKey("folio:source-editor")
        .cursor(CursorShape.IBeam);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @trusted
    {
        if (bw <= 4f || bh <= 4f) return;
        list.clipPush(x, y, bw, bh);
        scope (exit) list.clipPop();

        list.fillRect(x, y, bw, bh, pal.bg);
        list.fillRect(x, y, gutterW, bh, pal.gutterBg);
        list.line(x + gutterW, y, x + gutterW, y + bh, 1f, dark ? ColorRgba.rgb(36, 44, 62) : ColorRgba.rgb(218, 224, 234));

        const textX = x + gutterW + 12f;
        const visibleRows = cast(size_t) max(1, cast(int)(bh / lineH) + 1);
        const caretLC = buf.lineColAt(caretOffset);
        const firstLine = min(scrollLine, totalLines - 1);

        // Pre-warm lexer state across preceding lines (bounded scan for smoothness)
        TypstLexState lexState = TypstLexState.normal;
        const warmStart = firstLine > 64 ? firstLine - 64 : 0;
        foreach (idx; warmStart .. firstLine)
            tokenizeTypstLine(buf.lineText(idx), lexState, lexState);

        float py = y + 6f;
        foreach (row; 0 .. visibleRows)
        {
            const ln = firstLine + row;
            if (ln >= totalLines) break;
            if (ln == caretLC.line)
                list.fillRect(x + gutterW + 1f, py, bw - gutterW - 1f, lineH, pal.activeLine);
            list.textRun(x + 8f, py + fontSize * 0.92f, fontSize * 0.9f, false, format("%*d", digits, ln + 1), pal.gutterFg, "");

            const lineStr = buf.lineText(ln);
            auto toks = tokenizeTypstLine(lineStr, lexState, lexState);
            float tx = textX;
            foreach (ref tk; toks)
            {
                const end = min(lineStr.length, cast(size_t)(tk.start + tk.length));
                if (tk.start >= lineStr.length || end <= tk.start) continue;
                const seg = lineStr[tk.start .. end];
                list.textRun(tx, py + fontSize * 0.92f, fontSize, false, seg, tokenTint(pal, tk.kind), "");
                tx += cast(float) seg.length * charW;
            }

            if (ln == caretLC.line)
            {
                const cx = textX + cast(float) caretLC.column * charW;
                list.fillRect(cx, py + 2f, 2f, lineH - 4f, pal.caret);
            }
            py += lineH;
        }
    });
}
