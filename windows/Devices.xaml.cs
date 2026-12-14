using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows;
using System.Windows.Threading;

namespace PaperClip;

public partial class Devices : Window
{
    record Unfinished(string Id, string Label);
    record Peer(string Id, string Name, string? TextToken, bool ReceiveFiles);
    readonly string storage = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PaperClip");
    readonly string inbox = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "PaperClip");
    readonly DispatcherTimer refresh = new() { Interval = TimeSpan.FromSeconds(2) };
    string? lastNotice;
    bool busy;

    bool refreshing;
    int revision;
    public Devices()
    {
        InitializeComponent();
        Peers.SelectionChanged += (_, _) => ShowPermissions();
    }

    void ShowPermissions()
    {
        var peer = Peers.SelectedItem as Peer;
        CopyText.Visibility = peer?.TextToken != null ? Visibility.Visible : Visibility.Collapsed;
        ReceiveFiles.IsEnabled = peer != null;
        ReceiveFiles.IsChecked = peer?.ReceiveFiles == true;
    }

    async void SetReceiving(object sender, RoutedEventArgs e)
    {
        if (Peers.SelectedItem is Peer peer) {
            var action = ReceiveFiles.IsChecked == true ? "enableFiles" : "disableFiles";
            await Run(() => {
                var result = Call(new { action, id=peer.Id });
                Dispatcher.Invoke(() => UpdatePeers(result));
            });
        }
        ShowPermissions();
    }

    [DllImport("paperclip_core", CallingConvention = CallingConvention.Cdecl)]
    static extern IntPtr paperclip_request([MarshalAs(UnmanagedType.LPUTF8Str)] string request);
    [DllImport("paperclip_core", CallingConvention = CallingConvention.Cdecl)]
    static extern void paperclip_free(IntPtr response);

    static JsonElement Call(object args)
    {
        var ptr = paperclip_request(JsonSerializer.Serialize(args));
        try {
            var reply = JsonSerializer.Deserialize<JsonElement>(Marshal.PtrToStringUTF8(ptr)!);
            if (reply.TryGetProperty("error", out var error)) throw new IOException(error.GetString());
            return reply;
        } finally { paperclip_free(ptr); }
    }

    string StorageKey()
    {
        Directory.CreateDirectory(storage);
        string path = Path.Combine(storage, "key.bin");
        if (!File.Exists(path)) {
            byte[] key = ProtectedData.Protect(RandomNumberGenerator.GetBytes(32), null, DataProtectionScope.CurrentUser);
            using var file = new FileStream(path, FileMode.CreateNew);
            file.Write(key);
        }
        return Convert.ToBase64String(ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser));
    }

    void UpdatePeers(JsonElement result)
    {
        var peers = result.GetProperty("peers").EnumerateArray()
            .Select(p => new Peer(p.GetProperty("id").GetString()!, p.GetProperty("name").GetString()!,
                p.GetProperty("textToken").GetString(), p.GetProperty("receiveFiles").GetBoolean())).ToArray();
        var duplicates = peers.GroupBy(p => p.Name).Where(group => group.Count() > 1).Select(group => group.Key).ToHashSet();
        peers = peers.Select(p => duplicates.Contains(p.Name) ? p with {Name = $"{p.Name} · {p.Id[..5]}"} : p).ToArray();
        if (Peers.ItemsSource is not Peer[] previous || !peers.SequenceEqual(previous)) {
            var selected = Peers.SelectedValue;
            Peers.ItemsSource = peers;
            if (selected != null) Peers.SelectedValue = selected;
            else if (peers.Length == 1) Peers.SelectedIndex = 0;
        }
        var jobs = result.GetProperty("pending").EnumerateArray().Select(item => {
            var peer = peers.First(p => p.Id == item.GetProperty("peer").GetString());
            return new Unfinished(item.GetProperty("id").GetString()!, item.GetProperty("name").GetString() + " → " + peer.Name);
        }).ToArray();
        if (Pending.ItemsSource is not Unfinished[] old || !jobs.SequenceEqual(old)) Pending.ItemsSource = jobs;
        var notice = result.GetProperty("notice").GetString();
        if (notice != lastNotice && !string.IsNullOrEmpty(notice)) Status.Text = notice;
        lastNotice = notice;
        if (Code.IsReadOnly && !result.GetProperty("inviting").GetBoolean()) Clear();
    }

    async Task Run(Action work)
    {
        if (busy) return;
        revision++;
        busy = true;
        try { await Task.Run(work); }
        catch (Exception ex) { Status.Text = ex.Message; }
        finally { busy = false; }
    }

    async void Open(object sender, RoutedEventArgs e)
    {
        refresh.Tick += async (_, _) => {
            if (busy || refreshing) return;
            refreshing = true;
            int current = revision;
            try {
                var snapshot = await Task.Run(() => Call(new { action="status" }));
                if (current == revision && refresh.IsEnabled) UpdatePeers(snapshot);
            } catch (Exception ex) { Status.Text = ex.Message; }
            finally { refreshing = false; }
        };
        await Run(() => {
            var result = Call(new { action="start", name=Environment.MachineName, storage, inbox, key=StorageKey() });
            Dispatcher.Invoke(() => { UpdatePeers(result); refresh.Start(); });
        });
    }

    void CloseSharing(object? sender, EventArgs e)
    {
        refresh.Stop();
        try { Call(new { action="stop" }); } catch (Exception ex) { Debug.WriteLine(ex.Message); }
    }

    void ShowInbox(object sender, RoutedEventArgs e)
    {
        if (Directory.Exists(inbox)) Process.Start(new ProcessStartInfo(inbox) { UseShellExecute=true });
    }
    void Clear() {
        Code.Clear();
        Code.IsReadOnly=false;
        Qr.Source=null;
        Qr.Visibility=Visibility.Collapsed;
    }
    async void Invite(object sender, RoutedEventArgs e) => await Run(() => {
        var result = Call(new { action="desktopInvite" });
        string code = result.GetProperty("code").GetString()!;
        int side = result.GetProperty("width").GetInt32();
        var pixels = result.GetProperty("qr").GetBytesFromBase64();
        Dispatcher.Invoke(() => {
            Qr.Source = System.Windows.Media.Imaging.BitmapSource.Create(side, side, 96, 96,
                System.Windows.Media.PixelFormats.Gray8, null, pixels, side);
            Qr.Height = Qr.Width = side * 4;
            Qr.Visibility = Visibility.Visible;
            Code.Text=code; Code.IsReadOnly=true; Code.Focus(); Code.SelectAll();
            Status.Text="Scan or paste this private address on your other device within three minutes.";
        });
    });
    async void CancelInvite(object sender, RoutedEventArgs e) =>
        await Run(() => { Call(new { action="cancelInvite" }); Dispatcher.Invoke(Clear); });

    async void Pair(object sender, RoutedEventArgs e)
    {
        if (Code.IsReadOnly || string.IsNullOrWhiteSpace(Code.Text)) return;
        string code = Code.Text;
        await Run(() => {
            Call(new { action="pair", code });
            Dispatcher.Invoke(() => { Clear(); Status.Text="Paired"; });
        });
    }
    async void Forget(object sender, RoutedEventArgs e)
    {
        if (Peers.SelectedItem is Peer peer && MessageBox.Show($"Forget {peer.Name}?", "PaperClip", MessageBoxButton.YesNo)==MessageBoxResult.Yes)
            await Run(() => Call(new { action="forget", id=peer.Id }));
    }
    async void Retry(object sender, RoutedEventArgs e) => await FinishPending(sender, "retry");
    async void Discard(object sender, RoutedEventArgs e) => await FinishPending(sender, "discard");

    async Task FinishPending(object sender, string action)
    {
        var id = ((System.Windows.Controls.Button)sender).Tag as string;
        await Run(() => {
            var result = Call(new { action, id });
            Dispatcher.Invoke(() => {
                UpdatePeers(result);
                Status.Text = action == "retry" ? "Delivered" : "Cleared";
            });
        });
    }

    async void SendText(object sender, RoutedEventArgs e)
    {
        if (Peers.SelectedItem is not Peer peer) { Status.Text="Choose a destination first."; return; }
        string text = Draft.Text;
        if (string.IsNullOrWhiteSpace(text)) return;
        await Run(() => {
            Call(new { action="shareText", id=peer.Id, text });
            Dispatcher.Invoke(() => {
                if (Draft.Text == text) Draft.Clear();
                Status.Text=$"Text available on {peer.Name}";
            });
        });
    }

    async void ReceiveText(object sender, RoutedEventArgs e)
    {
        if (Peers.SelectedItem is not Peer { TextToken: not null } peer) return;
        await Run(() => {
            var text = Call(new { action="takeText", id=peer.Id, token=peer.TextToken }).GetProperty("text").GetString()!;
            Dispatcher.Invoke(() => { Clipboard.SetText(text); Status.Text="Copied text"; });
        });
    }

    void Choose(object sender, RoutedEventArgs e)
    {
        var picker = new Microsoft.Win32.OpenFileDialog { Multiselect=true };
        if (picker.ShowDialog()==true) Send(picker.FileNames);
    }
    void DropFiles(object sender, DragEventArgs e)
    {
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files) Send(files);
    }
    async void Send(string[] paths)
    {
        if (Peers.SelectedItem is not Peer peer) { Status.Text="Choose a destination first."; return; }
        if (busy) { Status.Text="Please wait until the current operation finishes."; return; }
        Status.Text=$"Sending to {peer.Name}…";
        await Run(() => {
            foreach (var path in paths) Call(new { action="sendDesktop", id=peer.Id, path });
            Dispatcher.Invoke(() => Status.Text=$"Delivered to {peer.Name}");
        });
    }
}
