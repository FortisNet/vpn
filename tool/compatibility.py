"""Record local source and artifact identities without collecting credentials."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[2]


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def revision(name):
    def git(*args):
        return subprocess.check_output(['git', '-C', root / name, *args]).decode().strip()
    return dict(commit=git('rev-parse', 'HEAD'), dirty=bool(git('status', '--porcelain')))


def main():
    parser = argparse.ArgumentParser()
    for artifact in ('image', 'gateway', 'app'):
        parser.add_argument('--' + artifact, type=Path, required=True)
    parser.add_argument('--release', action='store_true', help='require clean checkouts')
    args = parser.parse_args()
    sources = {name: revision(name) for name in ('fortiswire', 'node-os', 'vpn')}
    if args.release and any(s['dirty'] for s in sources.values()):
        parser.error('release evidence requires clean source revisions')
    headers = root / 'fortiswire/vpn/include'
    files = {str(p.relative_to(headers)): digest(p) for p in sorted(headers.rglob('*')) if p.is_file()}
    if not files:
        parser.error('missing FortisWire transport headers')
    artifacts = {key: digest(getattr(args, key)) for key in ('image', 'gateway', 'app')}
    print(json.dumps(dict(version=1, sources=sources, headersSha256=files,
                          artifactsSha256=artifacts), indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
