/// Document buffer backed by `text-engine-d` `PieceTable` with Undo/Redo and line indexing.
module folio.buffer;

import std.algorithm : max, min;
import std.file : exists, mkdirRecurse, readText, remove, rename, write;
import std.path : baseName, dirName;
import std.string : indexOf;
import text_engine.piece_table : LineCol, PieceTable;

final class FolioBuffer
{
    string filePath;
    bool dirty;
    private PieceTable _pt;
    private ulong _version = 1;

    this(string initialText = "", string path = "") @trusted
    {
        filePath = path;
        _pt = new PieceTable(initialText);
    }

    static FolioBuffer openFile(string path) @trusted
    {
        string text = "";
        if (exists(path))
            text = readText(path);
        return new FolioBuffer(text, path);
    }

    ulong contentVersion() const @safe @nogc pure nothrow { return _version; }

    string displayName() const @safe
    {
        return filePath.length ? baseName(filePath) : "Untitled.typ";
    }

    string fullText() @trusted { return _pt.text(); }
    size_t byteLength() const @trusted { return _pt.length; }
    size_t lineCount() @trusted { return max(cast(size_t) 1, _pt.lineCount()); }

    string lineText(size_t idx) @trusted
    {
        if (idx >= lineCount()) return "";
        return _pt.lineText(idx);
    }

    LineCol lineColAt(size_t offset) @trusted
    {
        return _pt.lineColAt(min(offset, _pt.length));
    }

    size_t offsetAt(size_t line, size_t col) @trusted
    {
        return _pt.offsetAt(min(line, lineCount() - 1), col);
    }

    void replaceAll(string nextText) @trusted
    {
        const len = _pt.length;
        if (len > 0) _pt.remove(0, len);
        if (nextText.length > 0) _pt.insert(0, nextText);
        dirty = true;
        _version++;
    }

    bool insert(size_t offset, string text) @trusted
    {
        if (!text.length) return false;
        _pt.insert(min(offset, _pt.length), text);
        dirty = true;
        _version++;
        return true;
    }

    bool removeRange(size_t offset, size_t len) @trusted
    {
        if (!len || offset >= _pt.length) return false;
        const clamped = min(len, _pt.length - offset);
        _pt.remove(offset, clamped);
        dirty = true;
        _version++;
        return true;
    }

    bool undo() @trusted
    {
        if (!_pt.canUndo) return false;
        _pt.undo();
        dirty = true;
        _version++;
        return true;
    }

    bool redo() @trusted
    {
        if (!_pt.canRedo) return false;
        _pt.redo();
        dirty = true;
        _version++;
        return true;
    }

    bool save(string overridePath, out string errorMsg) @trusted
    {
        errorMsg = "";
        auto target = overridePath.length ? overridePath : filePath;
        if (!target.length)
        {
            errorMsg = "No file path specified";
            return false;
        }
        try
        {
            auto parent = dirName(target);
            if (!exists(parent)) mkdirRecurse(parent);
            auto tmp = target ~ ".folio-tmp";
            write(tmp, fullText());
            if (exists(target)) remove(target);
            rename(tmp, target);
            filePath = target;
            dirty = false;
            return true;
        }
        catch (Exception e)
        {
            errorMsg = e.msg;
            return false;
        }
    }
}
