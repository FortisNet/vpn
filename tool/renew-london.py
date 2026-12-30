"""Shared Linux issuer, publisher and approval operations."""

import base64, hashlib, json, os, re, ssl, subprocess, time
from pathlib import Path
from urllib.request import urlopen

STATE = Path("/var/lib/fortis-renewal")


def local(script):
    # Only fixed templates from the installed release run in a privileged receiver.
    return subprocess.check_output(
        ["/bin/bash", "-se"], input=script + "\n", text=True, timeout=70
    ).strip()


IPS = ["138.68.172.190", "157.245.44.97"]
ISSUER = "/var/lib/fortis-enroll/issuer"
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


def policy():
    raw = local(
        r"""pid=$(systemctl show -p MainPID --value fortis-london-publisher)
tr '\0' '\n' </proc/$pid/environ | grep '^VPN_MONITOR='""",
    )
    items = json.loads(raw.split("=", 1)[1])
    require([x["gateway"] for x in items] == IPS, "unexpected publisher inventory")
    return items


def stage(folder, old):
    # The issuer controls the signing key. Never let gateway input supply
    # extensions, subjects, commands or filenames. Preserve enrolled public keys.
    cmd = f"""umask 077
mkdir {folder}; cd {folder}
key={ISSUER}/ca.key
cp {ISSUER}/ca.pem old.pem
"""
    if expiry(old["ca"]) - time.time() <= 240 * 86400:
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
    local(cmd)
    new = {}
    for name in old:
        pem = local(f"cat {folder}/{name}.pem")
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
    key = str(Path(os.environ["CREDENTIALS_DIRECTORY"]) / "approval.pem")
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
    local(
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


def monitor_files(i, certs):
    cmd = f"cd {monitor(i)}; umask 077\n"
    for name, key in [
        ("ca", "ca"),
        ("client", "ab"[i] + "client"),
        ("server", "ab"[i]),
    ]:
        cmd += f"echo {b64(ssl.DER_cert_to_PEM_cert(der(certs[key])).encode())} | base64 -d > {name}.next; mv {name}.next {name}.pem\n"
    local(cmd)


def publish(data, folder, label):
    # Caddy has the admin API disabled and bind-mounts a single file.
    # Replace only the JSON in the exact pin responder. Preserve its inode.
    raw = b64(json.dumps(data, separators=(",", ":")).encode())
    local(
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


def commit_issuer(folder):
    local(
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
