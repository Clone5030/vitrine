"""Exercise inline and outlined callback layouts without a Spotify binary."""
import struct
import copy
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from target_patterns import offline_success_layout
import pixie_target


class CallbackLayoutTest(unittest.TestCase):
    def fixture(self, outlined):
        data = bytearray(0x400)
        success, target, helper = 0x40, 0x100, 0x200
        data[success:success + 52] = bytes.fromhex(
            'ff4301d1f44f03a9fd7b04a9fd030191'
            '130040f92000c03de003803d20c0c03ce0c3803c688640f8000540f9ff2300b9e1030091')
        struct.pack_into('<I', data, success + 0x34, 0x94000000 | ((target - success - 0x34) // 4))
        entry = 'f44fbea9fd7b01a9fd430091' + ('e30301aa' if outlined else 'e20301aa') + 'f30300aa282040b91f090071'
        data[target:target + 28] = bytes.fromhex(entry)
        struct.pack_into('<II', data, target + 0x1c,
                         0x54000000 | ((0x70 - 0x1c) // 4 << 5),
                         0x35000008 | ((0x88 - 0x20) // 4 << 5))
        if outlined:
            data[target + 0x24:target + 0x38] = bytes.fromhex('600e40f900000094290940f90211009120013fd6')
            struct.pack_into('<I', data, target + 0x28, 0x94000000 | ((helper - target - 0x28) // 4))
            data[helper:helper + 16] = bytes.fromhex('611640f9689240f9090040f9c0035fd6')
        else:
            data[target + 0x24:target + 0x3c] = bytes.fromhex('600e40f9689240f9090040f9290940f90111009120013fd6')
        return data, success, target, helper

    def resolve(self, data, success):
        with patch('target_patterns.layout', return_value=(None, None, [(b'__TEXT', 0, 0, 0, len(data), 5)], None)):
            return offline_success_layout(data, success)

    def test_inline_and_outlined(self):
        for outlined in (False, True):
            data, success, _, helper = self.fixture(outlined)
            result = self.resolve(data, success)
            self.assertEqual(result['owner_descriptor'], '0x120')
            self.assertEqual('helper_guard' in result, outlined)
            self.assertEqual(bytes.fromhex(result['entry_guard']['bytes']), data[0x100:0x124])
            if outlined:
                self.assertEqual(result['helper_guard']['offset'], hex(helper))
                self.assertEqual(bytes.fromhex(result['helper_guard']['bytes']), data[helper:helper + 16])

    def test_outline_changes_fail_closed(self):
        for where in ('call', 'helper', 'callsite'):
            data, success, target, helper = self.fixture(True)
            if where == 'call':
                struct.pack_into('<I', data, target + 0x28, 0x940003ff)
            elif where == 'helper':
                data[helper] ^= 1
            else:
                data[target + 0x30] ^= 1
            with self.assertRaises(ValueError):
                self.resolve(data, success)

    def test_register_allocation_and_instruction_order(self):
        def ldr(dst, base, displacement):
            return 0xf9400000 | (displacement // 8 << 10) | (base << 5) | dst

        def add(dst, base, displacement):
            return 0x91000000 | (displacement << 10) | (base << 5) | dst

        def blr(register):
            return 0xd63f0000 | (register << 5)

        data, success, target, _ = self.fixture(False)
        # The independent owner and receiver loads can be interchanged and
        # scratch registers can change without changing the call's meaning.
        struct.pack_into('<6I', data, target + 0x24,
                         ldr(10, 19, 0x120), ldr(0, 19, 0x18),
                         ldr(11, 0, 0), ldr(11, 11, 0x10), add(1, 10, 4), blr(11))
        self.assertEqual(self.resolve(data, success)['owner_descriptor'], '0x120')

        data, success, target, helper = self.fixture(True)
        struct.pack_into('<4I', data, helper, ldr(11, 0, 0), ldr(10, 19, 0x120),
                         ldr(1, 19, 0x28), 0xd65f03c0)
        struct.pack_into('<3I', data, target + 0x2c,
                         ldr(11, 11, 0x10), add(2, 10, 4), blr(11))
        result = self.resolve(data, success)
        self.assertEqual(result['owner_descriptor'], '0x120')
        self.assertEqual(bytes.fromhex(result['helper_guard']['bytes']), data[helper:helper + 16])

    def test_move_and_nop_are_tracked(self):
        data, success, target, _ = self.fixture(False)
        instructions = list(struct.unpack_from('<6I', data, target + 0x24))
        # Move the descriptor to x10, then use it as the add's input.
        instructions[4] = 0x91001141  # add x1, x10, #4
        instructions.insert(2, 0xaa0803ea)  # mov x10, x8
        instructions.insert(4, 0xd503201f)  # nop
        struct.pack_into('<8I', data, target + 0x24, *instructions)
        result = self.resolve(data, success)
        self.assertEqual(result['owner_descriptor'], '0x120')
        self.assertEqual(len(bytes.fromhex(result['guard1']['bytes'])), 32)

    def test_incorrect_data_flow_is_rejected(self):
        for where, replacement in ((0x24, 0xf9401260),  # different receiver field
                                   (0x2c, 0xf9400409),  # wrong vtable base
                                   (0x34, 0x91001501),  # wrong descriptor offset
                                   (0x38, 0xd63f0100)): # different call target
            data, success, target, _ = self.fixture(False)
            struct.pack_into('<I', data, target + where, replacement)
            with self.subTest(where=where), self.assertRaises(ValueError):
                self.resolve(data, success)

    def test_header_rejects_unsafe_guard_lengths(self):
        for index, size in ((0, 0), (0, 41), (1, 41), (2, 11), (3, 13)):
            profile = copy.deepcopy(pixie_target.PROFILE)
            profile['export_layout']['guards'][index]['bytes'] = '00' * size
            with self.subTest(index=index, size=size), patch.object(pixie_target, 'PROFILE', profile):
                with self.assertRaises(ValueError):
                    pixie_target.export_layout_header()

    def test_callback_argument_clobber_is_rejected(self):
        for outlined in (False, True):
            data, success, target, _ = self.fixture(outlined)
            call = target + (0x34 if outlined else 0x38)
            original = struct.unpack_from('<I', data, call)[0]
            struct.pack_into('<II', data, call, 0xaa1303e3 if outlined else 0xaa1303e2, original)
            with self.subTest(outlined=outlined), self.assertRaises(ValueError):
                self.resolve(data, success)

    def test_unverified_load_and_platform_register_are_rejected(self):
        for instruction in (0xf941026a, 0xaa1303f2, 0xf9400e6a):  # unused load; x18; repeated load
            data, success, target, _ = self.fixture(False)
            original = struct.unpack_from('<I', data, target + 0x38)[0]
            struct.pack_into('<II', data, target + 0x38, instruction, original)
            with self.subTest(instruction=instruction), self.assertRaises(ValueError):
                self.resolve(data, success)

    def test_descriptor_cannot_alias_receiver_or_companion(self):
        for displacement in (0x18,):
            data, success, target, _ = self.fixture(False)
            struct.pack_into('<I', data, target + 0x28,
                             0xf9400000 | (displacement // 8 << 10) | (19 << 5) | 8)
            with self.subTest(displacement=displacement), self.assertRaises(ValueError):
                self.resolve(data, success)
        data, success, _, helper = self.fixture(True)
        struct.pack_into('<I', data, helper + 4, 0xf9401668)  # descriptor aliases companion
        with self.assertRaises(ValueError):
            self.resolve(data, success)
        data, success, target, _ = self.fixture(False)
        struct.pack_into('<I', data, target + 0x28, 0xf9401668)
        self.assertEqual(self.resolve(data, success)['owner_descriptor'], '0x28')

    def test_owner_input_can_be_used_before_receiver_load(self):
        data, success, target, _ = self.fixture(False)
        guard = struct.unpack_from('<6I', data, target + 0x24)
        descriptor_from_x0 = (guard[1] & ~(31 << 5)) | (0 << 5)
        struct.pack_into('<6I', data, target + 0x24,
                         descriptor_from_x0, guard[0], *guard[2:])
        self.assertEqual(self.resolve(data, success)['owner_descriptor'], '0x120')

    def test_wrong_branches_are_rejected(self):
        for offset, instruction in ((0x1c, 0xd503201f), (0x20, 0x35000008),
                                    (0x20, 0x35000349)):
            data, success, target, _ = self.fixture(False)
            struct.pack_into('<I', data, target + offset, instruction)
            with self.subTest(offset=offset, instruction=instruction), self.assertRaises(ValueError):
                self.resolve(data, success)


if __name__ == '__main__':
    unittest.main()
