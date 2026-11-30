# A single local client exchanges one length-prefixed UTF-8 JSON object per connection.
# The WPF dispatcher polls a mailbox; all pipe waits and I/O happen off that thread.
function Initialize-PrismCommandTransport {
    if ('CodexPrism.CommandServer' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;

namespace CodexPrism {
    public sealed class CommandUnavailableException : IOException {
        public CommandUnavailableException(string message) : base(message) {}
    }

    public sealed class CommandMessage {
        public string Json { get; private set; }
        internal readonly TaskCompletionSource<string> Reply = new TaskCompletionSource<string>();
        readonly Task peerClosed;
        int cancelled;
        bool committing;
        internal CommandMessage(string json, Task peerClosed) { Json = json; this.peerClosed = peerClosed; }
        public bool Cancelled { get { return peerClosed.IsCompleted || Volatile.Read(ref cancelled) != 0; } }
        public bool TryBeginCommit() {
            lock (this) {
                if (Cancelled) return false;
                committing = true;
                return true;
            }
        }
        internal bool TryExpire() {
            lock (this) {
                if (committing) return false;
                Cancel();
                return true;
            }
        }
        internal void Cancel() { Interlocked.Exchange(ref cancelled, 1); }
        public bool Deferred { get; private set; }
        public void Defer() { Deferred = true; }
        public void Complete(string json) { Reply.TrySetResult(json); }
    }

    public sealed class CommandServer : IDisposable {
        const int RequestLimit = 16 * 1024, ResponseLimit = 256 * 1024;
        static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        readonly NamedPipeServerStream pipe;
        readonly CancellationTokenSource stop = new CancellationTokenSource();
        CommandMessage pending;
        int disposed;

        public static string PipeName(Guid channel) {
            using (var user = WindowsIdentity.GetCurrent())
            using (var process = Process.GetCurrentProcess()) {
                return "CodexWallpaperPrism.Commands." + user.User.Value + "." + process.SessionId +
                    (channel == Guid.Empty ? "" : "." + channel.ToString("N"));
            }
        }

        public CommandServer(Guid channel) {
            pipe = OpenLocalPipe(PipeName(channel));
            var worker = new Thread(Serve) { IsBackground = true, Name = "Prism local controls" };
            worker.Start();
        }

        [StructLayout(LayoutKind.Sequential)]
        struct SecurityAttributes { public int Length; public IntPtr Descriptor; public int Inherit; }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafePipeHandle CreateNamedPipe(string name, uint access, uint mode,
            uint instances, uint outputSize, uint inputSize, uint timeout, ref SecurityAttributes security);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool WaitNamedPipe(string name, uint timeout);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetNamedPipeClientSessionId(SafePipeHandle handle, out uint session);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetNamedPipeServerSessionId(SafePipeHandle handle, out uint session);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool CancelIoEx(SafePipeHandle handle, IntPtr overlapped);

        static NamedPipeServerStream OpenLocalPipe(string name) {
            using (var user = WindowsIdentity.GetCurrent()) {
                string sid = user.User.Value;
                var acl = new RawSecurityDescriptor("O:" + sid + "D:P(D;;GA;;;NU)(A;;GA;;;" + sid + ")");
                byte[] security = new byte[acl.BinaryLength];
                acl.GetBinaryForm(security, 0);
                var pin = GCHandle.Alloc(security, GCHandleType.Pinned);
                try {
                    var sa = new SecurityAttributes {
                        Length = Marshal.SizeOf(typeof(SecurityAttributes)), Descriptor = pin.AddrOfPinnedObject()
                    };
                    // Duplex, overlapped, first instance only; PIPE_REJECT_REMOTE_CLIENTS.
                    var handle = CreateNamedPipe(@"\\.\pipe\" + name, 3 | 0x40000000u | 0x80000u,
                        0x8, 1, 16384, 16384, 0, ref sa);
                    if (handle.IsInvalid) {
                        int error = Marshal.GetLastWin32Error();
                        handle.Dispose();
                        throw new Win32Exception(error);
                    }
                    try { return new NamedPipeServerStream(PipeDirection.InOut, true, false, handle); }
                    catch { handle.Dispose(); throw; }
                } finally { pin.Free(); }
            }
        }

        public CommandMessage TakeRequest() { return Interlocked.Exchange(ref pending, null); }

        static int Remaining(Stopwatch clock, int timeout) {
            int ms = timeout - (int)clock.ElapsedMilliseconds;
            if (ms <= 0) throw new TimeoutException("Wallpaper control operation timed out.");
            return ms;
        }

        static void Wait(Task task, Stopwatch clock, int timeout) {
            if (!task.Wait(Remaining(clock, timeout))) throw new TimeoutException("Wallpaper control operation timed out.");
        }

        static void ReadExact(PipeStream stream, byte[] data, Stopwatch clock, int timeout) {
            int offset = 0;
            while (offset < data.Length) {
                var read = stream.ReadAsync(data, offset, data.Length - offset);
                Wait(read, clock, timeout);
                int count = read.Result;
                if (count == 0) throw new EndOfStreamException("Wallpaper control connection closed.");
                offset += count;
            }
        }

        static string ReadFrame(PipeStream stream, int limit, Stopwatch clock, int timeout) {
            var header = new byte[4];
            ReadExact(stream, header, clock, timeout);
            int length = BitConverter.ToInt32(header, 0);
            if (length < 1 || length > limit) throw new InvalidDataException("Invalid wallpaper control message length.");
            var bytes = new byte[length];
            ReadExact(stream, bytes, clock, timeout);
            return Utf8.GetString(bytes);
        }

        static void WriteFrame(PipeStream stream, string json, int limit, Stopwatch clock, int timeout) {
            int length = Utf8.GetByteCount(json);
            if (length < 1 || length > limit) throw new InvalidDataException("Wallpaper control message is too large.");
            byte[] data = new byte[4 + length];
            Buffer.BlockCopy(BitConverter.GetBytes(length), 0, data, 0, 4);
            Utf8.GetBytes(json, 0, json.Length, data, 4);
            Wait(stream.WriteAsync(data, 0, data.Length), clock, timeout);
        }

        void Serve() {
            using (var process = Process.GetCurrentProcess()) {
                while (!stop.IsCancellationRequested) {
                    bool accepted = false;
                    CommandMessage message = null;
                    try {
                        pipe.WaitForConnection();
                        accepted = true;
                        uint session;
                        if (!GetNamedPipeClientSessionId(pipe.SafePipeHandle, out session) || session != (uint)process.SessionId)
                            throw new IOException("Wallpaper controls require the same desktop session.");
                        string json = ReadFrame(pipe, RequestLimit, Stopwatch.StartNew(), 2500);
                        var closed = pipe.ReadAsync(new byte[1], 0, 1);
                        message = new CommandMessage(json, closed);
                        Interlocked.Exchange(ref pending, message);
                        // A caller that times out before dispatch must not leave a request
                        // in the UI mailbox. A second frame is never accepted.
                        var completion = new Task[] { message.Reply.Task, closed };
                        int finished = Task.WaitAny(completion, 55000, stop.Token);
                        if (finished < 0 && !message.TryExpire())
                            finished = Task.WaitAny(completion, Timeout.Infinite, stop.Token);
                        if (finished == 1) continue;
                        string reply;
                        if (finished == 0) reply = message.Reply.Task.Result;
                        else {
                            reply = "{\"ok\":false,\"error\":\"Wallpaper control operation expired.\"}";
                        }
                        if (Utf8.GetByteCount(reply) > ResponseLimit)
                            reply = "{\"ok\":false,\"error\":\"Wallpaper control response exceeds the size limit.\"}";
                        WriteFrame(pipe, reply, ResponseLimit, Stopwatch.StartNew(), 3000);
                        // DisconnectNamedPipe discards unread output. Let the client read its
                        // reply and close first, or evict an idle client after the deadline.
                        closed.Wait(1500);
                    } catch (IOException) {
                    } catch (InvalidDataException) {
                    } catch (TimeoutException) {
                    } catch (DecoderFallbackException) {
                    } catch (AggregateException) {
                    } catch (OperationCanceledException) {
                    } catch (ObjectDisposedException) {
                    } finally {
                        if (message != null) message.Cancel();
                        Interlocked.Exchange(ref pending, null);
                        if (!stop.IsCancellationRequested) {
                            try {
                                CancelIoEx(pipe.SafePipeHandle, IntPtr.Zero);
                                if (accepted) pipe.Disconnect();
                            } catch (IOException) {} catch (ObjectDisposedException) {}
                        }
                    }
                }
            }
        }

        public void Dispose() {
            if (Interlocked.Exchange(ref disposed, 1) != 0) return;
            stop.Cancel();
            // Cancel an idle overlapped connect/read before releasing the listener handle.
            CancelIoEx(pipe.SafePipeHandle, IntPtr.Zero);
            pipe.Dispose();
        }

        public static string Send(Guid channel, string json, int timeout, int connectTimeout) {
            if (Utf8.GetByteCount(json) > RequestLimit) throw new InvalidDataException("Wallpaper control request exceeds 16 KiB.");
            var clock = Stopwatch.StartNew();
            string name = PipeName(channel);
            using (var client = new NamedPipeClientStream(".", name,
                PipeAccessRights.ReadWrite | PipeAccessRights.ReadPermissions, PipeOptions.Asynchronous,
                TokenImpersonationLevel.Identification, HandleInheritability.None))
            using (var process = Process.GetCurrentProcess())
            using (var user = WindowsIdentity.GetCurrent()) {
                try { client.Connect(Math.Min(timeout, connectTimeout)); }
                catch (IOException ex) {
                    int error = ex.HResult & 0xffff;
                    if (error == 121 || error == 231) throw new TimeoutException("Wallpaper control panel is busy.");
                    if (error == 2 || error == 3) throw new CommandUnavailableException("Wallpaper control panel is unavailable.");
                    throw;
                }
                catch (TimeoutException) {
                    // A busy listener is still online: launching another GUI would be wrong.
                    if (!WaitNamedPipe(@"\\.\pipe\" + name, 1)) {
                        int error = Marshal.GetLastWin32Error();
                        if (error == 2 || error == 3)
                            throw new CommandUnavailableException("Wallpaper control panel is unavailable.");
                        if (error != 121 && error != 231) throw new Win32Exception(error);
                    }
                    throw new TimeoutException("Wallpaper control panel is busy.");
                }
                uint session;
                if (!GetNamedPipeServerSessionId(client.SafePipeHandle, out session) || session != (uint)process.SessionId ||
                    !user.User.Equals(client.GetAccessControl().GetOwner(typeof(SecurityIdentifier))))
                    throw new UnauthorizedAccessException("Unexpected wallpaper control pipe owner or session.");
                WriteFrame(client, json, RequestLimit, clock, timeout);
                return ReadFrame(client, ResponseLimit, clock, timeout);
            }
        }
    }
}
'@ -ErrorAction Stop
}

function New-PrismCommandServer {
    param([guid]$ChannelId = [guid]::Empty)
    Initialize-PrismCommandTransport
    return [CodexPrism.CommandServer]::new($ChannelId)
}

function Invoke-PrismCommandPoll {
    param([Parameter(Mandatory)]$Server, [Parameter(Mandatory)][scriptblock]$Handler)
    $message = $Server.TakeRequest()
    if (-not $message -or $message.Cancelled) { return }
    try {
        if (-not $message.Json.TrimStart().StartsWith('{')) { throw 'Expected a JSON object.' }
        $request = ConvertFrom-Json -InputObject $message.Json -ErrorAction Stop
        $result = & $Handler $request $message
        if ($message.Deferred) { return }
        Complete-PrismCommand -Message $message -Result $result
    } catch {
        Complete-PrismCommand -Message $message -Result @{ok=$false; error=$_.Exception.GetBaseException().Message}
    }
}

function Complete-PrismCommand($Message, $Result) {
    if ($null -eq $Result) { throw 'Empty wallpaper control response.' }
    $reply = ConvertTo-Json -InputObject $Result -Depth 12 -Compress -ErrorAction Stop
    $message.Complete($reply)
}

function Close-PrismCommandServer {
    param([Parameter(Mandatory)]$Server)
    $Server.Dispose()
}

function Send-PrismCommand {
    param(
        [Parameter(Mandatory)][hashtable]$Request,
        [ValidateRange(100,60000)][int]$TimeoutMs = 8000,
        [ValidateRange(50,60000)][int]$ConnectTimeoutMs = 1000,
        [guid]$ChannelId = [guid]::Empty
    )
    Initialize-PrismCommandTransport
    $payload = ConvertTo-Json -InputObject $Request -Depth 12 -Compress -ErrorAction Stop
    $response = [CodexPrism.CommandServer]::Send($ChannelId, $payload, $TimeoutMs, $ConnectTimeoutMs)
    return (ConvertFrom-Json -InputObject $response -ErrorAction Stop)
}
