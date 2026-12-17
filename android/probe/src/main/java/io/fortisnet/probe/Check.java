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
        boolean defaultV4 = false, defaultV6 = false;
        for (RouteInfo route : link.getRoutes()) {
            if (route.getType() != RouteInfo.RTN_UNICAST) continue;
            if (route.getDestination().getAddress() instanceof Inet6Address) {
                if (!dual) return "UNEXPECTED_IPV6";
                if (route.isDefaultRoute()) defaultV6 = true;
            }
            if (route.isDefaultRoute() && route.getDestination().getAddress() instanceof Inet4Address)
                defaultV4 = true;
        }
        if (!defaultV4) return "MISSING_DEFAULT";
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
