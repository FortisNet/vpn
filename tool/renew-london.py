"""Operator-side London renewal. Check by default. Never copy a private key."""

import argparse, base64, datetime, fcntl, hashlib, json, os, re, ssl, subprocess, time
from pathlib import Path
from urllib.request import urlopen

HOME = Path.home()
STATE = HOME / ".fortisnet/gateway-renewal"
IPS = ["138.68.172.190", "157.245.44.97"]
BASE = "/opt/fw-london/var/lib/fortis/fortiswire"
ISSUER = "/var/lib/fortis-enroll/issuer"
CA_KEY = "1816084908ee86b2e1d732071f7a27fd713f1addf19dc6fc1df2c905f14a34b2"
APPROVER = "ye3AX3tPQ8LL4XZYB0USg1kb5m6ZUgkjJr4WEInipqw="

# Hash of OpenSSL's canonical SubjectPublicKeyInfo PEM. An unattended
# renewal may change dates and serial numbers, never any identity key.
APPROVED = {
    "a": "88fb647bdb6246bc7b4d91fbb5cf15d6e09f77aec8df162dc6ba2f0d6ea6aedf",
    "aclient": "7e9e94c3b1a2aa31d9a132df067b81c85aa93f1d67bd5c0ce05c35767a6022dd",
    "b": "092e1abeae492b108fcc247739e01e59ef773f9987bf0db2ba2374831aee585e",
    "bclient": "0ac06a86005029ff4b4065cebf9d036f04dfa9df69a8a514ed001c613493227f",
    "ca": "1816084908ee86b2e1d732071f7a27fd713f1addf19dc6fc1df2c905f14a34b2",
    "registry": "932ea4f060c560973c89a29de5cfc6c1d10cb56b39b413a8fa86bb411da42433",
}


def check_keys(certs):
    require(set(certs) == set(APPROVED), "incomplete certificate inventory")
    for name, pem in certs.items():
        require(
            hashlib.sha256(pub(pem)).hexdigest() == APPROVED[name],
            name + " key changed",
        )


def due(certs, items, now):
    deadlines = [expiry(v) for v in certs.values()] + [x["until"] for x in items]
    return (
        expiry(certs["ca"]) - now <= 240 * 86400 or min(deadlines) - now <= 45 * 86400
    )


def require(ok, msg):
    if not ok:
        raise RuntimeError(msg)


def ssh(host, script):
    config = STATE / "transport.json"
    require(not (config.stat().st_mode & 0o077), "unsafe operator transport config")
    transport = json.loads(config.read_text())
    hosts = transport["hosts"]
    require([hosts["a"],hosts["b"]] == IPS, "unexpected London inventory")
    command = [
        "ssh",
        "-i",
        str(HOME / ".ssh" / transport["identity"]),
        "-oIdentitiesOnly=yes",
        "-oBatchMode=yes",
        "-oStrictHostKeyChecking=yes",
        "-oConnectTimeout=8",
        "-oUserKnownHostsFile=" + str(HOME / ".ssh" / (transport["tags"][host] + ".known_hosts")),
        ("alpine" if host in "ab" else "root") + "@" + hosts[host],
        "doas sh -se" if host in "ab" else "bash -se",
    ]
    return subprocess.check_output(
        command, input=script + "\n", text=True, timeout=65
    ).strip()


def openssl(*args, data=None):
    return subprocess.check_output(["openssl", *args], input=data)


def der(pem):
    return ssl.PEM_cert_to_DER_cert(pem)


def b64(data):
    return base64.b64encode(data).decode()


def fingerprint(pem):
    return hashlib.sha256(der(pem)).hexdigest()


def pub(pem):
    return openssl("x509", "-noout", "-pubkey", data=pem.encode())


def expiry(pem):
    return ssl.cert_time_to_seconds(
        openssl("x509", "-enddate", "-noout", data=pem.encode())
        .decode()
        .strip()
        .split("=", 1)[1]
    )


def monitor(i):
    return "/opt/fortis-monitor" + ("02" if i else "") + "/private"


def pins():
    def get(name):
        with urlopen(
            "https://vpn.fortisnet.io/v1/pins/" + name + ".json", timeout=10
        ) as response:
            return json.loads(response.read(20000))

    data = get("default")
    require(
        set(data["servers"]) == set(IPS) and all(get(ip) == data for ip in IPS),
        "pin disagreement",
    )
    return data


def health(h, after=0, idle=False):
    check = json.loads(ssh(h, "cat /run/fortiswire-health.json"))
    require(
        after < check["checkedAt"]
        and 0 <= time.time() - check["checkedAt"] < 20
        and all(check[k] is True for k in ("gateway", "forwarding", "exit", "dns")),
        h + " unhealthy",
    )
    require(not idle or check["connectedClients"] == 0, h + " in use")


def policy():
    raw = ssh(
        "c",
        r"""pid=$(systemctl show -p MainPID --value fortis-london-publisher)
tr '\0' '\n' </proc/$pid/environ | grep '^VPN_MONITOR='""",
    )
    items = json.loads(raw.split("=", 1)[1])
    require([x["gateway"] for x in items] == IPS, "unexpected publisher inventory")
    return items


def inspect():
    group = pins()
    items = policy()
    ca = ssh("v", f"cat {ISSUER}/ca.pem")
    require(hashlib.sha256(pub(ca)).hexdigest() == CA_KEY, "issuer key changed")
    result = {"ca": ca}
    for i, h in enumerate("ab"):
        health(h)
        server = ssh(h, f"cat {BASE}/server.pem")
        client = ssh("v", f"cat {monitor(i)}/client.pem")
        require(
            der(server) == base64.b64decode(group["servers"][IPS[i]])
            and der(server) == der(ssh("v", f"cat {monitor(i)}/server.pem"))
            and der(ca) == der(ssh(h, f"cat {BASE}/ca.pem"))
            and fingerprint(client)
            == items[i]["certificate"]
            == ssh(h, f"cat {BASE}/slot-32"),
            h + " drift",
        )
        result[h] = server
        result[h + "client"] = client
    result["registry"] = ssh("v", "cat /var/lib/fortis-enroll/registry/server.pem")
    check_keys(result)
    expected = json.loads((STATE / "active.json").read_text())
    require(group == expected and group["ca"] == b64(der(ca)), "catalogue drift")
    for name, value in result.items():
        print(
            name,
            datetime.datetime.fromtimestamp(
                expiry(value), datetime.timezone.utc
            ).isoformat(),
        )
    return group, items, result


def stage(folder, old):
    # The issuer controls the signing key. Never let gateway input supply
    # extensions, subjects, commands or filenames. Preserve enrolled public keys.
    cmd = f"""umask 077
mkdir {folder}; cd {folder}
key={ISSUER}/ca.key
cp {ISSUER}/ca.pem old.pem
"""
    if expiry(old["ca"]) - time.time() < 240 * 86400:
        cmd += """
openssl req -new -x509 -sha256 -key "$key" -subj /CN=FortisWire-Enrollment-Test -days 1095 -set_serial 0x$(openssl rand -hex 16) -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign -addext subjectKeyIdentifier=hash -addext authorityKeyIdentifier=keyid:always -out ca.pem
"""
    else:
        cmd += "cp old.pem ca.pem\n"
    for name, pem in old.items():
        if name == "ca":
            continue
        role = "client" if name.endswith("client") else "server"
        cmd += f"""
echo {b64(der(pem))} | base64 -d | openssl x509 -inform DER -pubkey -noout > public
printf '%s\n' basicConstraints=critical,CA:FALSE keyUsage=critical,digitalSignature extendedKeyUsage={role}Auth subjectAltName=DNS:{role}.test > extensions
openssl x509 -new -force_pubkey public -subj /CN={role}.test -CA ca.pem -CAkey "$key" -days 120 -sha256 -set_serial 0x$(openssl rand -hex 16) -extfile extensions -out {name}.pem
openssl verify -trusted ca.pem -purpose ssl{role} -verify_hostname {role}.test {name}.pem
openssl verify -trusted old.pem -purpose ssl{role} {name}.pem
"""
    ssh("v", cmd)
    new = {}
    for name in old:
        pem = ssh("v", f"cat {folder}/{name}.pem")
        require(pub(old[name]) == pub(pem), "key change")
        path = Path(folder).name
        file = STATE / path / (name + ".pem")
        file.write_text(pem + "\n")
        if name != "ca":
            openssl(
                "verify",
                "-trusted",
                str(file.with_name("ca.pem")),
                "-purpose",
                "sslclient" if name.endswith("client") else "sslserver",
                str(file),
            )
        new[name] = pem
    check_keys(new)
    return new


def signed_group(certs, revision):
    key = str(STATE / "approval.pem")
    require(
        b64(openssl("pkey", "-in", key, "-pubout", "-outform", "DER")[-32:])
        == APPROVER,
        "approval key mismatch",
    )
    servers = {ip: b64(der(certs[h])) for ip, h in zip(IPS, "ab")}
    ca = b64(der(certs["ca"]))
    until = min(expiry(certs[k]) for k in ("a", "b", "ca"))
    message = "\n".join(
        ["fortisnet.io/gateway/v1", str(revision), str(until), ca]
        + [ip + "=" + servers[ip] for ip in sorted(servers)]
    )
    path = STATE / "approval-message"
    path.write_text(message)
    signature = openssl("pkeyutl", "-sign", "-rawin", "-inkey", key, "-in", str(path))
    return dict(
        version=1,
        servers=servers,
        ca=ca,
        revision=revision,
        until=until,
        signature=b64(signature),
    )


def set_policy(items):
    for x, ip in zip(items, IPS, strict=True):
        require(
            set(x) == {"gateway", "until", "certificate"}
            and x["gateway"] == ip
            and type(x["until"]) is int
            and re.fullmatch("[a-f0-9]{64}", x["certificate"]),
            "invalid policy",
        )
    payload = json.dumps(items, separators=(",", ":"))
    ssh(
        "c",
        f"""cd /etc/systemd/system/fortis-london-publisher.service.d
cat >.renew.tmp <<'UNIT'
[Service]
Environment='VPN_MONITOR={payload}'
UNIT
mv .renew.tmp zz-renew.conf
systemctl daemon-reload
systemctl restart fortis-london-publisher
systemctl is-active --quiet fortis-london-publisher""",
    )
    require(policy() == items, "monitor configuration did not load")


def restart_node(h, certs):
    client = certs[h + "client"]
    digest = fingerprint(client)
    cmd = f"""cd {BASE}
umask 077
p=$(cat /run/fw-london.pid)
grep -aq start.account.sh /proc/$p/cmdline
nft list chain inet fortis forward | grep -q 'policy drop'
test "$(cat /proc/sys/net/ipv4/ip_forward)" = 0
"""
    for name, pem in [
        ("ca", certs["ca"]),
        ("server", certs[h]),
        ("pin-" + digest, client),
    ]:
        cmd += f"echo {b64((ssl.DER_cert_to_PEM_cert(der(pem))).encode())} | base64 -d > {name}.pem.next\n"
    cmd += f"""printf %s {digest} >slot-32.next
chmod 644 pin-{digest}.pem.next slot-32.next
for f in pin-{digest}.pem slot-32 ca.pem server.pem; do mv "$f.next" "$f"; done
kill -TERM "$p"
for i in $(seq 1 80);do test -e /run/fw-london.pid || break;sleep 0.2;done
test ! -e /run/fw-london.pid
cd /opt/fw-london
nohup setsid sh start.account.sh {IPS["ab".index(h)]} roam </dev/null >>account/renew.log 2>&1 &
sleep 2
kill -0 "$(cat /run/fw-london.pid)"
"""
    ssh(h, cmd)


def monitor_files(i, certs):
    cmd = f"cd {monitor(i)}; umask 077\n"
    for name, key in [
        ("ca", "ca"),
        ("client", "ab"[i] + "client"),
        ("server", "ab"[i]),
    ]:
        cmd += f"echo {b64(ssl.DER_cert_to_PEM_cert(der(certs[key])).encode())} | base64 -d > {name}.next; mv {name}.next {name}.pem\n"
    ssh("v", cmd)


def roll(i, certs, items):
    h = "ab"[i]
    unit = "fortis-london" + ("02" if i else "") + "-health"
    health("ba"[i])
    health(h, idle=True)
    try:
        ssh("v", f"systemctl stop {unit}.timer {unit}.service")
        set_policy(items)
        monitor_files(i, certs)
        restart_node(h, certs)
        ssh("v", "docker restart -t 3 fortis-london-monitor" + ("02" if i else ""))
    finally:
        ssh("v", f"systemctl start {unit}.timer")
    verify_health(h)


def verify_health(h):
    after = int(time.time())
    for _ in range(15):
        time.sleep(3)
        try:
            health(h, after)
            print(
                h,
                "fresh authenticated exit, DNS, forwarding and gateway verified",
                flush=True,
            )
            return
        except RuntimeError:
            pass
    raise RuntimeError(h + " no fresh monitor")


def publish(data, folder, label):
    # Caddy has the admin API disabled and bind-mounts a single file.
    # Replace only the JSON in the exact pin responder. Preserve its inode.
    raw = b64(json.dumps(data, separators=(",", ":")).encode())
    ssh(
        "v",
        f"""umask 077
web=fortis-vpn-page-web-1
file=$(docker inspect "$web" --format '{{{{range .Mounts}}}}{{{{if eq .Destination "/etc/caddy/Caddyfile"}}}}{{{{.Source}}}}{{{{end}}}}{{{{end}}}}')
test -f "$file"
backup={folder}/caddy-{label}
cp "$file" "$backup"
python3 - "$file" <<'UPDATE'
import base64,json,pathlib,sys
p=pathlib.Path(sys.argv[1])
s=p.read_text()
candidates=[l for l in s.splitlines() if 'respond `{{"version"' in l and '"servers"' in l]
if len(candidates)!=1: raise ValueError('ambiguous discovery config')
line=candidates[0]
old=line.split('`')[1]
new=base64.b64decode('{raw}').decode()
if set(json.loads(old)['servers'])!=set(json.loads(new)['servers']): raise ValueError('unexpected inventory')
p.write_text(s.replace(line,line.replace(old,new)))
UPDATE
if ! docker exec "$web" caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >{folder}/validate.log 2>&1 || ! docker restart -t 3 "$web"; then
  cat "$backup" >"$file"; docker restart "$web"; exit 1
fi""",
    )
    for _ in range(6):
        time.sleep(2)
        try:
            if pins() == data:
                return
        except OSError:
            continue
    raise RuntimeError("public pins not confirmed")


def install(folder, old, items, new):
    path = STATE / Path(folder).name
    (path / "before.json").write_text(json.dumps([old, items]))
    revision = int(folder.split("-")[-1])
    for i, h in enumerate("ab"):
        items[i].update(
            certificate=fingerprint(new[h + "client"]),
            until=expiry(new[h + "client"]) - 60,
        )
        mixed = dict(new)
        if not i:
            mixed["b"] = old["b"]
        group = signed_group(mixed, revision + i + 1)
        # Stop before touching the other gateway on any health or publication failure.
        # Preserve the old public data and policies for operator recovery.
        print("Updating", h, flush=True)
        roll(i, new, items)
        publish(group, folder, h)
        verify_health("ba"[i])
        verify_health(h)
        (path / "group.json").write_text(json.dumps(group))
    ssh(
        "v",
        f"""cd {folder}
replace() {{
  cp -p "$2" "backup-$3"
  cp -p "$2" "$2.next"
  cat "$1" >"$2.next"
  mv "$2.next" "$2"
}}
replace ca.pem {ISSUER}/ca.pem issuer-ca
replace a.pem {ISSUER}/server.pem issuer-server
replace a.pem {ISSUER}/london.pem issuer-london
replace registry.pem /var/lib/fortis-enroll/registry/server.pem registry-server
replace ca.pem /var/lib/fortis-enroll/registry/ca.pem registry-ca""",
    )
    tmp = STATE / "active.next"
    tmp.write_text(json.dumps(group))
    tmp.replace(STATE / "active.json")
    inspect()


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--apply", action="store_true")
    args = cli.parse_args()
    os.umask(0o077)
    print(datetime.datetime.now(datetime.timezone.utc).isoformat(), flush=True)
    with (STATE / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        group, items, old = inspect()
        now = int(time.time())
        require(group.get("revision", 0) < now, "clock behind catalogue")
        if due(old, items, now):
            print("Renewal due")
            if args.apply:
                folder = "/root/renew-" + str(now)
                (STATE / Path(folder).name).mkdir()
                install(folder, old, items, stage(folder, old))
        else:
            print("No renewal due")


if __name__ == "__main__":
    main()
