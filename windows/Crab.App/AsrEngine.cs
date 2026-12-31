using System.Collections.Concurrent;
using System.Threading;
using Crab.Core;

namespace Crab.App;

/// <summary>Owns the TinyASR model and the single live streaming session. Every native call runs on one
/// dedicated worker thread in FIFO order, so audio pushes never race session creation or finish.</summary>
internal sealed class AsrEngine : IDisposable
{
    private readonly BlockingCollection<Action> _queue = new(new ConcurrentQueue<Action>());
    private readonly Thread _worker;
    private TinyAsrModel? _model;
    private string? _loadedIdentity;
    private TinyAsrSession? _session;
    private bool _acceptingPushes;
    private int _sessionToken;
    private bool _disposed;

    /// <summary>Raised on the worker thread whenever the live preview text changes.</summary>
    public event Action<string>? PreviewChanged;

    public AsrEngine()
    {
        _worker = new Thread(WorkerLoop)
        {
            IsBackground = true,
            Name = "Crab ASR worker",
        };
        _worker.Start();
    }

    private void WorkerLoop()
    {
        try
        {
            foreach (var action in _queue.GetConsumingEnumerable())
            {
                try
                {
                    action();
                }
                catch (Exception ex)
                {
                    AppPaths.Log("asr worker action failed: " + ex.Message);
                }
            }
        }
        catch (ObjectDisposedException)
        {
        }
    }

    private void Post(Action action)
    {
        if (_disposed) return;
        try { _queue.Add(action); } catch (InvalidOperationException) { }
    }

    private void EnsureModel(ModelPaths paths)
    {
        if (_model != null && _loadedIdentity == paths.Identity) return;
        _session?.Dispose();
        _session = null;
        _acceptingPushes = false;
        _sessionToken = 0;
        _model?.Dispose();
        _model = null;
        _loadedIdentity = null;
        _model = new TinyAsrModel(paths);
        _loadedIdentity = paths.Identity;
        AppPaths.Log($"asr model loaded languages={string.Join(",", _model.Languages)} threads={TinyAsrModel.PerformanceThreads()}");
    }

    /// <summary>Loads the model ahead of the first dictation. Safe to call repeatedly.</summary>
    public void Preload(ModelPaths paths, Action<bool, string>? completion = null)
    {
        Post(() =>
        {
            try
            {
                EnsureModel(paths);
                completion?.Invoke(true, $"Speech model ready · {string.Join(", ", _model!.Languages)}");
            }
            catch (Exception ex)
            {
                AppPaths.Log("asr preload failed: " + ex.Message);
                completion?.Invoke(false, ex.Message);
            }
        });
    }

    /// <summary>Starts a new streaming session tagged with the UI's session id. Any audio pushed with an older
    /// token is ignored, so a late microphone callback can never bleed into the next dictation.</summary>
    public void BeginSession(ModelPaths paths, string language, IReadOnlyList<string> vocabulary, int token, Action<bool, string>? ready = null)
    {
        Post(() =>
        {
            try
            {
                EnsureModel(paths);
                _session?.Dispose();
                _session = null;
                _acceptingPushes = false;
                _sessionToken = 0;
                _session = _model!.MakeSession(language, vocabulary ?? Array.Empty<string>());
                _acceptingPushes = true;
                _sessionToken = token;
                AppPaths.Log($"asr session started token={token} lang={language} vocab={vocabulary?.Count ?? 0}");
                ready?.Invoke(true, "");
            }
            catch (Exception ex)
            {
                _acceptingPushes = false;
                _sessionToken = 0;
                _session?.Dispose();
                _session = null;
                AppPaths.Log("asr session failed: " + ex.Message);
                ready?.Invoke(false, ex.Message);
            }
        });
    }

    /// <summary>Queues ~100 ms of audio for the live session. Calls after Finish/Cancel, or from an older
    /// session, are ignored.</summary>
    public void Push(int token, float[] samples)
    {
        if (samples.Length == 0) return;
        Post(() =>
        {
            if (!_acceptingPushes || _session == null || token != _sessionToken) return;
            try
            {
                _session.Push(samples);
                PreviewChanged?.Invoke(_session.Builder.DisplayText);
            }
            catch (Exception ex)
            {
                AppPaths.Log("asr push failed: " + ex.Message);
            }
        });
    }

    /// <summary>Ends the session and re-decodes the whole utterance with the paragraph model.
    /// The completion runs on the worker thread and receives (text, error).</summary>
    public void Finish(int token, Action<string?, string?> completion)
    {
        Post(() =>
        {
            if (token != _sessionToken)
            {
                completion(null, "stale session");
                return;
            }
            var session = _session;
            _session = null;
            _acceptingPushes = false;
            _sessionToken = 0;
            if (session == null)
            {
                completion(null, "Recognition session was not running.");
                return;
            }
            try
            {
                session.Finish();
                var text = session.Builder.Text.Trim();
                PreviewChanged?.Invoke(session.Builder.DisplayText);
                session.Dispose();
                AppPaths.Log($"asr finished token={token} chars={text.Length}");
                completion(text, null);
            }
            catch (Exception ex)
            {
                session.Dispose();
                AppPaths.Log("asr finish failed: " + ex.Message);
                completion(null, ex.Message);
            }
        });
    }

    /// <summary>Quietly drops the live session (a single quick tap).</summary>
    public void Cancel()
    {
        Post(() =>
        {
            _acceptingPushes = false;
            _sessionToken = 0;
            _session?.Dispose();
            _session = null;
            AppPaths.Log("asr session cancelled");
        });
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        try { _queue.CompleteAdding(); } catch { }
        _worker.Join(TimeSpan.FromSeconds(3));
        _session?.Dispose();
        _session = null;
        _model?.Dispose();
        _model = null;
        _queue.Dispose();
    }
}
