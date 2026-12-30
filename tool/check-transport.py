"""Check the actual sibling checkout before invoking either native compiler."""
import subprocess
from pathlib import Path

tools = Path(__file__).resolve().parent
root = tools.parent
wire = root.parent / "fortiswire"
expected = (tools / "fortiswire.rev").read_text().strip()


def git(*args):
    return subprocess.check_output(["git", "-C", str(wire), *args], text=True).strip()


if git("rev-parse", "HEAD") != expected:
    raise SystemExit("FortisWire checkout differs from tool/fortiswire.rev")
if git("status", "--porcelain", "--untracked-files=all", "--", "vpn/include", "scripts"):
    raise SystemExit("Uncommitted transport headers or build scripts")
for name in ("ios-lifecycle", "continuity"):
    workflow = root / ".github/workflows" / (name + ".yml")
    # Isolated production builds omit .github. CI checks the original tree.
    if workflow.exists() and f"ref: {expected}" not in workflow.read_text():
        raise SystemExit(f"{name} uses a different FortisWire revision")
print("Verified FortisWire", expected)
