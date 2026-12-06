// Compile together with InstallerProxyCleanup.cs on Windows. No WinINet writes.
using System;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;

class InstallerProxyPolicyTest {
    static void Verify(bool ok) {
        if (!ok) throw new InvalidOperationException("installer proxy policy mismatch");
    }
    static void Main() {
        string self = Process.GetCurrentProcess().MainModule.FileName;
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        try {
            Verify(InstallerProxyCleanup.Listeners(port, self) == InstallerProxyCleanup.PortState.Owned);
            Verify(InstallerProxyCleanup.Listeners(port, self + ".other") == InstallerProxyCleanup.PortState.OtherOrUnknown);
        } finally { listener.Stop(); }
        Verify(InstallerProxyCleanup.Listeners(port, self) == InstallerProxyCleanup.PortState.Released);
        int flags;
        const string server = "127.0.0.1:27890";
        Verify(InstallerProxyCleanup.TryClearFlags(server, 14, server, 14, out flags) && flags == 13);
        Verify(!InstallerProxyCleanup.TryClearFlags(server, 6, server, 14, out flags));
        Verify(!InstallerProxyCleanup.TryClearFlags("127.0.0.1:17890", 14, server, 14, out flags));
        Verify(!InstallerProxyCleanup.TryClearFlags(server, 1, server, 1, out flags));
        foreach (string invalid in new[] { null, "proxy:80", "http=127.0.0.1:80", "127.0.0.1:65536" }) {
            Verify(InstallerProxyCleanup.Port(invalid) == 0);
        }
    }
}
