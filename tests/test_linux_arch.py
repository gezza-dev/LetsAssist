#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import unittest
spec = importlib.util.spec_from_file_location('linux_arch',Path(__file__).resolve().parents[1]/'scripts/linux/linux_arch.py')
module = importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
class ArchitectureTests(unittest.TestCase):
    def test_amd64(self):
        self.assertEqual(module.architecture('x86_64')['deb'],'amd64')
        self.assertEqual(module.architecture('x86_64')['elf'],'Advanced Micro Devices X86-64')
    def test_arm64(self):
        result=module.architecture('aarch64')
        self.assertEqual(result['deb'],'arm64')
        self.assertEqual(result['elf'],'AArch64')
        self.assertEqual(result['multiarch'],'aarch64-linux-gnu')
        self.assertEqual(result['rust'],'aarch64-unknown-linux-gnu')
    def test_reject_other_architectures(self):
        for machine in ('i686','armv7l','riscv64',''):
            with self.assertRaises(RuntimeError):module.architecture(machine)
if __name__=='__main__':unittest.main()
