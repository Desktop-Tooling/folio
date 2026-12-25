/// Compact native Win32 ClearType DIB/GDI host for Folio.
/// Renders `dew.DisplayList` including unpremultiplied RGBA8 `ImageBlit` for live Typst pages,
/// sets `WM_SETICON` from resource 1, handles `WM_DPICHANGED`, `Ctrl+Wheel` zoom,
/// and signals DevCentr launch overlay readiness after the first painted frame.
module folio.win32_host;

version (Windows):

import core.sys.windows.windows;
import dew;
import dew.backend.font : setDefaultUiFontFamily;
import dew.raster;
import dui;
import folio.state;
import std.algorithm : clamp, max, min;
import std.file : exists, thisExePath;
import std.path : buildPath, dirName;
import std.string : startsWith;
import std.utf : toUTF16, toUTF16z;

private enum UINT WM_DPICHANGED_ = 0x02E0;
private enum DWORD FR_PRIVATE_ = 0x10;
private enum int CLEARTYPE_NATURAL_QUALITY_ = 6;
private enum UINT WM_SETICON_ = 0x0080;
private enum WPARAM ICON_SMALL_ = 0;
private enum WPARAM ICON_BIG_ = 1;

pragma(lib, "user32");
pragma(lib, "gdi32");
pragma(lib, "shell32");
pragma(lib, "advapi32");

extern (Windows) nothrow @nogc
{
    alias SetDpiCtxFn = BOOL function(HANDLE);
    alias GetDpiForWindowFn = UINT function(HWND);
    alias DwmSetAttrFn = HRESULT function(HWND, DWORD, const(void)*, DWORD);
    int AddFontResourceExW(LPCWSTR, DWORD, PVOID);
    BOOL SetProcessDPIAware();
}

private void enableDpi() @trusted nothrow
{
    auto u = GetModuleHandleW("user32.dll"w.ptr);
    if (u !is null)
    {
        auto fn = cast(SetDpiCtxFn) GetProcAddress(u, "SetProcessDpiAwarenessContext");
        if (fn !is null && fn(cast(HANDLE)-4)) return;
    }
    SetProcessDPIAware();
}

private void loadFonts() @trusted
{
    string exeDir;
    try exeDir = dirName(thisExePath()); catch (Exception) {}
    foreach (base; [buildPath(exeDir, "fonts"), exeDir, buildPath("assets", "fonts")])
    {
        foreach (fn; ["GoogleSans.ttf", "GoogleSans-Italic.ttf"])
        {
            auto p = buildPath(base, fn);
            if (exists(p))
                AddFontResourceExW(p.toUTF16z, FR_PRIVATE_, null);
        }
    }
    setDefaultUiFontFamily("Google Sans");
}

private void applyDwmDark(HWND hwnd, bool dark) @trusted nothrow
{
    auto dwm = LoadLibraryW("dwmapi.dll"w.ptr);
    if (dwm is null) return;
    auto fn = cast(DwmSetAttrFn) GetProcAddress(dwm, "DwmSetWindowAttribute");
    if (fn !is null)
    {
        int val = dark ? 1 : 0;
        fn(hwnd, 20, &val, int.sizeof); // DWMWA_USE_IMMERSIVE_DARK_MODE
    }
}

private void signalReadyIfRequested(string[] args) @trusted
{
    enum prefix = "--devcentr-ready-event=";
    foreach (a; args)
    {
        if (a.startsWith(prefix))
        {
            auto name = a[prefix.length .. $];
            auto h = OpenEventW(EVENT_MODIFY_STATE, FALSE, name.toUTF16z);
            if (h !is null)
            {
                SetEvent(h);
                CloseHandle(h);
            }
        }
    }
}

/// Fast GDI DIB renderer consuming `dew.DisplayList` with ClearType Natural text and RGBA8 ImageBlit.
final class FolioGdiBackend : RenderBackend
{
    HWND hwnd;
    HDC memDc;
    HBITMAP bmp;
    HGDIOBJ oldBmp;
    uint* bits;
    uint width, height;
    ColorRgba clearColor = ColorRgba.rgb(17, 22, 34);
    private RasterClip[32] clipStack;
    private size_t clipDepth;
    private RasterPath path;
    private HFONT[ulong] fontCache;

    override void resize(uint w, uint h) @trusted
    {
        if (w == 0 || h == 0) return;
        if (w == width && h == height && bmp !is null) return;
        releaseSurface();
        width = w;
        height = h;
        HDC scr = GetDC(hwnd);
        memDc = CreateCompatibleDC(scr);
        BITMAPINFO bmi;
        bmi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
        bmi.bmiHeader.biWidth = cast(int) w;
        bmi.bmiHeader.biHeight = -cast(int) h; // top-down
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        void* raw = null;
        bmp = CreateDIBSection(memDc, &bmi, DIB_RGB_COLORS, &raw, null, 0);
        bits = cast(uint*) raw;
        oldBmp = SelectObject(memDc, bmp);
        ReleaseDC(hwnd, scr);
    }

    void releaseSurface() @trusted nothrow
    {
        if (memDc !is null && oldBmp !is null)
            SelectObject(memDc, oldBmp);
        if (bmp !is null)
            DeleteObject(bmp);
        if (memDc !is null)
            DeleteDC(memDc);
        bmp = null;
        memDc = null;
        oldBmp = null;
        bits = null;
        width = 0;
        height = 0;
    }

    override void shutdown() @trusted { dispose(); }

    void dispose() @trusted nothrow
    {
        releaseSurface();
        foreach (_, f; fontCache)
            if (f !is null) DeleteObject(f);
        fontCache = null;
    }

    private HFONT getFont(float px, bool bold, string family) @trusted
    {
        const int ipx = max(8, cast(int) (px + 0.5f));
        const ulong key = (cast(ulong) ipx << 1) | (bold ? 1UL : 0UL) ^ (cast(ulong) family.length << 24);
        if (auto p = key in fontCache) return *p;
        const face = family.length ? family : "Segoe UI";
        auto hf = CreateFontW(
            -ipx, 0, 0, 0,
            bold ? 700 : 400,
            0, 0, 0,
            DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
            CLEARTYPE_NATURAL_QUALITY_, DEFAULT_PITCH | FF_DONTCARE,
            face.toUTF16z
        );
        fontCache[key] = hf;
        return hf;
    }

    private void pushClip(int x0, int y0, int x1, int y1) @trusted nothrow
    {
        auto c = RasterClip(max(0, x0), max(0, y0), min(cast(int) width, x1), min(cast(int) height, y1));
        if (clipDepth > 0)
        {
            const prev = clipStack[clipDepth - 1];
            c.x0 = max(c.x0, prev.x0);
            c.y0 = max(c.y0, prev.y0);
            c.x1 = min(c.x1, prev.x1);
            c.y1 = min(c.y1, prev.y1);
        }
        if (clipDepth < clipStack.length)
            clipStack[clipDepth++] = c;
    }

    /// Blits straight RGBA8 pixels onto the BGRA DIB buffer with clipping & alpha blending.
    private void blitRgba(const ref DrawCmd cmd, const RasterClip clip) @trusted nothrow
    {
        if (bits is null || cmd.srcW == 0 || cmd.srcH == 0 || cmd.w <= 0f || cmd.h <= 0f)
            return;
        const size_t needed = cast(size_t) cmd.srcW * cast(size_t) cmd.srcH * 4;
        if (cmd.pixels.length < needed)
            return;

        const int dx0 = max(clip.x0, cast(int) cmd.x);
        const int dy0 = max(clip.y0, cast(int) cmd.y);
        const int dx1 = min(clip.x1, cast(int) (cmd.x + cmd.w));
        const int dy1 = min(clip.y1, cast(int) (cmd.y + cmd.h));
        if (dx0 >= dx1 || dy0 >= dy1)
            return;

        const float scaleX = cast(float) cmd.srcW / cmd.w;
        const float scaleY = cast(float) cmd.srcH / cmd.h;
        const float cmdAlpha = clamp(cmd.alpha, 0f, 1f);
        const ubyte* src = cmd.pixels.ptr;
        const int dstStride = cast(int) width;

        for (int dy = dy0; dy < dy1; dy++)
        {
            const int sy = clamp(cast(int) ((dy - cmd.y) * scaleY), 0, cast(int) cmd.srcH - 1);
            const size_t srcRow = cast(size_t) sy * cast(size_t) cmd.srcW * 4;
            uint* dstRow = bits + cast(size_t) dy * dstStride;
            for (int dx = dx0; dx < dx1; dx++)
            {
                const int sx = clamp(cast(int) ((dx - cmd.x) * scaleX), 0, cast(int) cmd.srcW - 1);
                const size_t si = srcRow + cast(size_t) sx * 4;
                const ubyte r = src[si];
                const ubyte g = src[si + 1];
                const ubyte b = src[si + 2];
                const float a = (cast(float) src[si + 3] / 255.0f) * cmdAlpha;
                if (a >= 0.996f)
                {
                    dstRow[dx] = (255u << 24) | (cast(uint) r << 16) | (cast(uint) g << 8) | cast(uint) b;
                }
                else if (a > 0.004f)
                {
                    const uint dp = dstRow[dx];
                    const float inv = 1.0f - a;
                    const uint outR = cast(uint) (r * a + ((dp >> 16) & 0xFF) * inv);
                    const uint outG = cast(uint) (g * a + ((dp >> 8) & 0xFF) * inv);
                    const uint outB = cast(uint) (b * a + (dp & 0xFF) * inv);
                    dstRow[dx] = (255u << 24) | (outR << 16) | (outG << 8) | outB;
                }
            }
        }
    }

    override void present(ref DisplayList list, uint w, uint h) @trusted
    {
        if (w != width || h != height || bits is null)
            resize(w, h);
        if (bits is null || memDc is null)
            return;

        clipDepth = 0;
        path.begin();
        pushClip(0, 0, cast(int) width, cast(int) height);
        auto surf = PixelSurface(cast(ubyte*) bits, width, height, width * 4, true, clipStack[0]);
        const bg = list.hasClearColor ? list.clearColor : clearColor;
        clearSurface(surf, bg.r, bg.g, bg.b, 255);

        SetBkMode(memDc, TRANSPARENT);
        foreach (ref cmd; list.cmds)
        {
            surf.clip = clipDepth ? clipStack[clipDepth - 1] : RasterClip(0, 0, cast(int) width, cast(int) height);
            final switch (cmd.op)
            {
            case DrawOp.FillRect:
                fillRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.StrokeRect:
                strokeRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.cornerRadius,
                    cmd.param > 0 ? cmd.param : 1f, cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a,
                    false, 0, 0, 0, 0, 0);
                break;
            case DrawOp.FillRoundedRect:
                fillRoundedRectRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a, false, 0, 0, 0, 0, 0);
                break;
            case DrawOp.FillCircle:
                fillCircleRaster(surf, cmd.x, cmd.y, cmd.param, cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.StrokeCircle:
                strokeCircleRaster(surf, cmd.x, cmd.y, cmd.w, cmd.param > 0 ? cmd.param : 1f,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.Line:
                strokeLineRaster(surf, cmd.x, cmd.y, cmd.w, cmd.h, cmd.param > 0 ? cmd.param : 1f,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a, cmd.roundCap);
                break;
            case DrawOp.TextRun:
                if (cmd.text.length)
                {
                    auto hf = getFont(cmd.fontSize, cmd.bold, cmd.fontFamily.idup);
                    auto prevF = SelectObject(memDc, hf);
                    SetTextColor(memDc, RGB(cmd.color.r, cmd.color.g, cmd.color.b));
                    const wtxt = toUTF16(cmd.text);
                    const c = surf.clip;
                    RECT rc = RECT(c.x0, c.y0, c.x1, c.y1);
                    const int ty = cast(int) (cmd.y - cmd.fontSize * 0.92f);
                    ExtTextOutW(memDc, cast(int) cmd.x, ty, ETO_CLIPPED, &rc, wtxt.ptr, cast(UINT) wtxt.length, null);
                    SelectObject(memDc, prevF);
                }
                break;
            case DrawOp.ClipPush:
                pushClip(cast(int) cmd.x, cast(int) cmd.y, cast(int) (cmd.x + cmd.w), cast(int) (cmd.y + cmd.h));
                break;
            case DrawOp.ClipPop:
                if (clipDepth > 1) clipDepth--;
                break;
            case DrawOp.PathBegin:
                path.begin();
                break;
            case DrawOp.PathMoveTo:
                path.moveTo(cmd.x, cmd.y);
                break;
            case DrawOp.PathLineTo:
                path.lineTo(cmd.x, cmd.y);
                break;
            case DrawOp.PathQuadTo:
                path.quadTo(cmd.c1x, cmd.c1y, cmd.x, cmd.y);
                break;
            case DrawOp.PathCubicTo:
                path.cubicTo(cmd.c1x, cmd.c1y, cmd.c2x, cmd.c2y, cmd.x, cmd.y);
                break;
            case DrawOp.PathClose:
                path.close();
                break;
            case DrawOp.PathFill:
                path.fill(surf, cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a);
                break;
            case DrawOp.PathStroke:
                path.stroke(surf, cmd.param > 0 ? cmd.param : 1f,
                    cmd.color.r, cmd.color.g, cmd.color.b, cmd.color.a, cmd.roundCap);
                break;
            case DrawOp.ImageBlit:
                blitRgba(cmd, surf.clip);
                break;
            }
        }
        GdiFlush();
    }

    void blitTo(HDC targetDc) @trusted nothrow
    {
        if (memDc !is null && width > 0 && height > 0)
            BitBlt(targetDc, 0, 0, width, height, memDc, 0, 0, SRCCOPY);
    }
}

private __gshared FolioWin32Host gHost;

final class FolioWin32Host
{
    FolioState state;
    FolioGdiBackend backend;
    HWND hwnd;
    float dpiScale = 1.0f;
    bool signaledReady = false;
    string[] launchArgs;

    this(FolioState s) @trusted
    {
        state = s;
        backend = new FolioGdiBackend();
    }

    int run(string[] args) @trusted
    {
        launchArgs = args;
        enableDpi();
        loadFonts();
        gHost = this;

        auto hInst = GetModuleHandleW(null);
        auto clsName = "DesktopTooling.Folio.v1"w.ptr;
        WNDCLASSEXW wc;
        wc.cbSize = WNDCLASSEXW.sizeof;
        wc.style = CS_HREDRAW | CS_VREDRAW;
        wc.lpfnWndProc = &wndProc;
        wc.hInstance = hInst;
        wc.hIcon = LoadIconW(hInst, cast(LPCWSTR) 1);
        wc.hIconSm = LoadIconW(hInst, cast(LPCWSTR) 1);
        wc.hCursor = LoadCursorW(null, IDC_ARROW);
        wc.lpszClassName = clsName;
        RegisterClassExW(&wc);

        hwnd = CreateWindowExW(
            0, clsName, "Folio"w.ptr,
            WS_OVERLAPPEDWINDOW,
            CW_USEDEFAULT, CW_USEDEFAULT, 1280, 820,
            null, null, hInst, null
        );
        if (hwnd is null) return 1;

        auto ic = LoadIconW(hInst, cast(LPCWSTR) 1);
        if (ic !is null)
        {
            SendMessageW(hwnd, WM_SETICON_, ICON_BIG_, cast(LPARAM) ic);
            SendMessageW(hwnd, WM_SETICON_, ICON_SMALL_, cast(LPARAM) ic);
        }

        backend.hwnd = hwnd;
        state.chromeMode = WindowChromeMode.native_;
        state.app.dew.backend = backend;
        state.app.dew.contentScale = ScaleFactor(dpiScale, dpiScale);
        state.app.dew.setUserZoom(state.settings.userZoom);
        state.app.theme.reset(state.isDark ? ThemeMode.dark : ThemeMode.light);
        state.app.init((ref UiBuilder ui) @trusted => state.buildRoot(ui));
        state.onThemeChanged = (bool dark) @trusted { applyDwmDark(hwnd, dark); };
        state.onRequestQuit = () @trusted { PostQuitMessage(0); };
        state.onMinimize = () @trusted { ShowWindow(hwnd, SW_MINIMIZE); };
        state.onMaximizeRestore = () @trusted {
            ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
        };
        state.isMaximized = () @trusted => IsZoomed(hwnd) != 0;
        applyDwmDark(hwnd, state.isDark);

        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);

        MSG msg;
        while (GetMessageW(&msg, null, 0, 0) > 0)
        {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        backend.dispose();
        return cast(int) msg.wParam;
    }

    private void paintTo(HDC hdc, int w, int h) @trusted
    {
        if (w <= 0 || h <= 0) return;
        const float eff = max(0.5f, dpiScale * state.settings.userZoom);
        const float lw = cast(float) w / eff;
        const float lh = cast(float) h / eff;
        state.app.dew.contentScale = ScaleFactor(dpiScale, dpiScale);
        state.app.dew.setUserZoom(state.settings.userZoom);
        state.app.dew.resize(lw, lh);
        state.app.rebuild();
        layoutTree(state.app.dew.ui.store, state.app.dew.root, lw, lh);
        state.app.markLayoutValid();
        backend.clearColor = state.isDark ? ColorRgba.rgb(17, 22, 34) : ColorRgba.rgb(248, 250, 252);
        state.app.frame(0);
        backend.blitTo(hdc);

        if (!signaledReady)
        {
            signaledReady = true;
            signalReadyIfRequested(launchArgs);
        }
    }
}

extern (Windows) nothrow
private LRESULT wndProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    try
    {
        switch (msg)
        {
        case WM_PAINT:
            PAINTSTRUCT ps;
            auto hdc = BeginPaint(h, &ps);
            RECT rc;
            GetClientRect(h, &rc);
            if (gHost !is null)
                gHost.paintTo(hdc, rc.right - rc.left, rc.bottom - rc.top);
            EndPaint(h, &ps);
            return 0;

        case WM_SIZE:
            InvalidateRect(h, null, FALSE);
            return 0;

        case WM_DPICHANGED_:
            if (gHost !is null)
                gHost.dpiScale = cast(float)(wp & 0xFFFF) / 96.0f;
            InvalidateRect(h, null, FALSE);
            return 0;

        case WM_MOUSEWHEEL:
            if (gHost !is null && (GetKeyState(VK_CONTROL) & 0x8000))
            {
                short delta = cast(short)((wp >> 16) & 0xFFFF);
                gHost.state.setZoom(gHost.state.settings.userZoom + (delta > 0 ? 0.1f : -0.1f));
                InvalidateRect(h, null, FALSE);
                return 0;
            }
            break;

        case WM_CHAR:
            if (gHost !is null && wp >= 32)
            {
                wchar ch = cast(wchar) wp;
                import std.conv : to;
                if (gHost.state.handleTextInput(to!string([ch])))
                    InvalidateRect(h, null, FALSE);
                return 0;
            }
            break;

        case WM_DESTROY:
            PostQuitMessage(0);
            return 0;

        default:
            break;
        }
    }
    catch (Throwable) {}
    return DefWindowProcW(h, msg, wp, lp);
}
