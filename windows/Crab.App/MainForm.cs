using Crab.Core;

namespace Crab.App;

/// <summary>The compact settings and status window. Closing it hides it to the tray; Crab keeps listening
/// for the push-to-talk key.</summary>
internal sealed class MainForm : Form
{
    private readonly TrayAppContext _app;

    private readonly Label _runtimeStatus = new();
    private readonly ComboBox _hotkey = new();
    private readonly ComboBox _language = new();
    private readonly Label _hint = new();
    private readonly ComboBox _cleanupMode = new();
    private readonly CheckBox _useLocalAi = new();
    private readonly TextBox _aiEndpoint = new();
    private readonly TextBox _aiModel = new();
    private readonly TextBox _vocabulary = new();
    private readonly TextBox _replacements = new();
    private readonly ComboBox _insertMethod = new();
    private readonly CheckBox _showOverlay = new();
    private readonly CheckBox _saveHistory = new();
    private readonly CheckBox _launchAtLogin = new();
    private readonly Label _modelStatus = new();
    private readonly Label _savedLabel = new();
    private readonly System.Windows.Forms.Timer _savedTimer = new() { Interval = 1800 };

    private readonly HotkeyChoice[] _hotkeys = Enum.GetValues<HotkeyChoice>();
    private readonly CleanupMode[] _cleanupModes = Enum.GetValues<CleanupMode>();
    private readonly InsertMethod[] _insertMethods = Enum.GetValues<InsertMethod>();
    private readonly string[] _languages = { "en", "es", "it", "pt" };
    private readonly string _aiApiKey;
    private bool _allowClose;

    private static readonly Color FormBg = Color.FromArgb(245, 245, 247);
    private static readonly Color HeaderBg = Color.FromArgb(28, 28, 30);
    private static readonly Color Accent = Color.FromArgb(255, 107, 90);
    private static readonly Color Muted = Color.FromArgb(110, 110, 118);

    public MainForm(TrayAppContext app, CrabSettings settings, string modelStatus, bool modelOk)
    {
        _app = app;
        _aiApiKey = settings.AiApiKey;

        Text = "Crab";
        Icon = app.AppIcon;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(520, 724);
        BackColor = FormBg;
        Font = new Font("Segoe UI", 9f);
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScroll = true;

        // Header
        var header = new Panel { Location = new Point(0, 0), Size = new Size(520, 74), BackColor = HeaderBg };
        Controls.Add(header);
        header.Controls.Add(new Label
        {
            Text = "Crab",
            ForeColor = Color.White,
            Font = new Font("Segoe UI", 18f, FontStyle.Bold),
            AutoSize = true,
            Location = new Point(20, 10),
            BackColor = Color.Transparent,
        });
        header.Controls.Add(new Label
        {
            Text = "Hold a key. Speak. Let go. Your words appear — entirely on this PC.",
            ForeColor = Color.FromArgb(160, 160, 168),
            AutoSize = true,
            Location = new Point(22, 46),
            BackColor = Color.Transparent,
        });
        _runtimeStatus.Text = "Starting…";
        _runtimeStatus.ForeColor = Color.White;
        _runtimeStatus.TextAlign = ContentAlignment.MiddleRight;
        _runtimeStatus.Location = new Point(250, 18);
        _runtimeStatus.Size = new Size(250, 42);
        _runtimeStatus.BackColor = Color.Transparent;
        _runtimeStatus.Font = new Font("Segoe UI", 9.5f, FontStyle.Bold);
        header.Controls.Add(_runtimeStatus);

        // Dictation
        var dictation = MakeGroup("Dictation", 16, 86, 488, 108);
        AddLabel(dictation, "Push-to-talk key", 14, 28);
        _hotkey.DropDownStyle = ComboBoxStyle.DropDownList;
        _hotkey.Location = new Point(130, 24);
        _hotkey.Size = new Size(150, 26);
        foreach (var choice in _hotkeys) _hotkey.Items.Add(choice.Label());
        dictation.Controls.Add(_hotkey);
        AddLabel(dictation, "Language", 304, 28);
        _language.DropDownStyle = ComboBoxStyle.DropDownList;
        _language.Location = new Point(374, 24);
        _language.Size = new Size(96, 26);
        _language.Items.AddRange(_languages);
        dictation.Controls.Add(_language);
        _hint.Location = new Point(14, 56);
        _hint.Size = new Size(458, 42);
        _hint.ForeColor = Muted;
        _hint.Font = new Font("Segoe UI", 8.25f);
        dictation.Controls.Add(_hint);

        // Cleanup
        var cleanup = MakeGroup("Cleanup", 16, 202, 488, 178);
        AddLabel(cleanup, "Style", 14, 28);
        _cleanupMode.DropDownStyle = ComboBoxStyle.DropDownList;
        _cleanupMode.Location = new Point(130, 24);
        _cleanupMode.Size = new Size(170, 26);
        foreach (var mode in _cleanupModes) _cleanupMode.Items.Add(mode.Label());
        cleanup.Controls.Add(_cleanupMode);

        _useLocalAi.Text = "Polish with a local AI model on this PC (optional)";
        _useLocalAi.AutoSize = true;
        _useLocalAi.Location = new Point(14, 58);
        cleanup.Controls.Add(_useLocalAi);

        AddLabel(cleanup, "Endpoint (loopback only)", 14, 86);
        AddLabel(cleanup, "Model", 278, 86);
        _aiEndpoint.Location = new Point(14, 104);
        _aiEndpoint.Size = new Size(250, 26);
        cleanup.Controls.Add(_aiEndpoint);
        _aiModel.Location = new Point(278, 104);
        _aiModel.Size = new Size(192, 26);
        cleanup.Controls.Add(_aiModel);
        var aiNote = new Label
        {
            Text = "Works with Ollama, llama.cpp server or LM Studio on 127.0.0.1 / localhost. Falls back to the built-in rules automatically. Questions and requests are never sent to the AI.",
            Location = new Point(14, 134),
            Size = new Size(458, 38),
            ForeColor = Muted,
            Font = new Font("Segoe UI", 8.25f),
        };
        cleanup.Controls.Add(aiNote);

        // Your words
        var words = MakeGroup("Your words", 16, 388, 488, 152);
        AddLabel(words, "Vocabulary — names and jargon TinyASR should expect (commas or newlines)", 14, 24, 458, 18);
        _vocabulary.Multiline = true;
        _vocabulary.ScrollBars = ScrollBars.Vertical;
        _vocabulary.Location = new Point(14, 42);
        _vocabulary.Size = new Size(458, 36);
        words.Controls.Add(_vocabulary);
        AddLabel(words, "Corrections — one per line, e.g.  open ai => OpenAI", 14, 82, 458, 18);
        _replacements.Multiline = true;
        _replacements.ScrollBars = ScrollBars.Vertical;
        _replacements.Location = new Point(14, 100);
        _replacements.Size = new Size(458, 42);
        words.Controls.Add(_replacements);

        // Insertion & startup
        var misc = MakeGroup("Insertion & startup", 16, 548, 488, 110);
        AddLabel(misc, "Insert text by", 14, 28);
        _insertMethod.DropDownStyle = ComboBoxStyle.DropDownList;
        _insertMethod.Location = new Point(130, 24);
        _insertMethod.Size = new Size(180, 26);
        foreach (var method in _insertMethods) _insertMethod.Items.Add(method.Label());
        misc.Controls.Add(_insertMethod);
        _showOverlay.Text = "Show live overlay";
        _showOverlay.AutoSize = true;
        _showOverlay.Location = new Point(14, 58);
        misc.Controls.Add(_showOverlay);
        _saveHistory.Text = "Save local history";
        _saveHistory.AutoSize = true;
        _saveHistory.Location = new Point(176, 58);
        misc.Controls.Add(_saveHistory);
        _launchAtLogin.Text = "Launch at login";
        _launchAtLogin.AutoSize = true;
        _launchAtLogin.Location = new Point(354, 58);
        misc.Controls.Add(_launchAtLogin);
        _modelStatus.Location = new Point(14, 84);
        _modelStatus.Size = new Size(458, 18);
        _modelStatus.AutoEllipsis = true;
        _modelStatus.ForeColor = Muted;
        _modelStatus.Font = new Font("Segoe UI", 8.25f);
        misc.Controls.Add(_modelStatus);

        // Bottom bar
        var save = new Button
        {
            Text = "Save",
            Location = new Point(16, 672),
            Size = new Size(110, 32),
            FlatStyle = FlatStyle.Flat,
            BackColor = Accent,
            ForeColor = Color.White,
            Font = new Font("Segoe UI", 9.5f, FontStyle.Bold),
            Cursor = Cursors.Hand,
        };
        save.FlatAppearance.BorderSize = 0;
        save.Click += (_, _) => SaveClicked();
        Controls.Add(save);

        var copy = new Button { Text = "Copy diagnostics", Location = new Point(136, 672), Size = new Size(140, 32) };
        copy.Click += (_, _) => _app.CopyDiagnostics();
        Controls.Add(copy);

        var log = new Button { Text = "Open log folder", Location = new Point(286, 672), Size = new Size(130, 32) };
        log.Click += (_, _) => _app.OpenLogFolder();
        Controls.Add(log);

        _savedLabel.Text = "Saved";
        _savedLabel.ForeColor = Color.FromArgb(40, 150, 90);
        _savedLabel.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
        _savedLabel.Location = new Point(432, 680);
        _savedLabel.Size = new Size(70, 20);
        _savedLabel.Visible = false;
        Controls.Add(_savedLabel);
        _savedTimer.Tick += (_, _) => { _savedTimer.Stop(); _savedLabel.Visible = false; };

        RefreshFromSettings(settings);

        _hotkey.SelectedIndexChanged += (_, _) => UpdateHint();
        _useLocalAi.CheckedChanged += (_, _) => UpdateAiFields();
        UpdateHint();
        UpdateAiFields();

        SetModelStatus(modelStatus, modelOk);
    }

    private static GroupBox MakeGroup(string title, int x, int y, int w, int h)
    {
        var group = new GroupBox
        {
            Text = title,
            Location = new Point(x, y),
            Size = new Size(w, h),
            BackColor = Color.White,
            ForeColor = Color.FromArgb(40, 40, 46),
        };
        return group;
    }

    private static Label AddLabel(Control parent, string text, int x, int y, int width = 0, int height = 18)
    {
        var label = new Label
        {
            Text = text,
            Location = new Point(x, y),
            AutoSize = width == 0,
            ForeColor = Color.FromArgb(60, 60, 68),
        };
        if (width > 0) label.Size = new Size(width, height);
        parent.Controls.Add(label);
        return label;
    }

    public void RefreshFromSettings(CrabSettings settings)
    {
        _hotkey.SelectedIndex = Math.Max(0, Array.IndexOf(_hotkeys, settings.Hotkey));
        _language.SelectedIndex = Math.Max(0, Array.IndexOf(_languages, settings.Language));
        _cleanupMode.SelectedIndex = Math.Max(0, Array.IndexOf(_cleanupModes, settings.CleanupMode));
        _useLocalAi.Checked = settings.UseLocalAi;
        _aiEndpoint.Text = settings.AiEndpoint;
        _aiModel.Text = settings.AiModel;
        _vocabulary.Text = settings.Vocabulary;
        _replacements.Text = settings.Replacements;
        _insertMethod.SelectedIndex = Math.Max(0, Array.IndexOf(_insertMethods, settings.InsertMethod));
        _showOverlay.Checked = settings.ShowOverlay;
        _saveHistory.Checked = settings.SaveHistory;
        _launchAtLogin.Checked = settings.LaunchAtLogin;
        UpdateAiFields();
        UpdateHint();
    }

    private CrabSettings ReadForm()
    {
        var endpoint = _aiEndpoint.Text.Trim();
        var model = _aiModel.Text.Trim();
        return new CrabSettings
        {
            Hotkey = _hotkeys[Math.Max(0, _hotkey.SelectedIndex)],
            Language = _language.SelectedIndex >= 0 ? _languages[_language.SelectedIndex] : "en",
            CleanupMode = _cleanupModes[Math.Max(0, _cleanupMode.SelectedIndex)],
            UseLocalAi = _useLocalAi.Checked,
            AiEndpoint = endpoint.Length > 0 ? endpoint : "http://127.0.0.1:11434/v1",
            AiModel = model.Length > 0 ? model : "qwen2.5:3b-instruct",
            AiApiKey = _aiApiKey,
            Vocabulary = _vocabulary.Text.Replace("\r\n", "\n"),
            Replacements = _replacements.Text.Replace("\r\n", "\n"),
            InsertMethod = _insertMethods[Math.Max(0, _insertMethod.SelectedIndex)],
            ShowOverlay = _showOverlay.Checked,
            SaveHistory = _saveHistory.Checked,
            LaunchAtLogin = _launchAtLogin.Checked,
            HasCompletedOnboarding = true,
        };
    }

    private void SaveClicked()
    {
        var settings = ReadForm();
        if (settings.UseLocalAi)
        {
            var endpointError = LocalAiCleaner.ValidateEndpoint(settings.AiEndpoint);
            if (endpointError != null)
            {
                MessageBox.Show(this,
                    "The local AI endpoint must be on this PC, for example http://127.0.0.1:11434/v1 (Ollama) or http://127.0.0.1:8080/v1 (llama.cpp).\n\nCrab never sends transcripts to another machine.",
                    "Crab — local AI endpoint", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
        }
        _app.SaveSettings(settings);
        _savedLabel.Visible = true;
        _savedTimer.Stop();
        _savedTimer.Start();
    }

    private void UpdateHint()
    {
        if (_hotkey.SelectedIndex >= 0 && _hotkey.SelectedIndex < _hotkeys.Length)
            _hint.Text = _hotkeys[_hotkey.SelectedIndex].Hint();
    }

    private void UpdateAiFields()
    {
        var enabled = _useLocalAi.Checked;
        _aiEndpoint.Enabled = enabled;
        _aiModel.Enabled = enabled;
    }

    public void SetModelStatus(string text, bool ok)
    {
        _modelStatus.Text = text;
        _modelStatus.ForeColor = ok ? Muted : Color.FromArgb(190, 60, 60);
    }

    public void SetRuntimeStatus(string text, bool error)
    {
        _runtimeStatus.Text = text;
        _runtimeStatus.ForeColor = error ? Color.FromArgb(255, 130, 120) : Color.White;
    }

    public void CloseForExit()
    {
        _allowClose = true;
        Close();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!_allowClose && e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true;
            Hide();
            _app.NotifyHiddenToTray();
            return;
        }
        base.OnFormClosing(e);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) _savedTimer.Dispose();
        base.Dispose(disposing);
    }
}
