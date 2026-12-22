"""Inspect the unsigned ARM64 bundle before handing it to release signing."""
from pathlib import Path
import os
import struct
import sys
import zipfile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_elf(data, name):
    require(data[:7] == b'\x7fELF\x02\x01\x01' and
            struct.unpack_from('<HH', data, 16) == (3, 183), f'{name}: expected ARM64 shared object')
    offset, = struct.unpack_from('<Q', data, 32)
    size, count = struct.unpack_from('<HH', data, 54)
    require(size == 56 and offset + size * count <= len(data), f'{name}: invalid program headers')
    loads = 0
    for i in range(count):
        kind, _, file_offset, address, _, _, _, alignment = struct.unpack_from(
            '<IIQQQQQQ', data, offset + size * i)
        if kind == 1:
            loads += 1
            require(alignment >= 16384 and (file_offset - address) % 16384 == 0,
                    f'{name}: incompatible with 16 KiB pages')
    require(loads, f'{name}: no load segments')


def check_hosts(data, tier):
    require(tier in ('tester', 'review', 'production'), 'unknown tier')
    for service in ('account', 'vpn'):
        for candidate in ('tester', 'review', 'production'):
            suffix = '' if candidate == 'production' else '-' + candidate
            host = (service + suffix + '.fortisnet.io').encode()
            require((host in data) == (candidate == tier), f'unexpected hosts for {tier}: {service}')


def check(bundle):
    with zipfile.ZipFile(bundle) as archive:
        names = archive.namelist()
        require(len(set(names)) == len(names), 'duplicate entries')
        require(not any(n.upper().startswith('META-INF/') and
                        n.upper().endswith(('.SF', '.RSA', '.DSA', '.EC')) for n in names),
                'expected unsigned input')
        prefix = 'base/lib/arm64-v8a/'
        libs = {n for n in names if '/lib/' in n and n.endswith('.so')}
        require(libs == {prefix + n for n in ('libapp.so', 'libflutter.so', 'libfortis_client.so',
                                              'libfortisauth_device.so', 'libdartjni.so',
                                              'libdatastore_shared_counter.so')},
                f'unexpected native libraries: {sorted(libs)}')
        for name in libs:
            check_elf(archive.read(name), name)
        require(b'fortis_device_bind_v1\0' in archive.read(prefix + 'libfortisauth_device.so'),
                'missing FortisAuth device binding entry point')
        client = archive.read(prefix + 'libfortis_client.so')
        require(b'EXPORTER-FortisWire-Gateway-AEGIS-128L-v1' in client,
                'missing managed gateway record profile')
        require(b'EXPORTER-FortisWire-London-' not in client and
                b'EXPORTER-FortisWire-loopback-' not in client,
                'experimental AEGIS data transport in release')
        for method in (b'transferWithAdapter', b'traffic'):
            require(b'Java_io_fortisnet_vpn_FortisService_' + method + b'\0' in client,
                    f'missing JNI entry point {method!r}')
        dex = b''.join(archive.read(n) for n in names if n.endswith('.dex'))
        tier = os.environ.get('FORTIS_ENV','tester')
        for data in (dex, archive.read(prefix+'libapp.so')):
            check_hosts(data, tier)
        suffix = '' if tier == 'production' else '-' + tier
        alias = '' if tier == 'production' else '.' + tier
        host = ('https://vpn' + suffix + '.fortisnet.io/api/').encode()
        for marker in (f'fortiswire.managed.mac{alias}.v1'.encode(), f'fortiswire.managed.sign{alias}.v1'.encode(),
                       b'Lio/fortisnet/vpn/SigningMaterial;', b'Lio/fortisnet/vpn/FortisService;',
                       host+b'enroll', host+b'lease', b'\x04sign\x00'):
            require(marker in dex, f'missing {marker!r}')
        require(b'fortiswire.lab' not in dex and b'london-aegis' not in dex, 'emulator fixture in release')
        manifest = archive.read('base/manifest/AndroidManifest.xml')
        for marker in (b'io.fortisnet.vpn.FortisService', b'android.permission.BIND_VPN_SERVICE'):
            require(marker in manifest, f'missing manifest entry {marker!r}')


if __name__ == '__main__':
    check(Path(sys.argv[1] if len(sys.argv) > 1 else 'build/app/outputs/bundle/release/app-release.aab'))
    print('Unsigned ARM64 VPN bundle checks passed')
