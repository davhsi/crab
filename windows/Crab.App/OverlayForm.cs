using System.Drawing.Drawing2D;
using Crab.Core;

namespace Crab.App;

/// <summary>A borderless, topmost, click-through pill at the bottom of the active screen. It never activates,
/// so focus stays in the app the user is dictating into.</summary>
internal sealed class OverlayForm : Form
{
    private enum OverlayState { Listening, Finishing, Inserted, Info, Error }

    private const int DefaultWidth = 640;
    private const int DefaultHeight = 96;
    private const int BarCount = 24;

    private OverlayState _state = OverlayState.Info;
    private bool _handsFree;
    private string _hotkeyLabel = "Right Ctrl";
    private string _preview = "";
    private string _detail = "";
    private double _elapsed;
    private float _targetLevel;
    private readonly float[] _levels = new float[BarCount];
    private int _frame;
    private readonly System.Windows.Forms.Timer _animateTimer;
    private readonly System.Windows.Forms.Timer _hideTimer;

    private readonly Font _fontStatus = new("Segoe UI", 9.5f, FontStyle.Bold);
    private readonly Font _fontMono = new("Consolas", 9.5f);
    private readonly Font _fontText = new("Segoe UI", 12.5f);
    private readonly Font _fontPlaceholder = new("Segoe UI", 11.5f, FontStyle.Italic);

    private static readonly Color Bg = Color.FromArgb(28, 28, 30);
    private static readonly Color Border = Color.FromArgb(64, 64, 68);
    private static readonly Color Accent = Color.FromArgb(255, 107, 90);
    private static readonly Color TextPrimary = Color.FromArgb(245, 245, 247);
    private static readonly Color TextSecondary = Color.FromArgb(152, 152, 160);
    private static readonly Color Green = Color.FromArgb(88, 214, 141);
    private static readonly Color Amber = Color.FromArgb(255, 180, 84);
    private static readonly Color Red = Color.FromArgb(255, 100, 100);

    public OverlayForm()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        Size = new Size(DefaultWidth, DefaultHeight);
        BackColor = Bg;
        Opacity = 0.97; // also gives the window WS_EX_LAYERED, which click-through needs
        DoubleBuffered = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);

        _animateTimer = new System.Windows.Forms.Timer { Interval = 33 };
        _animateTimer.Tick += (_, _) => Animate();
        _hideTimer = new System.Windows.Forms.Timer { Interval = 1700 };
        _hideTimer.Tick += (_, _) =>
        {
            _hideTimer.Stop();
            HideOverlay();
        };
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
            cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW (no taskbar button)
            cp.ExStyle |= 0x00000020; // WS_EX_TRANSPARENT (mouse clicks pass through)
            cp.ExStyle |= 0x00000008; // WS_EX_TOPMOST
            return cp;
        }
    }

    public void ShowListening(bool handsFree, string hotkeyLabel)
    {
        _state = OverlayState.Listening;
        _handsFree = handsFree;
        _hotkeyLabel = hotkeyLabel;
        _elapsed = 0;
        _targetLevel = 0;
        Array.Clear(_levels);
        _hideTimer.Stop();
        if (!_animateTimer.Enabled) _animateTimer.Start();
        PositionBottom();
        if (!Visible) Show();
        Invalidate();
    }

    public void UpdateHandsFree(bool handsFree, string hotkeyLabel)
    {
        _handsFree = handsFree;
        _hotkeyLabel = hotkeyLabel;
        Invalidate();
    }

    public void SetPreview(string text)
    {
        _preview = text ?? "";
        if (_state == OverlayState.Listening) Invalidate();
    }

    public void SetLevel(float level)
    {
        _targetLevel = Math.Clamp(level, 0f, 1f);
    }

    public void ShowFinishing()
    {
        _state = OverlayState.Finishing;
        _targetLevel = 0;
        _hideTimer.Stop();
        if (!_animateTimer.Enabled) _animateTimer.Start();
        if (!Visible) Show();
        Invalidate();
    }

    public void ShowResult(bool success, string text, string? detail = null)
    {
        _state = success ? OverlayState.Inserted : OverlayState.Error;
        _preview = text ?? "";
        _detail = detail ?? "";
        _targetLevel = 0;
        _animateTimer.Stop();
        PositionBottom();
        if (!Visible) Show();
        Invalidate();
        _hideTimer.Stop();
        _hideTimer.Start();
    }

    public void HideOverlay()
    {
        _hideTimer.Stop();
        _animateTimer.Stop();
        if (Visible) Hide();
    }

    private void PositionBottom()
    {
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        var width = Math.Min(DefaultWidth, Math.Max(360, area.Width - 32));
        var height = DefaultHeight;
        var x = area.Left + (area.Width - width) / 2;
        var y = area.Bottom - height - 44;
        Bounds = new Rectangle(x, y, width, height);
        using var path = RoundRect(new RectangleF(0, 0, width, height), 20);
        Region = new Region(path);
    }

    private void Animate()
    {
        _frame++;
        if (_state == OverlayState.Listening) _elapsed += 0.033;
        var target = _state == OverlayState.Listening
            ? Math.Clamp(MathF.Sqrt(_targetLevel) * 3.6f, 0f, 1f)
            : 0f;
        _targetLevel *= 0.86f;
        for (var i = 0; i < BarCount - 1; i++) _levels[i] = _levels[i + 1];
        _levels[BarCount - 1] = Math.Max(0.03f, target);
        if (Visible) Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        var w = ClientSize.Width;
        var h = ClientSize.Height;

        using (var bgPath = RoundRect(new RectangleF(0.5f, 0.5f, w - 1, h - 1), 20))
        using (var bgBrush = new SolidBrush(Bg))
        {
            g.FillPath(bgBrush, bgPath);
            using var borderPen = new Pen(_state == OverlayState.Listening ? Color.FromArgb(120, Accent) : Border, 1.2f);
            g.DrawPath(borderPen, bgPath);
        }

        var (status, dotColor, textColor) = _state switch
        {
            OverlayState.Listening => (_handsFree ? "HANDS-FREE · LISTENING" : "LISTENING", Accent, TextPrimary),
            OverlayState.Finishing => ("FINISHING", Amber, TextPrimary),
            OverlayState.Inserted => ("INSERTED", Green, TextPrimary),
            OverlayState.Error => ("NOT INSERTED", Red, TextPrimary),
            _ => ("CRAB", TextSecondary, TextPrimary),
        };

        // Pulsing status dot.
        var pulse = _state == OverlayState.Listening ? 0.55f + 0.45f * MathF.Sin(_frame * 0.16f) : 1f;
        using (var dotBrush = new SolidBrush(Color.FromArgb((int)(pulse * 255), dotColor)))
        {
            g.FillEllipse(dotBrush, 24, 17, 9, 9);
        }
        TextRenderer.DrawText(g, status, _fontStatus, new Point(41, 11), dotColor,
            TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix);

        // Hotkey chip and timer, right-aligned.
        if (_state == OverlayState.Listening)
        {
            var elapsed = TimeSpan.FromSeconds(_elapsed).ToString(@"m\:ss");
            var timerSize = TextRenderer.MeasureText(g, elapsed, _fontMono, new Size(int.MaxValue, int.MaxValue), TextFormatFlags.NoPadding);
            TextRenderer.DrawText(g, elapsed, _fontMono, new Point(w - 24 - timerSize.Width, 12), TextSecondary,
                TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix);
            var chip = _hotkeyLabel;
            var chipSize = TextRenderer.MeasureText(g, chip, _fontMono, new Size(int.MaxValue, int.MaxValue), TextFormatFlags.NoPadding);
            TextRenderer.DrawText(g, chip, _fontMono, new Point(w - 24 - timerSize.Width - 18 - chipSize.Width, 12), TextSecondary,
                TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix);
        }

        // Waveform bars.
        var barsLeft = 24;
        var barsWidth = 108;
        var midY = 62f;
        var step = (float)barsWidth / BarCount;
        for (var i = 0; i < BarCount; i++)
        {
            var level = _state == OverlayState.Listening ? _levels[i] : 0.03f;
            var barHeight = 4f + level * 32f;
            var x = barsLeft + i * step;
            var alpha = _state == OverlayState.Listening ? 150 + (int)(level * 105) : 90;
            using var barBrush = new SolidBrush(Color.FromArgb(Math.Clamp(alpha, 0, 255), _state == OverlayState.Listening ? Accent : TextSecondary));
            g.FillRectangle(barBrush, x, midY - barHeight / 2f, 3f, barHeight);
        }

        // Live transcript / placeholder.
        var left = 148;
        var textRect = new Rectangle(left, 34, w - left - 22, h - 42);
        var display = _state switch
        {
            OverlayState.Listening => _preview.Length > 0 ? _preview : DefaultPlaceholder(),
            OverlayState.Finishing => _preview.Length > 0 ? _preview : "Finishing up…",
            _ => _preview.Length > 0 ? _preview : _detail,
        };
        var usePlaceholder = display.Length == 0 || (_state == OverlayState.Listening && _preview.Length == 0) || (_state == OverlayState.Finishing && _preview.Length == 0);
        var color = _state == OverlayState.Error ? Red : (usePlaceholder ? TextSecondary : textColor);
        var font = usePlaceholder ? _fontPlaceholder : _fontText;
        TextRenderer.DrawText(g, display, font, textRect, color,
            TextFormatFlags.WordBreak | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding);
    }

    private string DefaultPlaceholder()
        => _handsFree
            ? $"Speak now — tap {_hotkeyLabel} again when done"
            : "Speak now — release to insert";

    private static GraphicsPath RoundRect(RectangleF r, float radius)
    {
        var path = new GraphicsPath();
        var d = radius * 2;
        path.AddArc(r.X, r.Y, d, d, 180, 90);
        path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _animateTimer.Dispose();
            _hideTimer.Dispose();
            _fontStatus.Dispose();
            _fontMono.Dispose();
            _fontText.Dispose();
            _fontPlaceholder.Dispose();
            Region?.Dispose();
        }
        base.Dispose(disposing);
    }
}
