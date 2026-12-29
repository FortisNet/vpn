"""Install only on the approved operator Mac after verifying the current signed group."""

import os
from pathlib import Path
import plistlib
import shutil
import subprocess

os.umask(0o077)
state = Path.home() / ".fortisnet/gateway-renewal"
for name in ("approval.pem", "active.json", "transport.json"):
    path = state / name
    if not path.is_file() or path.stat().st_mode & 0o077:
        raise SystemExit("Missing or unsafe local approval state")
label = "io.fortisnet.london-renewal"
target = Path.home() / "Library/LaunchAgents" / (label + ".plist")
target.parent.mkdir(exist_ok=True)
script = state / "renew-london.py"
shutil.copyfile(Path(__file__).with_name(script.name), script)
job = dict(
    Label=label,
    ProgramArguments=[
        "/bin/sh",
        "-c",
        """/opt/homebrew/bin/python3 -I -u ./renew-london.py --apply || {
      /usr/bin/osascript -e 'display notification "Check the London gateway renewal log" with title "FortisNet renewal failed"'
      exit 1
    }""",
    ],
    WorkingDirectory=str(state),
    StartCalendarInterval=dict(Hour=9, Minute=10),
    EnvironmentVariables=dict(PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"),
    StandardOutPath=str(state / "renew.log"),
    StandardErrorPath=str(state / "errors.log"),
)
target.write_bytes(plistlib.dumps(job))
domain = "gui/" + str(os.getuid())
subprocess.run(["launchctl", "bootstrap", domain, str(target)], check=True)
subprocess.run(["launchctl", "kickstart", domain + "/" + label], check=True)
