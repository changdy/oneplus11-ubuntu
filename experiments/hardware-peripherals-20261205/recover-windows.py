from hashlib import file_digest, sha256
from pathlib import Path
from shutil import disk_usage
import stat
import sys
import zipfile


HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / 'win-offline-python'))

from dissect.extfs.extfs import ExtFS
from dissect.hypervisor.disk.vhdx import VHDX


VHD = HERE.parent / 'host/wsl-distro/ext4.vhdx'
CAMERA = (HERE / 'camera-trial/camera-package-path.txt').read_text().strip()
SSC = (HERE / 'ssc-measurement-output-path.txt').read_text().strip() + '/artifacts'
BASE = '/opt/salami-build/phosh-peripherals-20261205T155157Z/artifacts'
SSC_DIGEST = '131aedeff860d9d752866d7f5e6227fab079b6a12e65fbd55f0de69d0cfdf247'
BASE_DIGEST = 'd5757950f7b1ca005ff7a27304f9a1fcb640142853db70e01f982e931febc4c8'


def decode_manifest(manifest):
    entries = {}
    for line in manifest.rstrip().splitlines():
        digest, name = line.split(maxsplit=1)
        if not all(c in '0123456789abcdef' for c in digest) or len(digest) != 64:
            raise ValueError(f'Invalid SHA-256 digest in {name}')
        if name != Path(name).name or '/' in name or '\\' in name or name in entries:
            raise ValueError(f'Unexpected manifest path {name}')
        entries[name] = digest
    return entries


def get_regular(fs, path):
    inode = fs.get(path)
    if not stat.S_ISREG(inode.inode.i_mode):
        raise ValueError(f'Expected a regular file at {path}')
    return inode


def read_manifest(fs, directory):
    with get_regular(fs, f'{directory}/SHA256SUMS').open() as source:
        return source.read(16_384).decode('ascii')


def verify(fs, directory, entries):
    for name, expected in entries.items():
        inode = get_regular(fs, f'{directory}/{name}')
        with inode.open() as source:
            actual = file_digest(source, 'sha256').hexdigest()
        if actual != expected:
            raise ValueError(f'{name} SHA-256 mismatch, expected {expected}, read {actual}')
        print(f'{name}: OK ({inode.size} bytes)', flush=True)


def archive_artifacts(fs, directory, entries, manifest, output):
    if output.exists():
        verify_archive(output, entries, manifest)
        print(f'Reverified existing {output.name} ({output.stat().st_size} bytes)', flush=True)
        return
    pending = output.with_suffix('.partial')
    reserved = pending.open('xb')
    try:
        with reserved, zipfile.ZipFile(reserved, 'w', zipfile.ZIP_DEFLATED, compresslevel=3) as archive:
            for name, expected in entries.items():
                digest = sha256()
                inode = get_regular(fs, f'{directory}/{name}')
                with inode.open() as source, archive.open(name, 'w', force_zip64=True) as target:
                    while chunk := source.read(1024 * 1024):
                        if disk_usage(output.parent).free < 64 * 1024**2:
                            raise OSError('Insufficient host space to finish the verified archive')
                        target.write(chunk)
                        digest.update(chunk)
                if digest.hexdigest() != expected:
                    raise ValueError(f'{name} changed during archive creation')
            archive.writestr('SHA256SUMS', manifest)
        verify_archive(pending, entries, manifest)
        pending.replace(output)
    except BaseException:
        pending.unlink(missing_ok=True)
        raise
    print(f'Archived and reverified {output.name} ({output.stat().st_size} bytes)', flush=True)


def verify_archive(path, entries, manifest):
    with zipfile.ZipFile(path) as archive:
        if sorted(archive.namelist()) != sorted([*entries, 'SHA256SUMS']):
            raise ValueError('Unexpected members in the recovered camera archive')
        if archive.read('SHA256SUMS').decode('ascii') != manifest:
            raise ValueError('The recovered archive contains a different manifest')
        for name, expected in entries.items():
            with archive.open(name) as source:
                if file_digest(source, 'sha256').hexdigest() != expected:
                    raise ValueError(f'{name} failed the extracted archive SHA-256 check')


def main():
    initial_stat = VHD.stat()
    with VHD.open('rb') as disk:
        fs = ExtFS(VHDX(disk))
        print(f'Opened ext4 read-only, block size {fs.block_size}', flush=True)
        camera_manifest = (HERE / 'camera-trial/camera-SHA256SUMS.txt').read_text()
        camera_entries = decode_manifest(camera_manifest)
        if decode_manifest(read_manifest(fs, CAMERA)) != camera_entries:
            raise ValueError('Camera manifest differs from the pre-failure Windows copy')
        print('Camera artifacts', flush=True)
        verify(fs, CAMERA, camera_entries)
        archive_artifacts(fs, CAMERA, camera_entries, camera_manifest,
                          HERE / 'camera-trial/camera-verified-recovery.zip')

        print('SSC RAM probe verified inside the controlled build disk', flush=True)
        ssc_entries = decode_manifest(read_manifest(fs, SSC))
        if ssc_entries['boot-ramprobe.img'] != SSC_DIGEST:
            raise ValueError('SSC boot checksum differs from the pre-failure record')
        verify(fs, SSC, ssc_entries)

        print('Paired Phosh baseline verified inside the build disk', flush=True)
        base_entries = decode_manifest(read_manifest(fs, BASE))
        if base_entries['boot-phosh-usb.img'] != BASE_DIGEST:
            raise ValueError('Phosh boot checksum differs from the pre-failure record')
        verify(fs, BASE, base_entries)

    final_stat = VHD.stat()
    if initial_stat.st_size != final_stat.st_size or initial_stat.st_mtime_ns != final_stat.st_mtime_ns:
        raise RuntimeError(f'Build disk metadata changed during recovery: '
                           f'{initial_stat.st_size} bytes/{initial_stat.st_mtime_ns} to '
                           f'{final_stat.st_size} bytes/{final_stat.st_mtime_ns}')
    print('Build disk length and modification time are unchanged', flush=True)


if __name__ == '__main__':
    main()
