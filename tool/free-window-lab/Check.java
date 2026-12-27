package io.fortisnet.probe;

import android.app.Activity;
import android.os.Bundle;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.io.FileOutputStream;

// The emulator's 10.0.2.2 points at the host loopback socket. A different
// Android UID checks that the VPN route really blocks ordinary apps.
public final class Check extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        int port = getIntent().getIntExtra("port", 0);
        new Thread(() -> {
            String outcome = "blocked";
            try (Socket socket = new Socket()) {
                socket.connect(new InetSocketAddress("10.0.2.2", port), 900);
                socket.setSoTimeout(900);
                if (socket.getInputStream().read() == 42) outcome = "open";
            } catch (java.io.IOException ignored) {}
            try (FileOutputStream file = openFileOutput("result", MODE_PRIVATE)) {
                file.write(outcome.getBytes());
            } catch (java.io.IOException e) { throw new IllegalStateException(e); }
            runOnUiThread(this::finish);
        }).start();
    }
}
