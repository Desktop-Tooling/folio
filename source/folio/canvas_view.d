/// Cached RGBA8 page canvas + direct on-page click hit-testing + floating Source Lens.
module folio.canvas_view;

import dew;
import dui;
import dui.theme_paint : hintCustomPaint, hintSurface, SurfaceRole;
import std.algorithm : clamp, max, min;
import std.format : format;
import typst.types : HitTestResult, PageMetrics, RgbaImage;

struct CachedPageTile
{
    size_t pageIndex;
    ulong docVersion;
    float ppi = 0f;
    RgbaImage img;
}

/// Interactive Typst page canvas painted via `dew`'s `DisplayList.imageBlit`.
/// Unchanged pages stay cached as RGBA8 textures so cursor blinks/hovers never re-rasterize.
Widget PageCanvasWidget(
    CachedPageTile[] pages,
    const(PageMetrics)[] metrics,
    size_t currentPage,
    bool twoPageSpread,
    float zoom,
    bool dark,
    HitTestResult activeHit,
    void delegate(size_t pageIdx, double xPt, double yPt) @safe onPageClick = null,
) @trusted
{
    auto w = Container()
        .flexGrow(1)
        .clipContent(true)
        .focusable(true)
        .focusKey("folio:page-canvas")
        .cursor(CursorShape.IBeam);

    return hintCustomPaint(w, (ref DisplayList list, const ref ThemeTokens tokens,
        float x, float y, float bw, float bh) @trusted
    {
        if (bw <= 8f || bh <= 8f)
            return;
        list.clipPush(x, y, bw, bh);
        scope (exit) list.clipPop();

        // Desk backdrop behind paper sheets
        const deskBg = dark ? ColorRgba.rgb(18, 22, 31) : ColorRgba.rgb(226, 232, 240);
        list.fillRect(x, y, bw, bh, deskBg);

        if (!pages.length)
        {
            const msgCol = dark ? ColorRgba.rgb(148, 163, 184) : ColorRgba.rgb(71, 85, 105);
            list.textRun(x + 28f, y + 36f, 14f, false, "No compiled pages yet — edit markup or check Diagnostics.", msgCol, "");
            return;
        }

        const pad = 28f;
        const gap = 22f;
        size_t showCount = (twoPageSpread && currentPage + 1 < pages.length) ? 2 : 1;
        const availW = max(120f, bw - pad * 2f - (showCount == 2 ? gap : 0f));
        const maxTileW = availW / cast(float) showCount;

        // Compute scaled sheet rects centered horizontally
        float totalRowW = 0f;
        float[] sheetW;
        float[] sheetH;
        sheetW.length = showCount;
        sheetH.length = showCount;

        foreach (slot; 0 .. showCount)
        {
            const pIdx = currentPage + slot;
            const pm = pIdx < metrics.length ? metrics[pIdx] : PageMetrics.init;
            const aspect = pm.heightPt > 1.0 ? cast(float)(pm.heightPt / pm.widthPt) : 1.414f;
            float baseW = cast(float)(pm.widthPt * 1.15 * zoom);
            if (baseW > maxTileW) baseW = maxTileW;
            if (baseW < 180f) baseW = min(180f, maxTileW);
            sheetW[slot] = baseW;
            sheetH[slot] = baseW * aspect;
            totalRowW += baseW + (slot > 0 ? gap : 0f);
        }

        float curX = x + max(pad, (bw - totalRowW) * 0.5f);
        const curY = y + pad;

        foreach (slot; 0 .. showCount)
        {
            const pIdx = currentPage + slot;
            const sw = sheetW[slot];
            const sh = sheetH[slot];

            // Subtle crisp border/shadow frame (no heavy blur filter)
            list.fillRect(curX + 3f, curY + 4f, sw, sh, ColorRgba.rgba(0, 0, 0, dark ? 95 : 42));
            list.fillRect(curX, curY, sw, sh, ColorRgba.rgb(255, 255, 255));

            if (pIdx < pages.length && pages[pIdx].img.width > 0 && pages[pIdx].img.pixels.length >= pages[pIdx].img.width * pages[pIdx].img.height * 4)
            {
                list.imageBlit(curX, curY, sw, sh,
                    pages[pIdx].img.width, pages[pIdx].img.height,
                    pages[pIdx].img.pixels, 1.0f, ImageFit.stretch);
            }

            // Highlight active clicked span box in teal-cyan (editable) or amber (locked/auto)
            if (activeHit.matched && pIdx == currentPage)
            {
                const pm = pIdx < metrics.length ? metrics[pIdx] : PageMetrics.init;
                if (pm.widthPt > 1.0 && pm.heightPt > 1.0)
                {
                    const sx = sw / cast(float) pm.widthPt;
                    const sy = sh / cast(float) pm.heightPt;
                    const hx = curX + cast(float) activeHit.bboxPt[0] * sx;
                    const hy = curY + cast(float) activeHit.bboxPt[1] * sy;
                    const hw = max(8f, cast(float)(activeHit.bboxPt[2] - activeHit.bboxPt[0]) * sx);
                    const hh = max(10f, cast(float)(activeHit.bboxPt[3] - activeHit.bboxPt[1]) * sy);
                    const ring = activeHit.editable
                        ? ColorRgba.rgba(20, 184, 166, 210)
                        : ColorRgba.rgba(245, 158, 11, 210);
                    const wash = activeHit.editable
                        ? ColorRgba.rgba(20, 184, 166, 36)
                        : ColorRgba.rgba(245, 158, 11, 36);
                    list.fillRect(hx - 2f, hy - 2f, hw + 4f, hh + 4f, wash);
                    list.strokeRect(hx - 2f, hy - 2f, hw + 4f, hh + 4f, ring, 1.5f);
                }
            }

            list.strokeRect(curX, curY, sw, sh, dark ? ColorRgba.rgb(44, 54, 72) : ColorRgba.rgb(180, 192, 208), 1f);
            curX += sw + gap;
        }
    });
}
