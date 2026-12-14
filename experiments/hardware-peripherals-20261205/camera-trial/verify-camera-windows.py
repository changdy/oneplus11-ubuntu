from ctypes import WinDLL, WinError, byref, c_ulong, get_last_error, wintypes
import gzip
from hashlib import file_digest
import importlib.util
import msvcrt
from pathlib import Path
from shutil import disk_usage
from struct import unpack_from
import subprocess
import tempfile
from zipfile import ZipFile


HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('offline_build', HERE.parent / 'recover-windows.py')
offline = importlib.util.module_from_spec(spec)
spec.loader.exec_module(offline)

from dissect.util.stream import RangeStream


QEMU = HERE.parents[1] / 'host/vm/qemu/qemu-system-aarch64.exe'
FIXTURE = '/tmp/salami-qemu-imx890.Gu6eJgR2'
KERNEL = offline.BASE.removesuffix('/artifacts') + '/work/kernel-build/arch/arm64/boot/Image'
LOG = HERE / 'qemu-camera-id-windows.log'
WINDOWS_RESERVE = 64 * 1024**2
FSCTL_SET_SPARSE = 0x000900C4

ioctl = WinDLL('kernel32', use_last_error=True).DeviceIoControl
ioctl.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPVOID, wintypes.DWORD,
                  wintypes.LPVOID, wintypes.DWORD, wintypes.LPDWORD, wintypes.LPVOID]
ioctl.restype = wintypes.BOOL


def mark_sparse(file):
    count = c_ulong()
    handle = msvcrt.get_osfhandle(file.fileno())
    if not ioctl(handle, FSCTL_SET_SPARSE, None, 0, None, 0, byref(count), None):
        raise WinError(get_last_error())


def check_space(directory):
    if disk_usage(directory).free < WINDOWS_RESERVE:
        raise OSError('Host free space reached the replay reserve')


def stage_kernel(fs, archive, destination):
    kernel = offline.get_regular(fs, KERNEL)
    board_dtb = archive.read('camera-identify-trial.dtb')
    with archive.open('boot-camera-identify.img') as image, kernel.open() as source:
        header = image.read(4096)
        if not header.startswith(b'ANDROID!') or unpack_from('<I', header, 40)[0] != 4:
            raise ValueError('Unexpected Android boot header')
        if unpack_from('<I', header, 8)[0] != kernel.size + len(board_dtb):
            raise ValueError('The recovered boot payload size does not match the paired kernel')
        with gzip.open(destination, 'xb', compresslevel=3) as target:
            while chunk := source.read(1024 * 1024):
                if image.read(len(chunk)) != chunk:
                    raise ValueError('The replay kernel differs from the verified camera boot image')
                check_space(destination.parent)
                target.write(chunk)
        if image.read(len(board_dtb)) != board_dtb:
            raise ValueError('The recovered camera boot contains the wrong DTB')


def stage_fixture(fs, destination, expected_module):
    inode = offline.get_regular(fs, f'{FIXTURE}/usb.img')
    if inode.size != 128 * 1024**2:
        raise ValueError('Unexpected size for the existing synthetic USB fixture')
    with inode.open() as source:
        fixture_fs = offline.ExtFS(RangeStream(source, 1024**2, inode.size - 2 * 1024**2))
        with offline.get_regular(fixture_fs, '/camera/imx890.ko').open() as module:
            if file_digest(module, 'sha256').hexdigest() != expected_module:
                raise ValueError('The virtual USB fixture contains a different IMX890 module')
        source.seek(0)
        with destination.open('x+b') as disk:
            mark_sparse(disk)
            zero = bytes(1024 * 1024)
            while chunk := source.read(len(zero)):
                if chunk == zero[:len(chunk)]:
                    disk.seek(len(chunk), 1)
                else:
                    check_space(destination.parent)
                    disk.write(chunk)
            disk.truncate(inode.size)


def main():
    expected_manifest = (HERE / 'camera-SHA256SUMS.txt').read_text()
    expected = offline.decode_manifest(expected_manifest)
    archive_path = HERE / 'camera-verified-recovery.zip'
    offline.verify_archive(archive_path, expected, expected_manifest)
    with tempfile.TemporaryDirectory(prefix='imx890-windows-', dir=HERE) as directory:
        scratch = Path(directory)
        kernel, fixture, dtb = (scratch / name for name in ('Image.gz', 'usb.img', 'camera.dtb'))
        with offline.VHD.open('rb') as disk, ZipFile(archive_path) as archive:
            fs = offline.ExtFS(offline.VHDX(disk))
            stage_kernel(fs, archive, kernel)
            stage_fixture(fs, fixture, expected['imx890.ko'])
            with offline.get_regular(fs, f'{FIXTURE}/camera.dtb').open() as source:
                dtb.write_bytes(source.read())
        print('Verified the recovered kernel prefix and the IMX890 module used by the virtual fixture', flush=True)
        with LOG.open('wb') as log:
            subprocess.run([
                str(QEMU), '-machine', 'virt', '-cpu', 'cortex-a72', '-m', '768', '-smp', '2',
                '-kernel', str(kernel), '-dtb', str(dtb), '-device', 'qemu-xhci,id=xhci',
                '-drive', f'if=none,id=rootusb,format=raw,file={fixture}',
                '-device', 'usb-storage,bus=xhci.0,drive=rootusb', '-nographic', '-serial', 'stdio',
                '-monitor', 'none', '-nic', 'none', '-no-reboot',
            ], stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
               creationflags=subprocess.CREATE_NO_WINDOW, timeout=120, check=True)
    log = LOG.read_text(errors='replace')
    for marker in ('chip id mismatch: 890!=891', 'returned 0x0890', 'SALAMI_CAMERA_ID_QEMU_PASS'):
        if marker not in log:
            raise ValueError(f'Missing the Windows QEMU output marker: {marker}')
    if 'Kernel panic' in log:
        raise ValueError('The Windows QEMU replay logged a kernel panic')
    print('Windows ARM64 QEMU rejected the wrong ID, bound the correct sensor and powered down')


if __name__ == '__main__':
    main()
