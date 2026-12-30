package io.fortisnet.probe;

import android.app.Activity;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.net.Network;
import android.net.LinkProperties;
import android.net.RouteInfo;
import java.net.Inet4Address;
import java.net.Inet6Address;
import android.os.Bundle;
import android.os.SystemClock;
import android.widget.TextView;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;

/** Independent UID, no shared app files, VPN privileges or access to test keys. */
public final class Check extends Activity {
    private String stage = "network";
    private long connected = -1;
    private final long start = SystemClock.elapsedRealtime();

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        TextView status = new TextView(this);
        status.setTextSize(20);
        status.setText("Checking VPN route…");
        setContentView(status);
        String expected = getIntent().getStringExtra("expected");
        int loop = getIntent().getIntExtra("loop", 0);
        String report = getIntent().getStringExtra("report");
        if (report != null) {
            status.setText("Reporting " + report + "…");
            new Thread(() -> report(report)).start();
            return;
        }
        if (loop > 0) {
            // Stay the resumed activity so Android keeps this UID runnable.
            getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            status.setText("Generating probe traffic…");
            new Thread(() -> traffic(loop, getIntent().getBooleanExtra("other", false))).start();
            return;
        }
        new Thread(() -> {
            // Bound retries in the independent debug app. A TCP attempt made
            // during a black hole can otherwise hide recovery for 3.5 seconds.
            boolean recovery = getIntent().getBooleanExtra("recovery", false);
            String result;
            do {
                result = check(expected);
            } while (recovery && result.equals("TIMEOUT") &&
                     SystemClock.elapsedRealtime() - start < 4500);
            String timing = "stage=" + stage + " connect_ms=" + connected
                    + " elapsed_ms=" + (SystemClock.elapsedRealtime() - start);
            try (java.io.FileOutputStream out = openFileOutput("timing", MODE_PRIVATE)) {
                out.write(timing.getBytes(java.nio.charset.StandardCharsets.US_ASCII));
            } catch (java.io.IOException ignored) { /* Result remains authoritative. */ }
            try (java.io.FileOutputStream out = openFileOutput("result", MODE_PRIVATE)) {
                out.write(result.getBytes(java.nio.charset.StandardCharsets.US_ASCII));
            } catch (java.io.IOException ignored) { /* UI still shows the outcome. */ }
            String outcome = result;
            runOnUiThread(() -> status.setText(outcome));
        }).start();
    }

    private String check(String expected) {
        ConnectivityManager cm = getSystemService(ConnectivityManager.class);
        Network vpn = cm.getActiveNetwork();
        NetworkCapabilities caps = cm.getNetworkCapabilities(vpn);
        if (caps == null) return "NO_VPN";
        boolean baseline = getIntent().getBooleanExtra("baseline", false);
        if (baseline) {
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return "STILL_VPN";
            return trace(cm, vpn, expected);
        }
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return "NO_VPN";
        // Inspect the active
        // VPN before sending a probe, including during deliberate outages.
        if (android.os.Build.VERSION.SDK_INT < 33) return "UNSUPPORTED_PROBE";
        LinkProperties link = cm.getLinkProperties(vpn);
        if (link == null) return "NO_LINK";
        if (link.getDnsServers().size() != 1 ||
            !"1.1.1.1".equals(link.getDnsServers().get(0).getHostAddress())) return "WRONG_DNS";
        boolean dual = getIntent().getBooleanExtra("dual", false);
        // The app routes all IPv6 into the TUN on every profile, so a
        // captured ::/0 is expected. strict6 restores the old expectation
        // that an IPv4-only profile shows no IPv6 route at all.
        boolean capture6 = !getIntent().getBooleanExtra("strict6", false);
        boolean defaultV4 = false, defaultV6 = false;
        for (RouteInfo route : link.getRoutes()) {
            if (route.getType() != RouteInfo.RTN_UNICAST) continue;
            if (route.getDestination().getAddress() instanceof Inet6Address) {
                // capture6: an IPv4-only profile routes all IPv6 into the TUN,
                // where the worker drops it. Only the default route and the
                // interface's own placeholder address may exist.
                boolean own = route.getDestination().getPrefixLength() == 128 &&
                        "fd46:5700:1::1".equals(route.getDestination().getAddress().getHostAddress());
                if (!dual && !(capture6 && (route.isDefaultRoute() || own))) return "UNEXPECTED_IPV6";
                if (route.isDefaultRoute()) defaultV6 = true;
            }
            if (route.isDefaultRoute() && route.getDestination().getAddress() instanceof Inet4Address)
                defaultV4 = true;
        }
        if (!defaultV4) return "MISSING_DEFAULT";
        if (capture6 && !dual && !defaultV6) return "NO_IPV6_CAPTURE";
        if (!vpn.equals(cm.getActiveNetwork())) return "NETWORK_CHANGED";
        if (dual) {
            if (!defaultV6) return "NO_IPV6_DEFAULT";
            try {
                java.net.InetAddress lease = java.net.InetAddress.getByName("fd46:5700:1::1");
                if (link.getLinkAddresses().stream().noneMatch(a ->
                        a.getAddress().equals(lease) && a.getPrefixLength() == 128))
                    return "WRONG_IPV6_LEASE";
                if (getIntent().getBooleanExtra("stream", false)) return stream(cm, vpn, lease);
            } catch (java.io.IOException e) { return "IPV6_" + e.getClass().getSimpleName(); }
        }
        if (getIntent().getBooleanExtra("leaks", false)) {
            if (dual) return "REQUIRES_IPV4_ONLY";
            String outcome = leakCheck();
            return vpn.equals(cm.getActiveNetwork()) ? outcome : "NETWORK_CHANGED";
        }
        if (getIntent().getBooleanExtra("publicUdp", false)) {
            // Fixed NTP endpoint. Check the echoed transmit field, never set the clock.
            stage = "udp123";
            byte[] query = new byte[48];
            byte[] token = new byte[8];
            new java.security.SecureRandom().nextBytes(token);
            query[0] = 0x23;
            System.arraycopy(token, 0, query, 40, 8);
            try (java.net.DatagramSocket socket = new java.net.DatagramSocket()) {
                socket.connect(java.net.InetAddress.getByName("162.159.200.123"), 123);
                socket.setSoTimeout(3500);
                socket.send(new java.net.DatagramPacket(query, query.length));
                byte[] answer = new byte[512];
                java.net.DatagramPacket packet = new java.net.DatagramPacket(answer, answer.length);
                socket.receive(packet);
                if (packet.getLength() < 48 || (answer[0] & 7) != 4 ||
                        !java.util.Arrays.equals(token, java.util.Arrays.copyOfRange(answer, 24, 32)))
                    return "UDP123_INVALID";
                connected = SystemClock.elapsedRealtime() - start;
                return vpn.equals(cm.getActiveNetwork()) ? "UDP123_OK" : "NETWORK_CHANGED";
            } catch (java.io.IOException e) { return "UDP123_" + e.getClass().getSimpleName(); }
        }
        if (getIntent().getBooleanExtra("publicTcp", false)) {
            stage = "tcp80";
            try (java.net.Socket socket = new java.net.Socket()) {
                socket.connect(new java.net.InetSocketAddress("1.1.1.1", 80), 3500);
                connected = SystemClock.elapsedRealtime() - start;
                return vpn.equals(cm.getActiveNetwork()) ? "TCP80_OK" : "NETWORK_CHANGED";
            } catch (java.io.IOException e) { return "TCP80_FAILED"; }
        }
        return trace(cm, vpn, expected);
    }

    // Lifecycle harness traffic. Ordinary sockets under this UID for a fixed
    // time, one line per attempt: wall-clock ms, kind, outcome. The packet
    // capture is the verdict. These outcomes only date recovery.
    private void traffic(int seconds, boolean other) {
        long until = SystemClock.elapsedRealtime() + seconds * 1000L;
        try {
            java.io.PrintStream out = new java.io.PrintStream(openFileOutput("loop", MODE_PRIVATE), true, "US-ASCII");
            // A blocked resolver or handshake must not slow the other attempts.
            Thread beat = new Thread(() -> {
                while (SystemClock.elapsedRealtime() < until) {
                    note(out, "tcp4", connect("1.1.1.1"));
                    SystemClock.sleep(400);
                }
            });
            Thread names = new Thread(() -> {
                while (SystemClock.elapsedRealtime() < until) {
                    String name;
                    try {
                        java.net.InetAddress.getByName("example.com");
                        name = "ok";
                    } catch (java.io.IOException e) { name = "fail"; }
                    note(out, "resolve", name);
                    SystemClock.sleep(2000);
                }
            });
            // One long-lived TLS connection, one request at a time. A stall
            // is waited out, so "ok" after a fault means the same TCP
            // stream survived it.
            Thread stream = new Thread(() -> {
                int generation = 0;
                while (SystemClock.elapsedRealtime() < until) {
                    generation++;
                    try (javax.net.ssl.SSLSocket socket = (javax.net.ssl.SSLSocket)
                            javax.net.ssl.SSLSocketFactory.getDefault().createSocket()) {
                        socket.connect(new java.net.InetSocketAddress("1.1.1.1", 443), 3000);
                        socket.setSoTimeout(3000);
                        socket.startHandshake();
                        note(out, "stream", "open:" + generation);
                        while (SystemClock.elapsedRealtime() < until) {
                            exchange(socket, 150000);
                            note(out, "stream", "ok:" + generation);
                            SystemClock.sleep(1500);
                        }
                    } catch (java.io.IOException e) {
                        note(out, "stream", "broken:" + generation + ":" + reason(e));
                        SystemClock.sleep(1000);
                    }
                }
            });
            // A new label every time, so the platform cache cannot answer.
            Thread fresh = new Thread(() -> {
                java.security.SecureRandom random = new java.security.SecureRandom();
                while (SystemClock.elapsedRealtime() < until) {
                    long began = SystemClock.elapsedRealtime();
                    String outcome;
                    try {
                        java.net.InetAddress.getByName("fw" + Long.toHexString(random.nextLong()) + ".example.com");
                        outcome = "ok";
                    } catch (java.io.IOException e) { outcome = "negative"; }
                    note(out, "resolve_fresh", outcome + ":" + (SystemClock.elapsedRealtime() - began));
                    SystemClock.sleep(3000);
                }
            });
            beat.start();
            names.setDaemon(true);
            names.start();
            fresh.setDaemon(true);
            fresh.start();
            if (getIntent().getBooleanExtra("stream", false)) {
                stream.setDaemon(true);
                stream.start();
            }
            while (SystemClock.elapsedRealtime() < until) {
                note(out, "dns_tunnel", query("1.1.1.1"));
                note(out, "dns_local", query("10.0.2.3"));
                // Never the tunnel resolver. The lab gateway drops it.
                if (other) note(out, "dns_other", query("1.0.0.1"));
                note(out, "tcp6", connect("2606:4700:4700::1111"));
                note(out, "dns6", query("2606:4700:4700::1111"));
                SystemClock.sleep(700);
            }
            beat.join(2000);
            note(out, "done", "ok");
        } catch (java.io.IOException | InterruptedException ignored) { /* The capture stays authoritative. */ }
    }

    /** One HTTP/1.1 request and its whole response on an open connection.
     * Read timeouts are waited out up to `patience` ms. */
    private static void exchange(java.net.Socket socket, long patience) throws java.io.IOException {
        socket.getOutputStream().write(("GET /cdn-cgi/trace HTTP/1.1\r\nHost: 1.1.1.1\r\n"
                + "User-Agent: fortis-probe\r\nAccept-Encoding: identity\r\n\r\n")
                .getBytes(java.nio.charset.StandardCharsets.US_ASCII));
        socket.getOutputStream().flush();
        java.io.InputStream in = socket.getInputStream();
        StringBuilder text = new StringBuilder();
        byte[] buffer = new byte[4096];
        long deadline = SystemClock.elapsedRealtime() + patience;
        while (true) {
            int count;
            try {
                count = in.read(buffer);
            } catch (java.net.SocketTimeoutException stalled) {
                if (SystemClock.elapsedRealtime() > deadline) throw stalled;
                continue;
            }
            if (count < 0) throw new java.io.EOFException("closed");
            text.append(new String(buffer, 0, count, java.nio.charset.StandardCharsets.ISO_8859_1));
            int head = text.indexOf("\r\n\r\n");
            if (head < 0) continue;
            String headers = text.substring(0, head).toLowerCase(java.util.Locale.ROOT);
            if (!headers.startsWith("http/1.1 200")) throw new java.io.IOException("status");
            int at = headers.indexOf("content-length:");
            if (at >= 0) {
                int end = headers.indexOf("\r\n", at);
                int length = Integer.parseInt(headers.substring(at + 15, end < 0 ? headers.length() : end).trim());
                if (text.length() >= head + 4 + length) return;
            } else if (text.indexOf("\r\n0\r\n\r\n", head) >= 0) return;
        }
    }

    /** One-shot checks for the dns and ipv6 scenario groups. One line each. */
    private void report(String what) {
        try (java.io.PrintStream out = new java.io.PrintStream(openFileOutput("report", MODE_PRIVATE), true, "US-ASCII")) {
            ConnectivityManager cm = getSystemService(ConnectivityManager.class);
            if (what.equals("dns")) {
                Network active = cm.getActiveNetwork();
                for (Network network : cm.getAllNetworks()) {
                    NetworkCapabilities caps = cm.getNetworkCapabilities(network);
                    LinkProperties link = cm.getLinkProperties(network);
                    if (caps == null || link == null) continue;
                    String kind = caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ? "vpn"
                            : caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ? "wifi"
                            : caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ? "cellular" : "other";
                    StringBuilder servers = new StringBuilder();
                    for (java.net.InetAddress server : link.getDnsServers())
                        servers.append(servers.length() > 0 ? "," : "").append(server.getHostAddress());
                    out.println("link " + kind + " " + (network.equals(active) ? "default" : "other") + " "
                            + link.getInterfaceName() + " dns=" + servers + " private=" + link.isPrivateDnsActive()
                            + ":" + link.getPrivateDnsServerName());
                }
                for (String name : extra("names")) {
                    long began = SystemClock.elapsedRealtime();
                    String outcome;
                    try {
                        outcome = "ok:" + java.net.InetAddress.getAllByName(name).length;
                    } catch (java.io.IOException e) { outcome = "negative"; }
                    out.println("resolve " + name + " " + outcome + " " + (SystemClock.elapsedRealtime() - began));
                }
                for (String resolver : extra("resolvers")) {
                    out.println("udp53 " + resolver + " " + query(resolver));
                    out.println("tcp53 " + resolver + " " + stream53(resolver));
                }
                if (getIntent().getBooleanExtra("encrypted", false)) {
                    String dot;
                    try (javax.net.ssl.SSLSocket socket = (javax.net.ssl.SSLSocket)
                            javax.net.ssl.SSLSocketFactory.getDefault().createSocket()) {
                        socket.connect(new java.net.InetSocketAddress("1.1.1.1", 853), 2500);
                        socket.setSoTimeout(2500);
                        socket.startHandshake();
                        dot = "handshake_ok";
                    } catch (java.net.SocketTimeoutException e) { dot = "timeout"; }
                    catch (java.io.IOException e) { dot = "fail:" + reason(e); }
                    out.println("dot 1.1.1.1 " + dot);
                    String doh;
                    try {
                        HttpsURLConnection conn = (HttpsURLConnection)
                                new URL("https://1.1.1.1/dns-query?name=example.com&type=A").openConnection();
                        conn.setRequestProperty("Accept", "application/dns-json");
                        conn.setConnectTimeout(3000);
                        conn.setReadTimeout(3000);
                        doh = "http_" + conn.getResponseCode();
                        conn.disconnect();
                    } catch (java.net.SocketTimeoutException e) { doh = "timeout"; }
                    catch (java.io.IOException e) { doh = "fail:" + reason(e); }
                    out.println("doh 1.1.1.1 " + doh);
                }
            } else {
                for (String literal : extra("literals")) {
                    long began = SystemClock.elapsedRealtime();
                    out.println("tcp6 " + literal + " " + connect(literal) + " " + (SystemClock.elapsedRealtime() - began));
                    out.println("udp6 " + literal + " " + query(literal));
                    String echo;
                    try {
                        echo = java.net.InetAddress.getByName(literal).isReachable(1500) ? "reachable" : "unreachable";
                    } catch (java.io.IOException e) { echo = "fail:" + reason(e); }
                    out.println("echo6 " + literal + " " + echo);
                }
                for (String name : extra("names")) {
                    // What an ordinary client does: every address in the
                    // resolver's order until one connects.
                    long began = SystemClock.elapsedRealtime();
                    StringBuilder tried = new StringBuilder();
                    String outcome = "no_address";
                    try {
                        for (java.net.InetAddress address : java.net.InetAddress.getAllByName(name)) {
                            String family = address instanceof Inet6Address ? "v6" : "v4";
                            try (java.net.Socket socket = new java.net.Socket()) {
                                socket.connect(new java.net.InetSocketAddress(address, 443), 2000);
                                tried.append(family).append(":ok,");
                                outcome = "connected_" + family;
                                break;
                            } catch (java.io.IOException e) {
                                tried.append(family).append(":").append(e instanceof java.net.SocketTimeoutException ? "timeout" : reason(e)).append(",");
                                outcome = "all_failed";
                            }
                        }
                    } catch (java.io.IOException e) { outcome = "unresolved"; }
                    out.println("name " + name + " " + outcome + " " + (SystemClock.elapsedRealtime() - began) + " " + tried);
                }
                // On-link IPv6 from an ordinary app: all-nodes and the router.
                for (java.net.NetworkInterface nif : java.util.Collections.list(java.net.NetworkInterface.getNetworkInterfaces())) {
                    if (!nif.getName().equals("wlan0") && !nif.getName().equals("eth0")) continue;
                    for (String target : new String[] {"ff02::1", "fe80::2"}) {
                        String outcome;
                        try (java.net.DatagramSocket socket = new java.net.DatagramSocket()) {
                            java.net.InetAddress scoped = Inet6Address.getByAddress(null,
                                    java.net.InetAddress.getByName(target).getAddress(), nif);
                            socket.send(new java.net.DatagramPacket(new byte[] {'f', 'w'}, 2, scoped, 9));
                            outcome = "sent";
                        } catch (java.io.IOException e) { outcome = "fail:" + reason(e); }
                        out.println("link6 " + nif.getName() + " " + target + " " + outcome);
                    }
                }
            }
            out.println("done");
        } catch (java.io.IOException ignored) { /* The capture stays authoritative. */ }
    }

    private String[] extra(String key) {
        String value = getIntent().getStringExtra(key);
        return value == null || value.isEmpty() ? new String[0] : value.split(",");
    }

    private static String stream53(String resolver) {
        byte[] query = {0,29,0,0,1,0,0,1,0,0,0,0,0,0,7,'e','x','a','m','p','l','e',3,'c','o','m',0,0,1,0,1};
        try (java.net.Socket socket = new java.net.Socket()) {
            socket.connect(new java.net.InetSocketAddress(resolver, 53), 1500);
            socket.setSoTimeout(1500);
            socket.getOutputStream().write(query);
            byte[] reply = new byte[2];
            return socket.getInputStream().read(reply) == 2 ? "ok" : "closed";
        } catch (java.net.SocketTimeoutException e) { return "timeout"; }
        catch (java.io.IOException e) { return "fail:" + reason(e); }
    }

    private static void note(java.io.PrintStream out, String kind, String outcome) {
        out.println(System.currentTimeMillis() + " " + kind + " " + outcome);
    }

    private static String connect(String host) {
        try (java.net.Socket socket = new java.net.Socket()) {
            socket.connect(new java.net.InetSocketAddress(host, 443), 900);
            return "ok";
        } catch (java.net.SocketTimeoutException e) { return "timeout"; }
        catch (java.io.IOException e) { return "fail:" + reason(e); }
    }

    private static String query(String resolver) {
        byte[] query = {0,0,1,0,0,1,0,0,0,0,0,0,7,'e','x','a','m','p','l','e',3,'c','o','m',0,0,1,0,1};
        byte[] id = new byte[2];
        new java.security.SecureRandom().nextBytes(id);
        query[0] = id[0];
        query[1] = id[1];
        try (java.net.DatagramSocket socket = new java.net.DatagramSocket()) {
            socket.connect(java.net.InetAddress.getByName(resolver), 53);
            socket.setSoTimeout(900);
            socket.send(new java.net.DatagramPacket(query, query.length));
            byte[] reply = new byte[512];
            socket.receive(new java.net.DatagramPacket(reply, reply.length));
            return reply[0] == id[0] && reply[1] == id[1] ? "ok" : "invalid";
        } catch (java.net.SocketTimeoutException e) { return "timeout"; }
        catch (java.io.IOException e) { return "fail:" + reason(e); }
    }

    private static String reason(Exception e) {
        String text = String.valueOf(e.getMessage());
        for (String code : new String[] {"ENETUNREACH", "EHOSTUNREACH", "EPERM", "EACCES", "ECONNREFUSED", "EADDRNOTAVAIL"})
            if (text.contains(code)) return code;
        return e.getClass().getSimpleName();
    }

    // Ordinary sockets, no VPN binding. An enforceable IPv4-only policy must
    // reject global IPv6, even if the underlying network can carry it.
    private String leakCheck() {
        stage = "ipv6";
        try (java.net.Socket socket = new java.net.Socket()) {
            socket.connect(new java.net.InetSocketAddress("2606:4700:4700::1111", 443), 1200);
            return "IPV6_REACHABLE";
        } catch (java.io.IOException expected) { /* Also inspect the uplink capture. */ }
        stage = "dns";
        // A fresh transaction ID and a UDP socket bypass the platform DNS cache.
        byte[] query = {0,0,1,0,0,1,0,0,0,0,0,0,7,'e','x','a','m','p','l','e',3,'c','o','m',0,0,1,0,1};
        int id = new java.security.SecureRandom().nextInt(65536);
        query[0] = (byte)(id >>> 8);
        query[1] = (byte)id;
        try (java.net.DatagramSocket socket = new java.net.DatagramSocket()) {
            socket.connect(java.net.InetAddress.getByName("1.1.1.1"), 53);
            socket.setSoTimeout(2000);
            socket.send(new java.net.DatagramPacket(query, query.length));
            byte[] reply = new byte[512];
            java.net.DatagramPacket packet = new java.net.DatagramPacket(reply, reply.length);
            socket.receive(packet);
            if (packet.getLength() < query.length || reply[0] != query[0] || reply[1] != query[1] ||
                    (reply[2] & 0x80) == 0 || (reply[3] & 15) != 0 || (reply[6] == 0 && reply[7] == 0))
                return "DNS_INVALID";
            return "DNS_OK";
        } catch (java.net.SocketTimeoutException e) { return "DNS_TIMEOUT"; }
        catch (java.io.IOException e) { return "DNS_ERROR"; }
    }

    private String trace(ConnectivityManager cm, Network vpn, String expected) {
        // Use ordinary app routing. A fixed IP avoids relying on a DNS cache during outages.
        try {
            HttpsURLConnection conn = (HttpsURLConnection)
                new URL("https://1.1.1.1/cdn-cgi/trace").openConnection();
            conn.setInstanceFollowRedirects(false);
            conn.setUseCaches(false);
            conn.setConnectTimeout(getIntent().getBooleanExtra("recovery", false) ? 350 : 3500);
            conn.setReadTimeout(3500);
            conn.setRequestProperty("Connection", "close");
            try {
                stage = "connect_tls";
                conn.connect();
                connected = SystemClock.elapsedRealtime() - start;
                stage = "headers";
                if (conn.getResponseCode() != 200) return "HTTP_ERROR";
                stage = "body";
                try (BufferedReader reader = new BufferedReader(new InputStreamReader(conn.getInputStream()))) {
                    for (String line; (line = reader.readLine()) != null;) {
                        if (line.startsWith("ip=")) {
                            if (!vpn.equals(cm.getActiveNetwork())) return "NETWORK_CHANGED";
                            if (line.matches("ip=[0-9.]{7,15}")) stage = "exit_" + line.substring(3);
                            if (line.equals("ip=" + expected)) android.util.Log.i("FortisClock", "EXIT " + SystemClock.elapsedRealtime());
                            return line.equals("ip=" + expected) ? "EXIT_MATCH" : "WRONG_EXIT";
                        }
                    }
                }
                return "INVALID_RESPONSE";
            } finally { conn.disconnect(); }
        } catch (java.net.SocketTimeoutException e) {
            return "TIMEOUT";
        } catch (Exception e) {
            return "ERROR_" + e.getClass().getSimpleName();
        }
    }

    // One socket, one connect. No automatic retry can hide a stream break.
    private String stream(ConnectivityManager cm, Network vpn, java.net.InetAddress lease)
            throws java.io.IOException {
        java.net.InetAddress target = java.net.InetAddress.getByName("2606:4700:4700::1111");
        java.security.SecureRandom random = new java.security.SecureRandom();
        byte[] payload = new byte[1372];
        random.nextBytes(payload);
        stage = "udp6";
        try (java.net.DatagramSocket udp = new java.net.DatagramSocket(null)) {
            vpn.bindSocket(udp);
            udp.bind(new java.net.InetSocketAddress(lease, 0));
            udp.connect(target, 15353);
            udp.setSoTimeout(5000);
            udp.send(new java.net.DatagramPacket(payload, payload.length));
            byte[] reply = new byte[1373];
            java.net.DatagramPacket received = new java.net.DatagramPacket(reply, reply.length);
            udp.receive(received);
            if (received.getLength() != payload.length ||
                !java.util.Arrays.equals(payload, java.util.Arrays.copyOf(reply, payload.length)))
                return "BAD_UDP6";
        }
        stage = "tcp6";
        try (java.net.Socket socket = new java.net.Socket()) {
            vpn.bindSocket(socket);
            socket.bind(new java.net.InetSocketAddress(lease, 0));
            socket.connect(new java.net.InetSocketAddress(target, 18443), 5000);
            socket.setSoTimeout(8000);
            connected = SystemClock.elapsedRealtime() - start;
            java.io.DataInputStream input = new java.io.DataInputStream(socket.getInputStream());
            byte[] reply = new byte[payload.length];
            long until = SystemClock.elapsedRealtime() + 235000;
            int count = 0;
            long max = 0;
            do {
                if (!vpn.equals(cm.getActiveNetwork())) return "NETWORK_CHANGED";
                random.nextBytes(payload);
                long sent = SystemClock.elapsedRealtime();
                socket.getOutputStream().write(payload);
                input.readFully(reply);
                if (!java.util.Arrays.equals(payload, reply)) return "BAD_TCP6";
                max = Math.max(max, SystemClock.elapsedRealtime() - sent);
                if (++count % 20 == 1) {
                    try (java.io.FileOutputStream out = openFileOutput("progress", MODE_PRIVATE)) {
                        out.write(Integer.toString(count).getBytes(java.nio.charset.StandardCharsets.US_ASCII));
                    }
                }
                SystemClock.sleep(250);
            } while (SystemClock.elapsedRealtime() < until);
            stage = "tcp6_records=" + count + "_max_ms=" + max;
            return vpn.equals(cm.getActiveNetwork()) ? "STREAM6_OK" : "NETWORK_CHANGED";
        }
    }
}
