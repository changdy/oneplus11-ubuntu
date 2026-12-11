"""Recover the modem filesystem from the matching OnePlus OTA via HTTPS ranges."""

import argparse
import bz2
import hashlib
import io
import lzma
from pathlib import Path
import struct
import subprocess
import urllib.request
import zipfile

from update_metadata_pb2 import DeltaArchiveManifest, InstallOperation, Signatures


URL = "https://component-ota-afs.coloros.com/component-ota/25/06/20/cd0afbfefd724621b19e03817d0a1f8f.zip"
FINGERPRINT = "OnePlus/PHB110/OP591BL1:15/TP1A.220905.001/T.194ac4a_5096fb_4e37bc:user/release-keys"
CHUNK = 16 * 1024 * 1024


class RemoteZip(io.RawIOBase):
    def __init__(self):
        self.position = 0
        self.cache_start = 0
        self.cache = b""
        with urllib.request.urlopen(urllib.request.Request(URL, method="HEAD"), timeout=30) as response:
            self.size = int(response.headers["Content-Length"])

    def tell(self):
        return self.position

    def seek(self, offset, whence=io.SEEK_SET):
        origin = {io.SEEK_SET: 0, io.SEEK_CUR: self.position, io.SEEK_END: self.size}[whence]
        position = origin + offset
        if position < 0:
            raise ValueError("negative offset")
        self.position = position
        return position

    def read(self, count=-1):
        start = self.position
        stop = self.size if count < 0 else min(start + count, self.size)
        if stop <= start:
            return b""
        if stop - start > CHUNK:
            raise ValueError("range too large")
        if not (self.cache_start <= start and stop <= self.cache_start + len(self.cache)):
            window_end = min(self.size, start + CHUNK)
            req = urllib.request.Request(URL, headers={"Range": f"bytes={start}-{window_end - 1}"})
            with urllib.request.urlopen(req, timeout=45) as response:
                expected = f"bytes {start}-{window_end - 1}/{self.size}"
                if response.status != 206 or response.headers["Content-Range"] != expected:
                    raise ValueError("unexpected server range")
                self.cache = response.read(window_end - start + 1)
            if len(self.cache) != window_end - start:
                raise ValueError("short range")
            self.cache_start = start
        self.position = stop
        return self.cache[start - self.cache_start:stop - self.cache_start]


def verify_manifest(work, header_and_manifest, signature_bytes):
    metadata_file = work / "payload-metadata.bin"
    signature_file = work / "metadata.sig"
    metadata_file.write_bytes(header_and_manifest)
    signatures = Signatures.FromString(signature_bytes)
    with zipfile.ZipFile(work / "phone-otacerts.zip") as certs:
        for cert_name in certs.namelist():
            cert = certs.read(cert_name)
            if not cert:
                continue
            key = subprocess.run(
                ["openssl", "x509", "-pubkey", "-noout"], input=cert, capture_output=True, check=True
            ).stdout
            key_file = work / "phone-ota-public.pem"
            key_file.write_bytes(key)
            for signature in signatures.signatures:
                length = signature.unpadded_signature_size or len(signature.data)
                signature_file.write_bytes(signature.data[:length])
                result = subprocess.run(
                    ["openssl", "dgst", "-sha256", "-verify", key_file, "-signature", signature_file, metadata_file],
                    capture_output=True, text=True
                )
                if result.returncode == 0:
                    print(f"Payload metadata signed by phone OTA certificate {cert_name}", flush=True)
                    return
    raise ValueError("no signature matches a certificate from this OnePlus")


def extract_partition(work, payload, data_start, manifest, partition_name):
    partition, = [item for item in manifest.partitions if item.partition_name == partition_name]
    if partition.HasField("old_partition_info"):
        raise ValueError("the OTA requires a base partition")
    types = {InstallOperation.Type.Name(op.type) for op in partition.operations}
    print(f"{partition_name}: {partition.new_partition_info.size} bytes, "
          f"{len(partition.operations)} operations, {sorted(types)}", flush=True)
    decoders = {
        InstallOperation.REPLACE: bytes,
        InstallOperation.REPLACE_BZ: bz2.decompress,
        InstallOperation.REPLACE_XZ: lzma.decompress,
    }
    image_path = work / f"{partition_name}.img"
    partial = image_path.with_suffix(".img.partial")
    with partial.open("w+b") as image:
        image.truncate(partition.new_partition_info.size)
        for op in partition.operations:
            size = sum(extent.num_blocks for extent in op.dst_extents) * manifest.block_size
            if op.type == InstallOperation.ZERO:
                blocks = bytes(size)
            else:
                payload.seek(data_start + op.data_offset)
                compressed = payload.read(op.data_length)
                if hashlib.sha256(compressed).digest() != op.data_sha256_hash:
                    raise ValueError("operation SHA-256 mismatch")
                blocks = decoders[op.type](compressed)
                if len(blocks) != size:
                    raise ValueError("unexpected decoded operation size")
            position = 0
            for extent in op.dst_extents:
                image.seek(extent.start_block * manifest.block_size)
                length = extent.num_blocks * manifest.block_size
                image.write(blocks[position:position + length])
                position += length
        image.seek(0)
        digest = hashlib.file_digest(image, "sha256")
    if digest.digest() != partition.new_partition_info.hash:
        raise ValueError("extracted partition SHA-256 mismatch")
    partial.replace(image_path)
    print(f"{image_path.name} SHA-256 verified: {digest.hexdigest()}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path, help="Directory containing phone-otacerts.zip")
    parser.add_argument("--ota", type=Path, help="Use a local copy of the signed OTA")
    parser.add_argument(
        "--partition", action="append",
        choices=("modem", "system", "system_ext", "product", "my_product", "my_carrier", "my_region", "vendor"),
        help="Partition to extract, repeat for multiple partitions (default: modem)",
    )
    args = parser.parse_args()
    work = args.work.resolve(strict=True)
    partitions = tuple(dict.fromkeys(args.partition or ["modem"]))
    if not (work / "phone-otacerts.zip").is_file():
        parser.error("phone-otacerts.zip is required in the work directory")
    for name in partitions:
        image = work / f"{name}.img"
        if image.exists() or image.is_symlink():
            parser.error(f"{image.name} already exists")
    with (args.ota.open("rb") if args.ota else RemoteZip()) as remote, zipfile.ZipFile(remote) as ota:
        metadata = ota.read("META-INF/com/android/metadata")
        if f"post-build={FINGERPRINT}".encode() not in metadata.splitlines():
            raise ValueError("OTA is for a different ColorOS build")
        (work / "ota-metadata.txt").write_bytes(metadata)
        entry = ota.getinfo("payload.bin")
        if entry.compress_type != zipfile.ZIP_STORED:
            raise ValueError("payload.bin must be seekable without decompression")
        remote.seek(entry.header_offset)
        local = remote.read(30)
        if local[:4] != b"PK\x03\x04":
            raise ValueError("invalid ZIP local header")
        name_size, extra_size = struct.unpack_from("<HH", local, 26)
        remote.seek(name_size + extra_size, io.SEEK_CUR)
        header = remote.read(24)
        magic, version, manifest_size, signature_size = struct.unpack(">4sQQI", header)
        if (magic, version) != (b"CrAU", 2) or not (0 < manifest_size + signature_size < CHUNK):
            raise ValueError("unexpected payload header")
        manifest_bytes = remote.read(manifest_size)
        verify_manifest(work, header + manifest_bytes, remote.read(signature_size))
        data_start = remote.tell()
        manifest = DeltaArchiveManifest.FromString(manifest_bytes)
        for name in partitions:
            extract_partition(work, remote, data_start, manifest, name)


if __name__ == "__main__":
    main()
