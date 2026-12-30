"""Load the existing, audited issuance and signing routines from a fixed path."""

import importlib.util
from pathlib import Path
import json, os


def module(name):
    spec = importlib.util.spec_from_file_location(
        name, Path(__file__).resolve().parents[1] / (name + ".py")
    )
    obj = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(obj)
    return obj


core = module("renew-london")
trust = module("check-gateway-trust")
require = core.require
state = Path("/var/lib/fortis-renewal")
day = 86400


def atomic(path, value, mode=0o600):
    data = json.dumps(value, separators=(",", ":"))
    temp = path.with_suffix(".tmp")
    with temp.open("w") as f:
        os.fchmod(f.fileno(), mode)
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    temp.replace(path)
    fd = os.open(path.parent, os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
