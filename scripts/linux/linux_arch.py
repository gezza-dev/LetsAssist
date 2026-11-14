"""Native Linux architecture names shared by build audits and packages."""
import platform


def architecture(machine=None):
    machine = platform.machine() if machine is None else machine
    names = {
        'x86_64': ('amd64', 'x86_64-linux-gnu', 'x86_64-unknown-linux-gnu', 'Advanced Micro Devices X86-64'),
        'aarch64': ('arm64', 'aarch64-linux-gnu', 'aarch64-unknown-linux-gnu', 'AArch64'),
    }
    if machine not in names:
        raise RuntimeError(f'Unsupported Linux architecture: {machine}')
    deb, multiarch, rust, elf = names[machine]
    return dict(machine=machine, deb=deb, multiarch=multiarch, rust=rust, elf=elf)
