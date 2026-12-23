#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""What a tablet has to find in its own partitions for the reader to start.

  * the calibration, wherever inside EFS this One UI keeps it, also when the
    Android runtime cannot be read out of `super`;
  * the secure processor's firmware, whole, and where the kernel looks for it;
  * the name of that firmware, in the directory where spdaemon is started; and
  * a logical partition that `super` holds in more than one piece.

No root, no device, no partitions: the collectors are replaced and only the
decisions are exercised.
"""
import json
import os
from pathlib import Path
import runpy
import struct
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / 'packaging/ubuntu-gts9u-device/usr/libexec/ubuntu-gts9u-fingerprint-provision'
MODULE = runpy.run_path(str(HELPER))
# run_path hands back a copy of the globals; the functions keep the original,
# so a replacement has to go into the dictionary they actually read.
GLOBALS = MODULE['provision'].__globals__


class CalibrationSearch(unittest.TestCase):
    def efs(self, *relative_paths, size=16):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        for relative in relative_paths:
            path = root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b'x' * size)
        return root

    def find(self, root, limit=1024):
        return MODULE['efs_candidate'](root, MODULE['EFS_CALIBRATION_PATTERNS'], limit)

    def test_the_canonical_path_is_taken_first(self):
        root = self.efs('biometrics/meta/egis_calibration_data.bin',
                        'biometrics/backup/egis_calibration_data.bin')
        self.assertEqual(self.find(root).relative_to(root).as_posix(),
                         'biometrics/meta/egis_calibration_data.bin')

    def test_a_unit_that_keeps_it_elsewhere_is_still_read(self):
        for relative in ('biometrics/meta/egis_calibration_data_0.bin',
                         'biometrics/egis_calibration.bin',
                         'biometrics/sensor/meta/egis_calibration_data.bin',
                         'biometrics/meta/fp_calibration_data.bin'):
            with self.subTest(relative=relative):
                root = self.efs(relative)
                found = self.find(root)
                self.assertIsNotNone(found, relative)
                self.assertEqual(found.relative_to(root).as_posix(), relative)

    def test_nothing_plausible_is_not_a_calibration(self):
        root = self.efs('biometrics/meta/notes.txt', 'wifi/.mac.info')
        self.assertIsNone(self.find(root))

    def test_an_oversized_file_is_refused(self):
        root = self.efs('biometrics/meta/egis_calibration_data.bin', size=4096)
        self.assertIsNone(self.find(root, limit=1024))

    def test_a_directory_with_the_right_name_is_not_taken(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        (root / 'biometrics/meta/egis_calibration_data.bin').mkdir(parents=True)
        self.assertIsNone(self.find(root))

    def test_a_symlink_out_of_the_mount_is_not_taken(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        (root / 'biometrics/meta').mkdir(parents=True)
        outside = root / 'outside.bin'
        outside.write_bytes(b'x' * 16)
        (root / 'biometrics/meta/egis_calibration_data.bin').symlink_to(outside)
        self.assertIsNone(self.find(root))


def spss_mdt(*sizes, phentsize=32, elf_class=1):
    """The header of a secure processor image with segments of those sizes."""
    header = bytearray(52)
    header[:5] = b'\x7fELF' + bytes([elf_class])
    struct.pack_into('<I', header, 28, 52)
    struct.pack_into('<HH', header, 42, phentsize, len(sizes))
    return bytes(header) + b''.join(
        struct.pack('<8I', 1, 0, 0, 0, size, size, 0, 0) for size in sizes)


class SecureProcessorFirmware(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.firmware = self.root / 'firmware'
        self.kernel = self.root / 'kernel/updates'
        self.firmware.mkdir()
        (self.root / 'kernel').mkdir()
        self.fill(148, 4000, 3896)

    def fill(self, *sizes):
        (self.firmware / 'spss1p.mdt').write_bytes(spss_mdt(*sizes))
        for i, size in enumerate(sizes):
            if size:
                (self.firmware / ('spss1p.b%02d' % i)).write_bytes(b'x' * size)

    def publish(self):
        messages = []
        with patch.dict(GLOBALS, FIRMWARE=self.firmware, KERNEL_FIRMWARE=self.kernel,
                        log=messages.append):
            MODULE['publish_spss']()
        return messages

    def test_the_segments_come_from_the_header(self):
        self.assertEqual(MODULE['check_spss'](self.firmware),
                         ['spss1p.mdt', 'spss1p.b00', 'spss1p.b01', 'spss1p.b02'])

    def test_an_empty_segment_has_no_file(self):
        (self.firmware / 'spss1p.b01').unlink()
        self.fill(148, 0, 3896)
        self.assertEqual(MODULE['check_spss'](self.firmware),
                         ['spss1p.mdt', 'spss1p.b00', 'spss1p.b02'])

    def test_a_missing_or_cut_segment_is_refused(self):
        (self.firmware / 'spss1p.b01').write_bytes(b'x' * 3999)
        with self.assertRaisesRegex(MODULE['ProvisionError'], 'spss1p.b01'):
            MODULE['check_spss'](self.firmware)
        (self.firmware / 'spss1p.b01').unlink()
        with self.assertRaisesRegex(MODULE['ProvisionError'], 'spss1p.b01'):
            MODULE['check_spss'](self.firmware)

    def test_a_header_that_is_not_one_is_refused(self):
        for mdt in (b'', b'\x7fELF', spss_mdt(8, elf_class=2), spss_mdt(8, phentsize=56),
                    spss_mdt(), spss_mdt(8)[:-1], spss_mdt(1 << 30)):
            with self.subTest(length=len(mdt)), self.assertRaises(MODULE['ProvisionError']):
                MODULE['spss_segments'](mdt)

    def test_the_kernel_finds_it(self):
        self.assertEqual(self.publish(), [])
        for name in ('spss1p.mdt', 'spss1p.b00', 'spss1p.b01', 'spss1p.b02'):
            self.assertEqual((self.kernel / name).read_bytes(), (self.firmware / name).read_bytes())
        self.assertEqual(self.kernel.stat().st_mode & 0o777, 0o755)
        self.assertEqual(self.publish(), [])            # and again, as at every boot

    def test_a_link_that_points_elsewhere_is_replaced(self):
        self.kernel.mkdir()
        (self.kernel / 'spss1p.b00').symlink_to(self.root / 'nowhere')
        self.publish()
        self.assertEqual((self.kernel / 'spss1p.b00').read_bytes(), b'x' * 148)

    def test_a_file_that_somebody_put_there_is_left_alone(self):
        self.kernel.mkdir()
        (self.kernel / 'spss1p.b00').write_bytes(b'theirs')
        messages = self.publish()
        self.assertEqual((self.kernel / 'spss1p.b00').read_bytes(), b'theirs')
        self.assertEqual(len(messages), 1)

    def test_nothing_is_published_by_halves(self):
        (self.firmware / 'spss1p.b02').unlink()
        with self.assertRaises(MODULE['ProvisionError']):
            self.publish()
        self.assertFalse(self.kernel.exists())


class InstalledState(unittest.TestCase):
    def state(self, *names):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        for name in names:
            (root / name).write_bytes(spss_mdt(3) if name == 'spss1p.mdt' else b'xxx')
        with patch.dict(GLOBALS, FIRMWARE=root, RUNTIME=root / 'none', PROVENANCE=root / 'none'):
            return MODULE['current_state']()

    TAS = ('dualfp.b00', 'skeymast.b00', 'hwvault.b00', 'calib.dat')

    def test_a_tablet_provisioned_before_this_is_read_again(self):
        # What earlier versions leave: everything but the secure processor.
        self.assertFalse(self.state(*self.TAS, 'egoptbds.dat')['firmware'])

    def test_the_optical_blob_is_not_needed(self):
        self.assertTrue(self.state(*self.TAS, 'spss1p.mdt', 'spss1p.b00')['firmware'])


class LogicalPartitions(unittest.TestCase):
    def test_pieces_are_put_in_a_row(self):
        self.assertEqual(MODULE['dm_table']('/dev/super', [(1048576, 4096), (8388608, 1024)]),
                         '0 8 linear /dev/super 2048\n8 2 linear /dev/super 16384\n')


class RuntimeFailureKeepsTheFirmware(unittest.TestCase):
    def provision(self, runtime_error):
        """Run provision() with both collectors replaced; return the report."""
        state = tempfile.TemporaryDirectory()
        self.addCleanup(state.cleanup)
        root = Path(state.name)
        saved = {name: GLOBALS[name] for name in
                 ('STATE', 'PROVENANCE', 'MANIFEST', 'collect_firmware',
                  'collect_runtime', 'current_state', 'ensure_nvm_dirs', 'log',
                  'publish_spss', 'DEVICE_NODE')}
        self.addCleanup(lambda: GLOBALS.update(saved))

        def collect_firmware(stage, report):
            firmware = stage / 'firmware'
            firmware.mkdir(mode=0o700)
            (firmware / 'calib.dat').write_bytes(b'this unit')
            report['sources']['calib.dat'] = {'from': 'sec_efs:biometrics/meta/x.bin'}

        def collect_runtime(stage, report):
            runtime = stage / 'runtime'
            runtime.mkdir(mode=0o700)
            (runtime / 'bin').mkdir()
            if runtime_error is not None:
                raise runtime_error

        GLOBALS['DEVICE_NODE'] = root
        GLOBALS['STATE'] = root
        GLOBALS['PROVENANCE'] = root / 'provenance.json'
        GLOBALS['MANIFEST'] = root / 'runtime.sha256'
        GLOBALS['collect_firmware'] = collect_firmware
        GLOBALS['collect_runtime'] = collect_runtime
        GLOBALS['current_state'] = lambda: {'firmware': False, 'runtime': False,
                                           'runtime_complete': False, 'provenance': None}
        GLOBALS['ensure_nvm_dirs'] = lambda: None
        self.published = []
        GLOBALS['publish_spss'] = lambda: self.published.append(True)
        GLOBALS['log'] = lambda *_args: None

        error = None
        try:
            MODULE['provision'](force=True)
        except MODULE['ProvisionError'] as raised:
            error = raised
        report = json.loads((root / 'provenance.json').read_text())
        return root, report, error

    def setUp(self):
        if os.geteuid() != 0:
            self.skipTest('provision() refuses to run as anyone but root')

    def test_a_readable_tablet_provisions_both_halves(self):
        root, report, error = self.provision(None)
        self.assertIsNone(error)
        self.assertTrue((root / 'firmware/calib.dat').is_file())
        self.assertTrue((root / 'runtime').is_dir())
        self.assertTrue(report['runtime_complete'])
        self.assertEqual(report['warnings'], [])

    def test_an_unreadable_super_still_leaves_this_unit_calibrated(self):
        # A tablet with no Android any more, or a `super` layout this parser
        # does not know.
        root, report, error = self.provision(
            MODULE['ProvisionError']('super has no vendor partition'))
        self.assertTrue((root / 'firmware/calib.dat').is_file(),
                        'this unit lost its own calibration to a runtime failure')
        self.assertFalse((root / 'runtime').exists())
        self.assertEqual(self.published, [True])
        self.assertFalse(report['runtime_complete'])
        self.assertTrue(any('Android runtime could not be read' in w
                            for w in report['warnings']), report['warnings'])

    def test_the_owner_is_still_told_it_failed(self):
        root, report, error = self.provision(
            MODULE['ProvisionError']('super has no vendor partition'))
        self.assertIsNotNone(error, 'a half-provisioned tablet reported success')
        self.assertIn('Android runtime', str(error))

    def test_an_operating_system_error_is_caught_too(self):
        root, report, error = self.provision(OSError('loop device unavailable'))
        self.assertTrue((root / 'firmware/calib.dat').is_file())
        self.assertIsNotNone(error)


if __name__ == '__main__':
    unittest.main(verbosity=1)
