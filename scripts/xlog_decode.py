#!/usr/bin/env python3
"""Decode unencrypted mars xlog records used by the HarmonyOS tests.

The upstream helper is Python 2 and imports zstandard unconditionally. This
module keeps the same record layout, exposes decode_bytes/decode_file, and
only requires zstandard for zstd-compressed records.
"""

from __future__ import annotations

import argparse
import struct
import sys
import zlib
from pathlib import Path

MAGIC_NO_COMPRESS_START = 0x03
MAGIC_COMPRESS_START = 0x04
MAGIC_COMPRESS_START1 = 0x05
MAGIC_SYNC_ZLIB_START = 0x06
MAGIC_ASYNC_ZLIB_START = 0x07
MAGIC_NO_COMPRESS_NO_CRYPT_START = 0x08
MAGIC_COMPRESS_NO_CRYPT_START = 0x09
MAGIC_SYNC_ZSTD_START = 0x0A
MAGIC_SYNC_NO_CRYPT_ZSTD_START = 0x0B
MAGIC_ASYNC_ZSTD_START = 0x0C
MAGIC_ASYNC_NO_CRYPT_ZSTD_START = 0x0D
MAGIC_END = 0x00

LEGACY_KEY_MAGICS = {MAGIC_NO_COMPRESS_START, MAGIC_COMPRESS_START, MAGIC_COMPRESS_START1}
SUPPORTED_MAGICS = {
    MAGIC_NO_COMPRESS_START,
    MAGIC_COMPRESS_START,
    MAGIC_COMPRESS_START1,
    MAGIC_SYNC_ZLIB_START,
    MAGIC_ASYNC_ZLIB_START,
    MAGIC_NO_COMPRESS_NO_CRYPT_START,
    MAGIC_COMPRESS_NO_CRYPT_START,
    MAGIC_SYNC_ZSTD_START,
    MAGIC_SYNC_NO_CRYPT_ZSTD_START,
    MAGIC_ASYNC_ZSTD_START,
    MAGIC_ASYNC_NO_CRYPT_ZSTD_START,
}


class XLogDecodeError(ValueError):
    pass


def _crypt_key_length(magic: int) -> int:
    return 4 if magic in LEGACY_KEY_MAGICS else 64


def _record_header(data: bytes, offset: int) -> tuple[int, int, int]:
    """Return (header_length, payload_length, next_offset)."""
    if offset >= len(data):
        raise XLogDecodeError(f"record at {offset} is truncated")

    magic = data[offset]
    if magic not in SUPPORTED_MAGICS:
        raise XLogDecodeError(f"unsupported magic 0x{magic:02x} at {offset}")

    key_len = _crypt_key_length(magic)
    header_len = 1 + 2 + 1 + 1 + 4 + key_len
    if offset + header_len > len(data):
        raise XLogDecodeError(f"truncated header at {offset}")

    payload_len = struct.unpack_from("<I", data, offset + 5)[0]
    payload_start = offset + header_len
    end_marker = payload_start + payload_len
    if end_marker >= len(data):
        raise XLogDecodeError(f"truncated payload at {offset}")
    if data[end_marker] != MAGIC_END:
        raise XLogDecodeError(f"missing end marker at {end_marker}")

    return header_len, payload_len, end_marker + 1


def _valid_record(data: bytes, offset: int) -> bool:
    try:
        _record_header(data, offset)
        return True
    except XLogDecodeError:
        return False


def _find_record(data: bytes, start: int) -> int:
    for offset in range(start, len(data)):
        if data[offset] in SUPPORTED_MAGICS and _valid_record(data, offset):
            return offset
    return -1


def _zstd_decompress(payload: bytes) -> bytes:
    try:
        import zstandard as zstd  # type: ignore[import-not-found]
    except ImportError as exc:
        raise XLogDecodeError("zstd record requires the 'zstandard' Python package") from exc

    try:
        return zstd.ZstdDecompressor().decompress(payload)
    except Exception:
        # Streaming frames may not expose the uncompressed content size.
        try:
            reader = zstd.ZstdDecompressor().stream_reader(payload)
            return reader.read()
        except Exception as exc:
            raise XLogDecodeError("failed to decompress zstd record") from exc


def _tea_decrypt_block(block: bytes, key: bytes) -> bytes:
    v0, v1 = struct.unpack("<II", block)
    k0, k1, k2, k3 = struct.unpack("<IIII", key[:16])
    delta = 0x9E3779B9
    mask = 0xFFFFFFFF
    total = (delta << 4) & mask
    for _ in range(16):
        v1 = (v1 - (((v0 << 4) + k2) ^ (v0 + total) ^ ((v0 >> 5) + k3))) & mask
        v0 = (v0 - (((v1 << 4) + k0) ^ (v1 + total) ^ ((v1 >> 5) + k1))) & mask
        total = (total - delta) & mask
    return struct.pack("<II", v0, v1)


def _decrypt_async_payload(payload: bytes, client_public_key: bytes,
                           private_key_hex: str | None) -> bytes:
    if not private_key_hex:
        raise XLogDecodeError("encrypted async record requires --private-key")

    try:
        from cryptography.hazmat.primitives.asymmetric import ec
    except ImportError as exc:
        raise XLogDecodeError("encrypted records require the 'cryptography' package") from exc

    try:
        private_value = int(private_key_hex, 16)
        private_key = ec.derive_private_key(private_value, ec.SECP256K1())
        x = int.from_bytes(client_public_key[:32], "big")
        y = int.from_bytes(client_public_key[32:64], "big")
        peer_key = ec.EllipticCurvePublicNumbers(x, y, ec.SECP256K1()).public_key()
        ecdh_key = private_key.exchange(ec.ECDH(), peer_key)
    except Exception as exc:
        raise XLogDecodeError("failed to derive xlog ECDH key") from exc

    block_count = len(payload) // 8
    decrypted = bytearray(len(payload))
    for index in range(block_count):
        start = index * 8
        decrypted[start:start + 8] = _tea_decrypt_block(payload[start:start + 8], ecdh_key)
    remainder = block_count * 8
    decrypted[remainder:] = payload[remainder:]
    return bytes(decrypted)


def _decompress_record(magic: int, payload: bytes) -> bytes:
    if magic in {MAGIC_NO_COMPRESS_START, MAGIC_NO_COMPRESS_NO_CRYPT_START,
                 MAGIC_SYNC_ZLIB_START, MAGIC_SYNC_ZSTD_START,
                 MAGIC_SYNC_NO_CRYPT_ZSTD_START}:
        # Upstream copies sync payloads directly, including both zstd-named magics.
        return payload
    if magic in {MAGIC_COMPRESS_START, MAGIC_COMPRESS_NO_CRYPT_START}:
        return zlib.decompress(payload, -zlib.MAX_WBITS)
    if magic == MAGIC_COMPRESS_START1:
        chunks = bytearray()
        cursor = 0
        while cursor + 2 <= len(payload):
            chunk_len = struct.unpack_from("<H", payload, cursor)[0]
            cursor += 2
            if chunk_len == 0 or cursor + chunk_len > len(payload):
                raise XLogDecodeError("invalid streamed zlib chunk")
            chunks.extend(payload[cursor:cursor + chunk_len])
            cursor += chunk_len
        return zlib.decompress(bytes(chunks), -zlib.MAX_WBITS)
    if magic in {MAGIC_ASYNC_ZSTD_START, MAGIC_ASYNC_NO_CRYPT_ZSTD_START}:
        return _zstd_decompress(payload)

    raise XLogDecodeError(f"unsupported compression magic 0x{magic:02x}")


def decode_bytes(data: bytes, private_key_hex: str | None = None, strict: bool = False) -> bytes:
    if not data:
        raise XLogDecodeError("empty xlog")

    offset = _find_record(data, 0)
    if offset < 0:
        raise XLogDecodeError("no valid xlog record found")
    if strict and offset != 0:
        raise XLogDecodeError(f"undecoded leading data before first record at {offset}")

    output = bytearray()
    inflate: zlib.Decompress | None = None
    while offset >= 0 and offset < len(data):
        magic = data[offset]
        header_len, payload_len, next_offset = _record_header(data, offset)
        payload_start = offset + header_len
        payload = data[payload_start:payload_start + payload_len]
        try:
            if magic in {MAGIC_ASYNC_ZLIB_START, MAGIC_ASYNC_ZSTD_START}:
                client_public_key = data[offset + 9:offset + 9 + 64]
                payload = _decrypt_async_payload(payload, client_public_key, private_key_hex)

            # Async zlib records are fragments of one continuous stream. Keep
            # the decompressor until it reports EOF, then start a new stream.
            if magic in {MAGIC_COMPRESS_START,
                          MAGIC_ASYNC_ZLIB_START, MAGIC_COMPRESS_NO_CRYPT_START}:
                if inflate is None or inflate.eof:
                    inflate = zlib.decompressobj(-zlib.MAX_WBITS)
                output.extend(inflate.decompress(payload))
            else:
                inflate = None
                output.extend(_decompress_record(magic, payload))
        except zlib.error as exc:
            raise XLogDecodeError(f"zlib decompression failed at record {offset}: {exc}") from exc

        if next_offset >= len(data):
            break
        if _valid_record(data, next_offset):
            offset = next_offset
        else:
            following_offset = _find_record(data, next_offset)
            if strict and following_offset > next_offset:
                raise XLogDecodeError(
                    f"undecoded gap between {next_offset} and {following_offset}")
            offset = following_offset
            inflate = None
            if offset < 0:
                if strict and any(data[next_offset:]):
                    raise XLogDecodeError(f"non-zero trailing data after {next_offset}")
                break

    return bytes(output)


def decode_file(path: str | Path, private_key_hex: str | None = None, strict: bool = False) -> bytes:
    return decode_bytes(Path(path).read_bytes(), private_key_hex, strict)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Decode unencrypted mars xlog files")
    parser.add_argument("input", help="input .xlog file")
    parser.add_argument("output", nargs="?", help="output text file; defaults to stdout")
    parser.add_argument("--private-key", help="secp256k1 private key as 64 hex characters")
    args = parser.parse_args(argv)

    try:
        decoded = decode_file(args.input, args.private_key)
    except (OSError, XLogDecodeError, zlib.error) as exc:
        print(f"decode failed: {exc}", file=sys.stderr)
        return 1

    if args.output:
        Path(args.output).write_bytes(decoded)
    else:
        sys.stdout.buffer.write(decoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
