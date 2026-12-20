import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from compare_patterns import compare
from generate_patterns_92 import generate


class ComparisonTest(unittest.TestCase):
    def test_reports_exact_and_changed_candidate(self):
        pattern = bytes(range(96))
        mask = bytearray(b'\xff' * 96)
        mask[80] = 0
        changed = bytearray(pattern)
        changed[81] ^= 1
        data = bytes(32) + pattern + bytes(32) + changed + bytes(32)
        catalog = {'reference_uuid': 'reference', 'signatures': [
            {'name': 'example', 'reference': '0x1000', 'offset': 32,
             'bytes': pattern.hex(), 'mask': mask.hex()}]}
        fake = (None, None, [(b'__TEXT', 0x1000, 0, 0, len(data), 5)], bytes(16))
        with patch('compare_patterns.layout', return_value=fake), patch('target_patterns.layout', return_value=fake):
            report = compare(data, catalog)
        item = report['patterns'][0]
        self.assertEqual(item['exact'], ['0x1040'])
        second = next(candidate for candidate in item['similar'] if candidate['address'] == '0x10c0')
        self.assertEqual(second['matched_instructions'], 23)
        self.assertEqual(second['changes'][0]['relative_offset'], 48)
        self.assertTrue(report['diagnostic_only'])

    def test_duplicate_names_rejected(self):
        fake = (None, None, [(b'__TEXT', 0, 0, 0, 16, 5)], bytes(16))
        catalog = {'signatures': [{'name': 'x'}, {'name': 'x'}]}
        with patch('compare_patterns.layout', return_value=fake), self.assertRaises(ValueError):
            compare(bytes(16), catalog)

    def test_partial_instruction_rejected(self):
        fake = (None, None, [(b'__TEXT', 0, 0, 0, 64, 5)], bytes(16))
        catalog = {'signatures': [{'name': 'x', 'bytes': '00' * 33}]}
        with patch('compare_patterns.layout', return_value=fake), self.assertRaises(ValueError):
            compare(bytes(64), catalog)

    def test_generator_rejects_mismatched_profile(self):
        fake = (None, None, [(b'__TEXT', 0x1000, 0, 0, 64, 5)], bytes(16))
        profile = {'uuid': 'ff' * 16, 'spotify_version': '9.2.9', 'spotify_build': '1'}
        with patch('generate_patterns_92.layout', return_value=fake):
            with self.assertRaisesRegex(ValueError, 'UUID'):
                generate(bytes(64), profile)
            profile.update(uuid='00' * 16, trace_points=[{'name': 'Success', 'address': '0x1000',
                                                          'original': 'ffffffff'}],
                           export_patch={'points': []})
            with self.assertRaisesRegex(ValueError, 'original instructions'):
                generate(bytes(64), profile)


if __name__ == '__main__':
    unittest.main()
