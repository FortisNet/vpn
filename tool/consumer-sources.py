"""Prepare only disposable mobile build inputs, never edit a developer checkout."""
from pathlib import Path
import sys

def prepare(root, tier):
    if tier not in ('tester','review') or not (root/'.isolated-build').is_file():
        raise ValueError('Expected a disposable consumer build')
    for directory, pattern in [('lib','*.dart'),('android/app/src/main','*.kt'),('ios/Shared','*.swift')]:
        count = 0
        for path in (root/directory).rglob(pattern):
            if path.is_symlink():
                raise ValueError('Unexpected linked source')
            source = path.read_text()
            changed = source.replace('account.fortisnet.io',f'account-{tier}.fortisnet.io')
            changed = changed.replace('vpn.fortisnet.io', f'vpn-{tier}.fortisnet.io')
            changed = changed.replace('159.65.209.165', '192.0.2.1')
            # No session, gateway pin, device alias or cached production node
            # may silently follow an update into a different service fleet.
            for old in ('fortis.vpn.session','fortis.vpn.product','fortis.vpn.pending-login',
                        'fortis.vpn.hybrid','fortis.vpn.welcome','fortis.vpn.usage.enabled',
                        'fortis.vpn.hide-ip','fortiswire.managed.sign','fortiswire.managed.mac',
                        'io.fortisnet.vpn.signing','io.fortisnet.vpn','managed','product'):
                changed = changed.replace('"'+old+'.v1"',f'"{old}.{tier}.v1"')
                changed = changed.replace("'"+old+".v1'",f"'{old}.{tier}.v1'")
            for old in ('vpn-usage-v1.json','vpn-directory-v1.json'):
                changed = changed.replace(old,tier+'-'+old)
            changed = changed.replace('getSharedPreferences("protection",',f'getSharedPreferences("protection-{tier}",')
            if source != changed:
                path.write_text(changed)
                count += 1
        if count < 2:
            raise ValueError('Consumer endpoint sources changed, review mobile hosts')

if __name__ == '__main__':
    prepare(Path(sys.argv[1]), sys.argv[2])
