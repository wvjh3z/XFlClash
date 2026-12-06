// Installer-only .NET Framework helper. Does not load Flutter or the VC++ CRT.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

internal static class InstallerProxyCleanup {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct RasEntry {
        public int size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 257)] public string name;
        public int flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 261)] public string phonebook;
    }
    [DllImport("rasapi32", CharSet = CharSet.Unicode)]
    static extern int RasEnumEntries(string reserved, string book, IntPtr entries, ref int size, out int count);
    [StructLayout(LayoutKind.Explicit)]
    struct OptionValue {
        [FieldOffset(0)] public int flags;
        [FieldOffset(0)] public IntPtr text;
        [FieldOffset(0)] long fileTime;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Option { public int key; public OptionValue value; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Options { public int size; public string connection; public int count, error; public IntPtr options; }
    [DllImport("wininet", CharSet = CharSet.Unicode)]
    static extern bool InternetQueryOption(IntPtr handle, int key, ref Options list, ref int size);
    [DllImport("wininet", CharSet = CharSet.Unicode)]
    static extern bool InternetSetOption(IntPtr handle, int key, ref Options list, int size);
    [DllImport("wininet", EntryPoint = "InternetSetOptionW")]
    static extern bool Notify(IntPtr handle, int key, IntPtr buffer, int size);
    [DllImport("kernel32")] static extern IntPtr GlobalFree(IntPtr pointer);
    [DllImport("iphlpapi")] static extern int GetExtendedTcpTable(IntPtr data, ref int size, bool sort, int family, int tableClass, int reserved);
    [DllImport("kernel32")] static extern SafeFileHandle OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(SafeFileHandle handle, int flags, StringBuilder path, ref int length);
    [DllImport("user32")] static extern IntPtr GetShellWindow();
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
    [DllImport("advapi32")] static extern bool OpenProcessToken(SafeFileHandle process, int access, out SafeFileHandle token);

    static IEnumerable<string> Connections() {
        yield return ""; // WinINet's default (LAN) connection
        int stride = Marshal.SizeOf(typeof(RasEntry)), size = stride, count;
        for (int i = 0; i < 3 && size >= stride && size <= 4194304; i++) {
            IntPtr buffer = Marshal.AllocHGlobal(size);
            try {
                Marshal.WriteInt32(buffer, stride);
                int status = RasEnumEntries(null, null, buffer, ref size, out count);
                if (status == 603) continue; // ERROR_BUFFER_TOO_SMALL
                if (status != 0) yield break;
                for (int n = 0; n < count; n++) {
                    var item = (RasEntry)Marshal.PtrToStructure(IntPtr.Add(buffer, n * stride), typeof(RasEntry));
                    yield return item.name;
                }
                yield break;
            } finally { Marshal.FreeHGlobal(buffer); }
        }
    }

    // A null expected server only reads. On apply, read again just before the
    // write and change only PROXY_TYPE_PROXY; preserve PAC and autodetect bits.
    static string Proxy(string connection, string expected, ref int flags) {
        int stride = Marshal.SizeOf(typeof(Option));
        var list = new Options { size = Marshal.SizeOf(typeof(Options)), count = 2,
            connection = connection == "" ? null : connection, options = Marshal.AllocHGlobal(2 * stride) };
        try {
            IntPtr second = IntPtr.Add(list.options, stride);
            Marshal.StructureToPtr(new Option {key = 1}, list.options, false);
            Marshal.StructureToPtr(new Option {key = 2}, second, false);
            int size = list.size;
            if (!InternetQueryOption(IntPtr.Zero, 75, ref list, ref size)) return null;
            var setting = (Option)Marshal.PtrToStructure(list.options, typeof(Option));
            IntPtr text = ((Option)Marshal.PtrToStructure(second, typeof(Option))).value.text;
            string server;
            try { server = Marshal.PtrToStringUni(text); }
            finally { if (text != IntPtr.Zero) GlobalFree(text); }
            if ((setting.value.flags & 2) == 0) return null;
            if (expected == null) { flags = setting.value.flags; return server; }
            if (!TryClearFlags(server, setting.value.flags, expected, flags, out setting.value.flags)) return null;
            list.count = 1;
            Marshal.StructureToPtr(setting, list.options, false);
            return InternetSetOption(IntPtr.Zero, 75, ref list, list.size) ? server : null;
        } finally { Marshal.FreeHGlobal(list.options); }
    }

    internal static int Port(string server) {
        const string prefix = "127.0.0.1:";
        int port;
        return server != null && server.StartsWith(prefix, StringComparison.Ordinal) &&
            int.TryParse(server.Substring(prefix.Length), NumberStyles.None, CultureInfo.InvariantCulture, out port) &&
            port > 0 && port <= 65535 ? port : 0;
    }

    internal static bool TryClearFlags(string current, int flags, string expected, int saved, out int updated) {
        updated = flags;
        if (Port(expected) == 0 || current != expected || flags != saved || (flags & 2) == 0) return false;
        updated = (flags & ~2) | 1;
        return true;
    }

    internal enum PortState { Released, Owned, OtherOrUnknown }

    // IPv4 MIB_TCPROW_OWNER_PID and IPv6 MIB_TCP6ROW_OWNER_PID have different
    // port offsets and strides. A failed query is never evidence of release.
    internal static PortState Listeners(int port, string core) {
        bool found = false;
        foreach (int family in new[] { 2, 23 }) {
            int size = 0;
            if (GetExtendedTcpTable(IntPtr.Zero, ref size, false, family, 3, 0) != 122 || size < 4) return PortState.OtherOrUnknown;
            IntPtr buffer = Marshal.AllocHGlobal(size);
            try {
                if (GetExtendedTcpTable(buffer, ref size, false, family, 3, 0) != 0) return PortState.OtherOrUnknown;
                int count = Marshal.ReadInt32(buffer), stride = family == 2 ? 24 : 56;
                for (int n = 0; n < count; n++) {
                    IntPtr row = IntPtr.Add(buffer, 4 + n * stride);
                    int offset = family == 2 ? 8 : 20;
                    if ((Marshal.ReadByte(row, offset) * 256 + Marshal.ReadByte(row, offset + 1)) != port) continue;
                    using (var process = OpenProcess(0x1000, false, Marshal.ReadInt32(row, stride - 4))) {
                        var path = new StringBuilder(32768);
                        int length = path.Capacity;
                        if (process.IsInvalid || !QueryFullProcessImageName(process, 0, path, ref length) ||
                            !String.Equals(path.ToString(), core, StringComparison.OrdinalIgnoreCase)) return PortState.OtherOrUnknown;
                        found = true;
                    }
                }
            } finally { Marshal.FreeHGlobal(buffer); }
        }
        return found ? PortState.Owned : PortState.Released;
    }

    static void Run(string action, string core, string snapshot) {
        // Use the interactive shell's user for WinINet, also with over-the-shoulder UAC.
        int pid;
        if (GetWindowThreadProcessId(GetShellWindow(), out pid) == 0) throw new InvalidOperationException();
        using (var shell = OpenProcess(0x1000, false, pid)) {
            SafeFileHandle token;
            if (shell.IsInvalid || !OpenProcessToken(shell, 10, out token)) throw new InvalidOperationException();
            using (token) {
                // Snapshot I/O uses the installer's private directory, not an elevated HKCU.
                using (var stream = new FileStream(snapshot, action == "capture" ? FileMode.Create : FileMode.Open,
                        action == "capture" ? FileAccess.Write : FileAccess.Read, FileShare.None))
                using (WindowsIdentity.Impersonate(token.DangerousGetHandle())) {
                    string sid;
                    using (var identity = WindowsIdentity.GetCurrent()) sid = identity.User.Value;
                    if (action == "capture") {
                        using (var writer = new BinaryWriter(stream)) {
                            writer.Write(sid);
                            foreach (string name in Connections()) {
                                int flags = 0;
                                string server = Proxy(name, null, ref flags);
                                int port = Port(server);
                                if (port == 0) continue;
                                // The Core may have been launched by the elevated Helper.
                                using (WindowsIdentity.Impersonate(IntPtr.Zero)) {
                                    if (Listeners(port, core) != PortState.Owned) continue;
                                }
                                writer.Write(name); writer.Write(server); writer.Write(flags);
                            }
                        }
                    } else {
                        using (var reader = new BinaryReader(stream)) {
                            if (reader.ReadString() != sid) return;
                            while (stream.Position < stream.Length) {
                                string name = reader.ReadString(), server = reader.ReadString();
                                int flags = reader.ReadInt32(), port = Port(server);
                                if (port == 0) continue;
                                for (int attempt = 0; attempt < 20; attempt++) {
                                    PortState state;
                                    using (WindowsIdentity.Impersonate(IntPtr.Zero)) state = Listeners(port, core);
                                    if (state == PortState.OtherOrUnknown) break;
                                    if (state == PortState.Released) {
                                        if (Proxy(name, server, ref flags) != null) {
                                            Notify(IntPtr.Zero, 39, IntPtr.Zero, 0);
                                            Notify(IntPtr.Zero, 37, IntPtr.Zero, 0);
                                        }
                                        break;
                                    }
                                    Thread.Sleep(100);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    static int Main(string[] args) {
        if (args.Length != 3 || (args[0] != "capture" && args[0] != "clear")) return 1;
        using (var deadline = new Timer(_ => Environment.Exit(2), null, 5000, Timeout.Infinite)) {
            try { Run(args[0], Path.GetFullPath(args[1]), args[2]); return 0; }
            catch (Exception) { return 1; } // Unknown state: leave the proxy alone.
        }
    }
}
