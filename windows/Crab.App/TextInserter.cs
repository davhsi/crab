using System.Runtime.InteropServices;
using System.Threading;
using Crab.Core;

namespace Crab.App;

internal enum InsertOutcome
{
    Inserted,
    CopiedToClipboard,
    Failed,
}

/// <summary>Inserts text into whatever app has focus. Paste preserves and restores the clipboard contents
/// (every format); typing falls back to synthetic Unicode keystrokes. Nothing leaves the PC.</summary>
internal static class TextInserter
{
    public static async Task<InsertOutcome> InsertAsync(string text, InsertMethod method)
    {
        if (string.IsNullOrEmpty(text)) return InsertOutcome.Failed;
        try
        {
            if (method == InsertMethod.Type)
            {
                return TypeText(text) ? InsertOutcome.Inserted : InsertOutcome.CopiedToClipboard;
            }
            return await PasteAsync(text).ConfigureAwait(true);
        }
        catch (Exception ex)
        {
            AppPaths.Log("insert failed: " + ex.Message);
            try
            {
                Clipboard.SetText(text);
                return InsertOutcome.CopiedToClipboard;
            }
            catch
            {
                return InsertOutcome.Failed;
            }
        }
    }

    private static async Task<InsertOutcome> PasteAsync(string text)
    {
        IDataObject? previous = null;
        try
        {
            previous = Clipboard.GetDataObject();
        }
        catch (Exception ex)
        {
            AppPaths.Log("clipboard read failed: " + ex.Message);
        }

        if (!TrySetClipboard(text))
        {
            return InsertOutcome.Failed;
        }

        // Give the clipboard a moment to settle, then send Ctrl+V to the foreground app.
        await Task.Delay(40).ConfigureAwait(true);
        SendCtrlV();

        // Leave the text on the clipboard long enough for the target app to read it, then restore what was there.
        await Task.Delay(350).ConfigureAwait(true);
        try
        {
            if (previous != null)
            {
                Clipboard.SetDataObject(previous, true);
            }
            else
            {
                Clipboard.Clear();
            }
        }
        catch (Exception ex)
        {
            AppPaths.Log("clipboard restore failed: " + ex.Message);
        }
        return InsertOutcome.Inserted;
    }

    private static bool TrySetClipboard(string text)
    {
        for (var attempt = 0; attempt < 6; attempt++)
        {
            try
            {
                Clipboard.SetDataObject(text, true);
                return true;
            }
            catch (ExternalException)
            {
                Thread.Sleep(30);
            }
        }
        return false;
    }

    private static bool SendCtrlV()
    {
        var inputs = new[]
        {
            NativeMethods.KeyInput(NativeMethods.VK_CONTROL),
            NativeMethods.KeyInput(NativeMethods.VK_V),
            NativeMethods.KeyInput(NativeMethods.VK_V, keyUp: true),
            NativeMethods.KeyInput(NativeMethods.VK_CONTROL, keyUp: true),
        };
        var sent = NativeMethods.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<NativeMethods.INPUT>());
        if (sent == 0)
        {
            AppPaths.Log("SendInput Ctrl+V failed: " + Marshal.GetLastWin32Error());
            return false;
        }
        return true;
    }

    private static bool TypeText(string text)
    {
        var inputs = new List<NativeMethods.INPUT>(text.Length * 2 + 4);
        foreach (var ch in text)
        {
            if (ch == '\n')
            {
                inputs.Add(NativeMethods.KeyInput(NativeMethods.VK_RETURN));
                inputs.Add(NativeMethods.KeyInput(NativeMethods.VK_RETURN, keyUp: true));
                continue;
            }
            if (ch == '\t')
            {
                inputs.Add(NativeMethods.KeyInput(NativeMethods.VK_TAB));
                inputs.Add(NativeMethods.KeyInput(NativeMethods.VK_TAB, keyUp: true));
                continue;
            }
            inputs.Add(NativeMethods.UnicodeInput(ch));
            inputs.Add(NativeMethods.UnicodeInput(ch, keyUp: true));
        }

        // Send in small batches so the target UI keeps up and we never exceed SendInput's practical batch size.
        var size = Marshal.SizeOf<NativeMethods.INPUT>();
        for (var offset = 0; offset < inputs.Count; offset += 64)
        {
            var count = Math.Min(64, inputs.Count - offset);
            var batch = inputs.GetRange(offset, count).ToArray();
            if (NativeMethods.SendInput((uint)count, batch, size) == 0)
            {
                AppPaths.Log("SendInput type failed: " + Marshal.GetLastWin32Error());
                return false;
            }
            Thread.Sleep(4);
        }
        return true;
    }
}
