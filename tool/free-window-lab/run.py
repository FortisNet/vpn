"""Short real VpnService tests. Only a fresh FortisLab API 35 emulator."""
import base64
import json
import os
from pathlib import Path
import shutil
import socketserver
import subprocess
import tempfile
import threading
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SDK = Path(os.environ.get("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
APP = "io.fortisnet.vpn"
PROBE = "io.fortisnet.probe"
SERIAL = "emulator-5584"
os.environ["PATH"] = os.pathsep.join(str(SDK / part) for part in
    ("platform-tools", "emulator", "cmdline-tools/latest/bin")) + os.pathsep + os.environ["PATH"]
os.environ.setdefault("JAVA_HOME", "/Applications/Android Studio.app/Contents/jbr/Contents/Home")


def run(*args, **kwargs):
    return subprocess.check_output(args, timeout=kwargs.pop("timeout", 30), **kwargs).decode().strip()


def adb(*args, **kwargs):
    return run("adb", "-s", SERIAL, *args, **kwargs)


def shell(*args, **kwargs):
    return adb("shell", *args, **kwargs)


def wait_for(check, seconds=10):
    limit = time.monotonic() + seconds
    while not check():
        if time.monotonic() > limit:
            raise RuntimeError(f"Timed out waiting for {check.__name__}")
        time.sleep(.15)


def build(tmp):
    # Never edit the installed app, build settings or production durations.
    shutil.copytree(ROOT / "android", tmp / "android",
                    ignore=shutil.ignore_patterns("build", ".gradle", ".kotlin", "*.jks", "key.properties"))
    for name in ("pubspec.yaml", "pubspec.lock", ".flutter-plugins-dependencies"):
        shutil.copy(ROOT / name, tmp)
    (tmp / "lib").mkdir()
    (tmp / "lib/main.dart").write_text("void main() {}\n")
    shutil.copytree(ROOT / "assets", tmp / "assets")
    run("flutter", "pub", "get", "--offline", cwd=tmp, timeout=120)
    src = tmp / "android/app/src/main/kotlin/io/fortisnet/vpn"
    shutil.copy(HERE / "MainActivity.kt", src)
    shutil.copy(HERE / "Check.java", tmp / "android/probe/src/main/java/io/fortisnet/probe")
    # Stub the account transport at the HTTP boundary. All credential reads,
    # Keystore writes, worker retries, TUN handling and timers are real.
    # Record only the loopback destinations in this disposable build.
    # Observe real worker attempts without replacing the handshake or retry policy.
    service = src / "FortisService.kt"
    launch = "                            val (dir, key) = try"
    text = service.read_text()
    if text.count(launch) != 1:
        raise RuntimeError("Unexpected worker launch")
    trace = '                            java.io.File(filesDir, "attempts").appendText(target.gateway + " ")'
    service.write_text(text.replace(launch, trace + "\n" + launch))
    managed = src / "ManagedDevice.kt"
    original = managed.read_text()
    gate = "val url = when (path) {"
    if original.count(gate) != 1:
        raise RuntimeError("Unexpected HTTP implementation")
    managed.write_text(original.replace(gate, 'if (path == "renew") throw AccessRejected()\n        ' + gate))
    if not (tmp / "android/app/src/main/jniLibs/arm64-v8a/libfortis_client.so").exists():
        raise RuntimeError("Run sh tool/build-android-wire.sh first")
    subprocess.run(["./gradlew", "--offline", ":app:assembleDebug", ":probe:assembleDebug",
                    "-x", "buildFortisWireNative", "-Ptarget-platform=android-arm64"],
                   cwd=tmp / "android", check=True, timeout=480)


class LocalEndpoint(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.sendall(b"*")


def step(name):
    shell("am", "start", "-W", "-n", APP + "/.MainActivity", "--es", "step", name)


def read_probe(port):
    shell("run-as", PROBE, "rm", "-f", "files/result")
    shell("am", "start", "-W", "-n", PROBE + "/.Check", "--ei", "port", str(port))
    def result_ready():
        return shell("run-as", PROBE, "sh", "-c", "'test -s files/result && echo yes || echo no'") == "yes"
    wait_for(result_ready)
    return shell("run-as", PROBE, "cat", "files/result")


def probe(port, expected):
    # Android can remove tun0 before it finishes restoring the default
    # network. Measure that interval. Never retry an unexpected open socket.
    started = time.monotonic()
    actual = read_probe(port)
    if actual == "blocked" and expected == "open" and not route():
        print("TCP still blocked at first check after route removal", flush=True)
        while actual == "blocked" and time.monotonic() - started < 3:
            if route():
                raise RuntimeError("VPN returned during TCP restoration")
            actual = read_probe(port)
        elapsed = time.monotonic() - started
        print(f"TCP restoration check after {elapsed:.2f}s", flush=True)
        if elapsed > 4:
            raise RuntimeError("TCP restoration exceeded four seconds")
    if actual != expected:
        raise RuntimeError(f"Independent app expected {expected}, got {actual}")


def route():
    return "tun0" in shell("ls", "/sys/class/net").splitlines()


def profile(tmp):
    step("key")
    public = shell("run-as", APP, "cat", "files/public")
    run("openssl", "pkey", "-pubin", "-inform", "DER", "-out", "device.pem",
        input=base64.b64decode(public), cwd=tmp)
    run("openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
        "-nodes", "-subj", "/CN=FortisLab", "-days", "1", "-addext", "basicConstraints=critical,CA:TRUE",
        "-keyout", "key.pem", "-out", "ca.pem", cwd=tmp)
    for name in ("client", "server", "standby"):
        run("openssl", "x509", "-new", "-force_pubkey", "device.pem", "-CA", "ca.pem",
            "-CAkey", "key.pem", "-subj", "/CN=" + name, "-days", "1", "-out", name + ".pem", cwd=tmp)
    def cert(name):
        return "".join((tmp / (name + ".pem")).read_text().splitlines()[1:-1])
    return dict(slot=29, jwt="fixture.local.only", ca=cert("ca"), client=cert("client"),
                servers={"127.0.0.1": cert("server"), "127.0.0.2": cert("standby")},
                gateways=["127.0.0.1"])


def exercise(tmp, port):
    adb("install", str(tmp / "build/app/outputs/apk/debug/app-debug.apk"))
    adb("install", str(tmp / "build/probe/outputs/apk/debug/probe-debug.apk"))
    shell("appops", "set", APP, "ACTIVATE_VPN", "allow")
    shell("pm", "grant", APP, "android.permission.POST_NOTIFICATIONS")
    fixture = profile(tmp)
    # Network validation on a cold Play image can lag boot completion.
    for attempt in range(5):
        try:
            probe(port, "open")
            break
        except RuntimeError:
            if attempt == 4:
                raise
            time.sleep(1)
    print("PASS independent TCP before VPN start", flush=True)

    def start(seconds, paid=False, credential=None, delivery_delay=0, alternate=False):
        now = int(shell("date", "+%s"))
        data = dict(fixture, id=os.urandom(16).hex(), expires=now + (credential or seconds))
        if not paid:
            data.update(freeUntil=now + seconds, freeRemainingMs=seconds * 1000)
        # Model a challenge delivered immediately, then delay bind. Use
        # the same Dart clock calculation as Connect, before installation.
        if delivery_delay:
            time.sleep(delivery_delay)
            data["freeRemainingMs"] = int(run("dart", str(HERE / "delivery.dart"),
                                               str(seconds), str(delivery_delay)))
        payload = json.dumps(data).encode()
        shell("run-as", APP, "sh", "-c", "'cat > files/fixture'", input=payload)
        if shell("run-as", APP, "cat", "files/fixture") != payload.decode():
            raise RuntimeError("Fixture transfer failed")
        start_at = time.monotonic()
        step("paid" if paid else "alternate" if alternate else "start")
        wait_for(route)
        return start_at

    # Denied renewal and a short credential cannot release a longer window.
    # The explicit selection is pinned but unconfirmed. A stale service
    # equality check used to reject the confirmed alternative before TUN setup.
    t = start(12, credential=4, alternate=True)
    print("PASS unconfirmed pinned selection allowed service startup", flush=True)
    time.sleep(5)
    attempts = shell("run-as", APP, "cat", "files/attempts").split()
    if attempts != ["127.0.0.1", "127.0.0.2"]:
        raise RuntimeError("Expected confirmed endpoint then one alternate on closed UDP ports")
    print("PASS first handshake refused, tried the other pin exactly once", flush=True)
    if not route():
        raise RuntimeError("Route lost at early credential expiry")
    probe(port, "blocked")
    wait_for(lambda: not route(), 18)
    elapsed = time.monotonic() - t
    if not 11.8 <= elapsed <= 16:
        raise RuntimeError(f"Unexpected expiry after {elapsed:.2f}s")
    probe(port, "open")

    def notified():
        return f"|{APP}|43|" in shell("cmd", "notification", "list")

    wait_for(notified, 4)
    if 'name="started" value="true"' in shell("run-as", APP, "cat", "shared_prefs/protection.xml"):
        raise RuntimeError("Restart is still armed after expiry")
    print(f"PASS early denial blocked before expiry, route released after {elapsed:.2f}s, independent TCP restored", flush=True)
    # The HTTP stub refuses extensions. This must not erase the remainder of
    # an active credential. Verify a different process actually owns the TUN.
    t = start(32)
    time.sleep(4)
    old = shell("pidof", APP)
    if not old.isdigit():
        raise RuntimeError("No single VPN process")
    shell("run-as", APP, "kill", "-9", old)

    def replaced():
        pid = shell("pidof", APP, "||", "true")
        return pid.isdigit() and pid != old and route()

    wait_for(replaced, 22)
    probe(port, "blocked")
    wait_for(lambda: not route(), 34)
    elapsed = time.monotonic() - t
    if not 31.8 <= elapsed <= 35:
        raise RuntimeError("Restart changed the original free deadline")
    probe(port, "open")
    print(f"PASS managed process death after refused renewal, expired after {elapsed:.2f}s total", flush=True)

    # A shorter credential may already have expired. Rebuild a blocking
    # route without launching a worker with that expired credential.
    t = start(30, credential=5)
    time.sleep(7)
    old = shell("pidof", APP)
    if not old.isdigit():
        raise RuntimeError("Missing VPN process after credential expiry")
    attempts = shell("run-as", APP, "cat", "files/attempts")
    shell("run-as", APP, "kill", "-9", old)
    wait_for(replaced, 18)
    probe(port, "blocked")
    if attempts != shell("run-as", APP, "cat", "files/attempts"):
        raise RuntimeError("Tried to use an expired credential")
    wait_for(lambda: not route(), 30)
    elapsed = time.monotonic() - t
    if not 29.8 <= elapsed <= 34:
        raise RuntimeError("Blocking route did not honor original deadline")
    probe(port, "open")
    print("PASS expired credential restored only blocking until planned end", flush=True)

    def posted(number):
        return f"|{APP}|{number}|" in shell("cmd", "notification", "list")

    step("resetAlerts")
    start(128)
    wait_for(lambda: posted(44), 16)
    step("stop")
    wait_for(lambda: not route() and not posted(44))
    if posted(43):
        raise RuntimeError("Manual disconnect triggered an expiry alert")
    print("PASS two-minute warning and manual disconnect cleanup", flush=True)
    step("alerts")
    shell("am", "kill", APP)
    wait_for(lambda: posted(45), 90)
    step("resetAlerts")
    wait_for(lambda: not posted(45))
    print("PASS availability alarm with activity closed and cleanup", flush=True)

    # Denying permission can kill the process, so do this between sessions.
    shell("pm", "revoke", APP, "android.permission.POST_NOTIFICATIONS")
    start(8)
    shell("input", "keyevent", "KEYCODE_SLEEP")
    time.sleep(10)
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    wait_for(lambda: not route(), 5)
    probe(port, "open")
    if notified():
        raise RuntimeError("Unexpected expiry notification when permission was denied")
    print("PASS screen off across expiry with notification permission denied", flush=True)
    t = start(10)
    step("stop")
    wait_for(lambda: not route())
    probe(port, "open")
    time.sleep(max(0, t + 5 - time.monotonic()))
    step("resume")
    wait_for(route, 3)
    probe(port, "blocked")
    wait_for(lambda: not route(), 10)
    elapsed = time.monotonic() - t
    if not 9.8 <= elapsed <= 13:
        raise RuntimeError("Cached reconnect restarted the clock")
    probe(port, "open")
    print(f"PASS manual disconnect and cached reconnect, expired after {elapsed:.2f}s total", flush=True)
    # A visible alert here would be a false claim that paid access ended.
    shell("pm", "grant", APP, "android.permission.POST_NOTIFICATIONS")
    t = start(9)
    time.sleep(2)
    start(900, paid=True)
    time.sleep(max(0, t + 11 - time.monotonic()))
    if notified() or posted(44) or posted(45):
        raise RuntimeError("Stale free alert after paid replacement")
    if not route():
        raise RuntimeError("Stale timer tore down replacement")
    probe(port, "blocked")
    step("stop")
    wait_for(lambda: not route())
    probe(port, "open")
    print("PASS paid replacement retained route through old expiry, manual disconnect restored TCP", flush=True)

    # Keep six seconds after the longest delivery delay. The isolated
    # gateway is unavailable, so these observations measure fail-closed
    # routing and recovery, not the last protected internet packet.
    for delay in (0, 2, 10):
        sampled = time.monotonic()
        start(16, delivery_delay=delay)
        probe(port, "blocked")
        wait_for(lambda: not route(), 21)
        removed = time.monotonic()
        probe(port, "open")
        restored = time.monotonic()
        late = removed - sampled - 16
        if not 0 <= late <= 3 or restored - removed > 4:
            raise RuntimeError(f"Unexpected route timing with {delay}s delivery delay")
        print(f"PASS delay={delay}s, route removed {late:.2f}s after reference end, "
              f"first confirmed open TCP {restored - sampled - 16:.2f}s after reference end", flush=True)


def main(tmp):
    if SERIAL in run("adb", "devices"):
        raise RuntimeError("Reserved emulator port is occupied")
    os.environ["ANDROID_AVD_HOME"] = str(tmp / "avd")
    (tmp / "avd").mkdir()
    run("avdmanager", "create", "avd", "-n", "FortisLab", "-k",
        "system-images;android-35;google_apis_playstore;arm64-v8a", "-d", "pixel_6", input=b"no\n")
    emulator = subprocess.Popen(["emulator", "-avd", "FortisLab", "-port", "5584",
        "-no-audio", "-no-snapshot", "-no-boot-anim", "-no-window", "-gpu", "swiftshader_indirect"],
        stdout=subprocess.DEVNULL)
    try:
        build(tmp)
        # Play images may restart adbd once during their first boot.
        def booted():
            if emulator.poll() is not None:
                raise RuntimeError("Emulator exited during startup")
            try:
                return shell("getprop", "sys.boot_completed", stderr=subprocess.DEVNULL) == "1"
            except subprocess.CalledProcessError:
                return False
        wait_for(booted, 150)
        if emulator.poll() is not None or adb("emu", "avd", "name").splitlines()[0] != "FortisLab":
            raise RuntimeError("Wrong emulator")
        with socketserver.TCPServer(("127.0.0.1", 0), LocalEndpoint) as endpoint:
            threading.Thread(target=endpoint.serve_forever, daemon=True).start()
            try:
                exercise(tmp, endpoint.server_address[1])
            except Exception:
                print(shell("logcat", "-d", "AndroidRuntime:E", "FortisWire:W", "Vpn:I", "*:S")[-2800:])
                raise
    finally:
        if emulator.poll() is None:
            emulator.terminate()
            try:
                emulator.wait(timeout=15)
            except subprocess.TimeoutExpired:
                emulator.kill()
                emulator.wait()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="fortis-free-") as folder:
        main(Path(folder))
