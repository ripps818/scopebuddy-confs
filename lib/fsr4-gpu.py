#!/usr/bin/env python3
"""lib/fsr4-gpu.py: print "<pci device> <family> <revision>" of the first AMD GPU, read from the amdgpu kernel driver.

FSR 4.1.2's amdxcffx64.dll picks its model from the family/revision AMD's Windows kernel driver reports; Wine has no
answer, so FSR4 Injector's amdxc64 shim reads this from a file next to it (fsr4injector.gpu). The values come from the
same place RADV gets them (AMDGPU_INFO_DEV_INFO), so the model choice stays AMD's own. Exit 1 when nothing is found.
Adapted from FSR4 Injector (Rayekkk, BSD-3-Clause, fsr4_gpu.py). Standard library only."""
import ctypes, fcntl, glob, os, struct, sys

DRM_IOCTL_AMDGPU_INFO = (1 << 30) | (32 << 16) | (ord("d") << 8) | (0x40 + 0x05)
AMDGPU_INFO_DEV_INFO = 0x16
KNOWN = {0x150E: (150, 20)}   # Radeon 890M, used only when the ioctl fails


def sysfs_int(node, name):
    with open(f"/sys/class/drm/{os.path.basename(node)}/device/{name}") as f:
        return int(f.read(), 16)


def main():
    for node in sorted(glob.glob("/dev/dri/renderD*")):
        try:
            if sysfs_int(node, "vendor") != 0x1002:
                continue
        except (OSError, ValueError):
            continue
        try:
            out = ctypes.create_string_buffer(256)
            req = struct.pack("<QII16x", ctypes.addressof(out), len(out), AMDGPU_INFO_DEV_INFO)
            fd = os.open(node, os.O_RDWR | os.O_CLOEXEC)
            try:
                fcntl.ioctl(fd, DRM_IOCTL_AMDGPU_INFO, req)
            finally:
                os.close(fd)
            device, _chip_rev, rev, _pci_rev, family = struct.unpack_from("<5I", out.raw)
        except (OSError, ValueError):
            try:
                device = sysfs_int(node, "device")
            except (OSError, ValueError):
                continue
            if device not in KNOWN:
                continue
            family, rev = KNOWN[device]
        print(f"{device} {family} {rev}")
        return 0
    return 1


if __name__ == '__main__':
    sys.exit(main())
