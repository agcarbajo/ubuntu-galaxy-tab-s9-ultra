#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""The first boot of a tablet that has nothing but its own partitions.

A tablet that is not the one this was developed on is made up here: `apnhlos`,
`sec_efs` and a `super` whose `vendor` lies in two pieces, in loop devices, and
a root filesystem without anything that an earlier start left.  The real
helper provisions from it and the real supervisor starts from what it left,
until fprintd would be let through.

What is behind the hardware is a stand-in: the two daemons and the secure
owner are small scripts that ask for what the real ones ask for, and give up
as they do.  So this shows that every file is where it has to be.  It does not
show that a secure processor accepts it.

Needs root, loop devices, device-mapper, mtools, dosfstools and e2fsprogs.
Nothing outside of a temporary directory is written.
"""
import hashlib
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import zipfile

LIBEXEC = Path(__file__).resolve().parents[1] / 'packaging/ubuntu-gts9u-device/usr/libexec'
TOOLS = ('losetup', 'dmsetup', 'mkfs.vfat', 'mcopy', 'mmd', 'mkfs.ext4')
sys.dont_write_bytecode = True


def load(name):
    loader = importlib.machinery.SourceFileLoader(name.replace('-', '_'), str(LIBEXEC / name))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


provision = load('ubuntu-gts9u-fingerprint-provision')
startup = load('ubuntu-gts9u-fingerprint-secure')


def run(*argv, **kwargs):
    return subprocess.run([str(a) for a in argv], check=True, text=True, capture_output=True, **kwargs).stdout.strip()


def elf(tag, segments=None):
    """Enough of an AArch64 ELF header for the helper's checks."""
    header = bytearray(64)
    header[:6] = b'\x7fELF\x02\x01'
    struct.pack_into('<H', header, 18, 183)
    if segments:
        struct.pack_into('<H', header, 56, segments)
    return bytes(header) + tag.encode()


def spss():
    parts = [b'a' * 148, b'firmware' * 600, b'c' * 3896]
    header = bytearray(52)
    header[:5] = b'\x7fELF\x01'
    struct.pack_into('<I', header, 28, 52)
    struct.pack_into('<HH', header, 42, 32, len(parts))
    mdt = bytes(header) + b''.join(struct.pack('<8I', 1, 0, 0, 0, len(p), len(p), 0, 0) for p in parts)
    return {'spss1p.mdt': mdt, **{'spss1p.b%02d' % i: p for i, p in enumerate(parts)}}


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def ext4(image, tree, megabytes):
    with open(image, 'wb') as handle:
        handle.truncate(megabytes << 20)
    run('mkfs.ext4', '-q', '-d', tree, image)


def lp_super(path, partitions):
    """A `super` image.  partitions: {name: (image, sizes of its pieces)}."""
    pieces, extents, table, at = [], [], [], 1 << 20
    for name, (image, sizes) in partitions.items():
        data = Path(image).read_bytes()
        assert sum(sizes) == len(data)
        table.append((name, len(extents), len(sizes)))
        start = 0
        for size in sizes:
            extents.append((size // 512, 0, at // 512, 0))
            pieces.append((at, data[start:start + size]))
            start += size
            at += size + (1 << 20)          # never one after the other
    tables = b''.join(n.encode().ljust(36, b'\0') + struct.pack('<IIII', 1, first, count, 0) for n, first, count in table)
    offset = len(tables)
    tables += b''.join(struct.pack('<QIQI', *e) for e in extents)
    header = bytearray(256)
    struct.pack_into('<IHHI', header, 0, provision.LP_METADATA_MAGIC, 10, 0, 256)
    struct.pack_into('<I', header, 44, len(tables))
    header[48:80] = hashlib.sha256(tables).digest()
    struct.pack_into('<III', header, 80, 0, len(table), 52)
    struct.pack_into('<III', header, 92, offset, len(extents), 24)
    header[12:44] = hashlib.sha256(bytes(header)).digest()
    geometry = bytearray(52)
    struct.pack_into('<II', geometry, 0, provision.LP_GEOMETRY_MAGIC, 52)
    struct.pack_into('<III', geometry, 40, 65536, 2, 4096)
    geometry[8:40] = hashlib.sha256(bytes(geometry)).digest()
    with open(path, 'wb') as handle:
        handle.truncate(at)
        for place in (4096, 8192):
            handle.seek(place)
            handle.write(geometry)
        handle.seek(4096 + 8192)
        handle.write(header + tables)
        for place, data in pieces:
            handle.seek(place)
            handle.write(data)


# What linker64 is asked to run.  Each one wants what the real one wants.
DAEMON = r'''#!/usr/bin/python3
import os, sys, time
from pathlib import Path
root, name = Path(sys.argv[0]).parents[1], Path(sys.argv[1]).name
for library in ('libc.so', 'libspcom.so', 'liblog_capture.so', 'libvmmem.so', 'libhardware_legacy.so'):
    if not (Path(os.environ['LD_LIBRARY_PATH']) / library).is_file():
        sys.exit('cannot link %s: %s' % (name, library))
if name == 'sec_nvm':
    while not Path('@NVM@/secnvm').is_dir():
        print('folder not exist, wait', flush=True); time.sleep(.2)
else:
    # nine bytes of the name, and then one letter of it
    with open('./sys/devices/platform/soc/soc:qcom,spss_utils/firmware_name') as handle:
        firmware = handle.read(9).split('\n')[0]
    print('Firmware Name [%s].' % firmware, flush=True)
    if not firmware.startswith('spss1p'):
        sys.exit('Not SPSS firmware name.')
    # what the kernel does when the secure processor is started
    for file in ('spss1p.mdt', 'spss1p.b00', 'spss1p.b01', 'spss1p.b02'):
        if not any((Path('@KERNEL@') / d / file).is_file() for d in ('updates', '.')):
            print('Direct firmware load for %s failed with error -2' % file, flush=True)
            print('going to sleep for a day.', flush=True)
            time.sleep(60)
    Path('@RPROC@/state').write_text('running\n')
    print('SP Apps were loaded successfully.', flush=True)
time.sleep(120)
'''
OWNER = r'''#!/usr/bin/python3
import sys, time
from pathlib import Path
for i in range(9):
    for name in ('hwvault', 'skeymast', 'dualfp'):
        if not (Path('@FIRMWARE@') / ('%s.b%02d' % (name, i))).is_file():
            print('SECURE_FAILED', flush=True); time.sleep(120)
print('SECURE_READY', flush=True)
time.sleep(120)
'''


@unittest.skipIf(os.geteuid() != 0, 'needs root')
@unittest.skipIf([t for t in TOOLS if not shutil.which(t)], 'needs ' + ', '.join(TOOLS))
class FirstBoot(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='first-boot-')
        self.addCleanup(directory.cleanup)
        self.root = root = Path(directory.name)
        self.loops = []
        self.addCleanup(self.detach)
        (root / 'labels').mkdir()
        self.make_partitions()
        # A root filesystem as an installation leaves it.
        libraries = root / 'usr/lib/ubuntu-gts9u/fingerprint'
        for name in provision.PORT_LIBS:
            write(libraries / Path(name).name, elf(name))
        (root / 'usr/lib/firmware').mkdir(parents=True)
        (root / 'var/lib/ubuntu-gts9u').mkdir(parents=True)
        (root / 'device').mkdir()
        state = root / 'var/lib/ubuntu-gts9u/fingerprint'
        nvm = (root / 'mnt/vendor/persist', root / 'mnt/vendor/spunvm')
        self.messages = []
        for patcher in (
                patch.multiple(provision, STATE=state, FIRMWARE=state / 'firmware', RUNTIME=state / 'runtime',
                               MANIFEST=state / 'runtime.sha256', PROVENANCE=state / 'provenance.json',
                               LEGACY_RUNTIME=root / 'none', PACKAGED_LIBS=libraries, NVM_DIRS=nvm,
                               KERNEL_FIRMWARE=root / 'usr/lib/firmware/updates', DEVICE_NODE=root / 'device',
                               BY_LABEL=root / 'labels', MOUNT_ROOT=root / 'run', log=self.messages.append),
                patch.multiple(startup, RUNTIME=state / 'runtime', MANIFEST=state / 'runtime.sha256',
                               STATE=root / 'secure', LOG=root / 'log', OWNER=str(root / 'owner'),
                               KERNEL_FIRMWARE=root / 'usr/lib/firmware', command=self.command,
                               remoteprocs=lambda: [root / 'rproc'] if (root / 'loaded').exists() else [])):
            patcher.start()
            self.addCleanup(patcher.stop)
        # The supervisor names these two by their absolute path.
        real = Path
        self.nvm = nvm[0]
        patcher = patch.object(startup, 'Path', side_effect=lambda *a: root / str(a[0])[1:]
                               if str(a[0]).startswith('/mnt/vendor/') else real(*a))
        patcher.start()
        self.addCleanup(patcher.stop)

    def detach(self):
        for loop in self.loops:
            subprocess.run(['losetup', '--detach', loop], capture_output=True)

    def label(self, name, image):
        loop = run('losetup', '--find', '--show', image)
        self.loops.append(loop)
        (self.root / 'labels' / name).symlink_to(loop)

    def make_partitions(self):
        root, apn = self.root, self.root / 'apn'
        for name in provision.TA_NAMES:
            for i in range(9):
                write(apn / ('%s.b%02d' % (name, i)), elf(name, 9) if i == 0 else ('%s %d' % (name, i)).encode())
        for name, data in spss().items():
            write(apn / name, data)
        with open(root / 'apnhlos.img', 'wb') as handle:
            handle.truncate(16 << 20)
        run('mkfs.vfat', '-F', '16', root / 'apnhlos.img')
        environment = dict(os.environ, MTOOLS_SKIP_CHECK='1')
        run('mmd', '-i', root / 'apnhlos.img', '::image', env=environment)
        run('mcopy', '-i', root / 'apnhlos.img', *sorted(apn.iterdir()), '::image/', env=environment)
        write(root / 'efs/biometrics/meta/egis_calibration_data.bin', b'made up' * 100)
        ext4(root / 'sec_efs.img', root / 'efs', 8)

        for name in provision.VENDOR_FILES.values():
            write(root / 'vendor' / name, elf(name))
        write(root / 'vendor/build.prop', b'ro.vendor.build.fingerprint=made/up:1\n')
        apexes = {}
        for sources in provision.SYSTEM_FILES.values():
            image, name = sources[0]
            write(root / image / ('system/' + name if image == 'system' else name), elf(name))
            apexes[image] = True
        for image, apex in (('runtime-apex', root / 'system/system' / provision.RUNTIME_APEX),
                            ('vndk-apex', root / 'system_ext' / provision.VNDK_APEX)):
            ext4(root / (image + '.img'), root / image, 4)
            apex.parent.mkdir(parents=True, exist_ok=True)
            with zipfile.ZipFile(apex, 'w') as archive:
                archive.write(root / (image + '.img'), 'apex_payload.img')
        for name in ('vendor', 'system', 'system_ext'):
            ext4(root / (name + '.img'), root / name, 24)
        lp_super(root / 'super.img', {'vendor': (root / 'vendor.img', (5 << 20, 19 << 20)),
                                      'system': (root / 'system.img', (24 << 20,)),
                                      'system_ext': (root / 'system_ext.img', (24 << 20,))})
        for name in ('apnhlos', 'sec_efs', 'super'):
            self.label(name, root / (name + '.img'))

    def command(self, *argv):
        if argv[0] == 'modprobe' and argv[1] == 'qcom_spss':
            write(self.root / 'rproc/state', b'offline\n')
            write(self.root / 'rproc/name', b'remoteproc-spss\n')
            (self.root / 'loaded').touch()
        return '/'

    def stand_ins(self):
        """Put a script where the tablet has programs for another processor."""
        for path, text in ((provision.RUNTIME / 'bin/linker64', DAEMON), (self.root / 'owner', OWNER)):
            for key, value in (('@NVM@', self.nvm), ('@KERNEL@', self.root / 'usr/lib/firmware'),
                               ('@RPROC@', self.root / 'rproc'), ('@FIRMWARE@', provision.FIRMWARE)):
                text = text.replace(key, str(value))
            path.write_text(text)
            path.chmod(0o755)
        provision.write_manifest(provision.RUNTIME, provision.MANIFEST)

    def boot(self, seconds=20):
        """The supervisor in a process of its own, as its service runs it."""
        child = os.fork()
        if child == 0:
            os.setsid()
            output = os.open(self.root / 'supervisor.log', os.O_WRONLY | os.O_CREAT, 0o600)
            for stream in (1, 2):
                os.dup2(output, stream)
            try:
                startup.boot()
            except BaseException as error:
                print(repr(error), flush=True)
            os._exit(1)
        self.addCleanup(lambda: (os.killpg(child, signal.SIGKILL), os.waitpid(child, 0)))
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            # What fprintd's service runs before it starts the daemon.
            record = self.root / 'secure/status.json'
            state = json.loads(record.read_text())['state'] if record.exists() else None
            if state == 'ready':
                startup.wait_ready()
                return None
            if state == 'failed' or os.waitid(os.P_PID, child, os.WEXITED | os.WNOHANG | os.WNOWAIT):
                break
            time.sleep(.1)
        return {p.name: p.read_text() for p in [self.root / 'supervisor.log', *(self.root / 'log').glob('*')]}

    def test_from_nothing_to_a_reader_that_fprintd_is_let_through_to(self):
        self.assertEqual(provision.provision(), 0)
        self.assertEqual([m for m in self.messages if 'warning' in m], [])
        self.assertIn('complete=True', self.messages[-1])
        self.assertTrue(provision.current_state()['firmware'])
        self.assertTrue(provision.current_state()['runtime_complete'])
        self.assertEqual((provision.FIRMWARE / 'calib.dat').read_bytes(), b'made up' * 100)
        self.assertFalse((provision.FIRMWARE / 'egoptbds.dat').exists())
        for name, data in spss().items():
            self.assertEqual((self.root / 'usr/lib/firmware/updates' / name).read_bytes(), data)
        for destination, source in provision.VENDOR_FILES.items():
            self.assertEqual((provision.RUNTIME / destination).read_bytes(), elf(source))
        self.assertEqual(run('dmsetup', 'ls').count('gts9u-fingerprint'), 0)
        self.assertFalse(any((self.root / 'run').iterdir()))
        self.stand_ins()
        self.assertIsNone(self.boot())

    def test_the_second_boot_reads_nothing_again(self):
        provision.provision()
        self.messages.clear()
        # Something else may have taken the kernel's view of it away.
        (self.root / 'usr/lib/firmware/updates/spss1p.b01').unlink()
        with patch.object(provision, 'collect_firmware', side_effect=AssertionError), \
             patch.object(provision, 'collect_runtime', side_effect=AssertionError):
            provision.provision()
        self.assertIn('already provisioned', self.messages[-1])
        self.assertEqual((self.root / 'usr/lib/firmware/updates/spss1p.b01').read_bytes(), spss()['spss1p.b01'])

    def test_new_firmware_of_the_secure_processor_is_noticed(self):
        provision.provision()
        self.assertFalse(provision.ta_changed_in_apnhlos(provision.current_state()))
        changed = bytearray(spss()['spss1p.mdt'])
        changed[9] = 1
        write(self.root / 'new/spss1p.mdt', bytes(changed))
        run('mcopy', '-o', '-i', self.root / 'apnhlos.img', self.root / 'new/spss1p.mdt', '::image/',
            env=dict(os.environ, MTOOLS_SKIP_CHECK='1'))
        self.detach()
        self.loops.clear()
        for path in (self.root / 'labels').iterdir():
            path.unlink()
        for name in ('apnhlos', 'sec_efs', 'super'):
            self.label(name, self.root / (name + '.img'))
        self.assertTrue(provision.ta_changed_in_apnhlos(provision.current_state()))
        provision.provision()
        self.assertEqual((self.root / 'usr/lib/firmware/updates/spss1p.mdt').read_bytes(), bytes(changed))


if __name__ == '__main__':
    unittest.main(verbosity=1)
