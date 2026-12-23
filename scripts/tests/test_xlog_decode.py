import struct
import unittest
import zlib
from pathlib import Path
from unittest import mock

from scripts.xlog_decode import XLogDecodeError, decode_bytes, decode_file

FIXTURES = Path(__file__).parent / "fixtures"
ZSTD_FRAME = bytes.fromhex(
    "28b52ffd0458b900005a5354445f4153594e435f53454e54494e454c5f326639e1081a47"
)
ZSTD_TEXT = b"ZSTD_ASYNC_SENTINEL_2f9"


def make_record(magic: int, payload: bytes, key_field: bytes = bytes(64)) -> bytes:
    # magic, seq, begin hour, end hour, length, key field, payload, end
    header = bytes([magic]) + struct.pack("<H", 1) + bytes([15, 15])
    header += struct.pack("<I", len(payload)) + key_field
    return header + payload + b"\x00"


def make_zlib_record(text: bytes) -> bytes:
    compressed = zlib.compressobj(6, zlib.DEFLATED, -zlib.MAX_WBITS)
    payload = compressed.compress(text) + compressed.flush()
    return make_record(0x09, payload)


def tea_encrypt_block(block: bytes, key: bytes) -> bytes:
    v0, v1 = struct.unpack("<II", block)
    k0, k1, k2, k3 = struct.unpack("<IIII", key[:16])
    delta = 0x9E3779B9
    mask = 0xFFFFFFFF
    total = 0
    for _ in range(16):
        total = (total + delta) & mask
        v0 = (v0 + (((v1 << 4) + k0) ^ (v1 + total) ^ ((v1 >> 5) + k1))) & mask
        v1 = (v1 + (((v0 << 4) + k2) ^ (v0 + total) ^ ((v0 >> 5) + k3))) & mask
    return struct.pack("<II", v0, v1)


def make_encrypted_async_record(magic: int, payload: bytes, private_key_hex: str) -> bytes:
    from cryptography.hazmat.primitives.asymmetric import ec

    server_private_key = ec.derive_private_key(int(private_key_hex, 16), ec.SECP256K1())
    client_private_key = ec.derive_private_key(7, ec.SECP256K1())
    ecdh_key = client_private_key.exchange(ec.ECDH(), server_private_key.public_key())

    encrypted = bytearray(payload)
    for offset in range(0, len(payload) - 7, 8):
        encrypted[offset:offset + 8] = tea_encrypt_block(payload[offset:offset + 8], ecdh_key)

    client_public_numbers = client_private_key.public_key().public_numbers()
    public_key = client_public_numbers.x.to_bytes(32, "big")
    public_key += client_public_numbers.y.to_bytes(32, "big")
    return make_record(magic, bytes(encrypted), public_key)


class XLogDecodeTest(unittest.TestCase):
    def decode_or_fail(self, data: bytes, private_key: str | None = None,
                       strict: bool = False) -> bytes:
        try:
            return decode_bytes(data, private_key, strict=strict)
        except XLogDecodeError as exc:
            raise AssertionError(f"unexpected decode failure: {exc}") from exc

    def assertDecodes(self, data: bytes, expected: bytes, private_key: str | None = None,
                      strict: bool = False) -> None:
        self.assertEqual(self.decode_or_fail(data, private_key, strict), expected)

    def test_decodes_generated_zlib_record(self):
        record = make_zlib_record(b"unique-sentinel-\xe4\xb8\xad")
        self.assertEqual(decode_bytes(record), b"unique-sentinel-\xe4\xb8\xad")

    def test_rejects_truncated_header(self):
        with self.assertRaises(XLogDecodeError):
            decode_bytes(b"\x09" + bytes(10))

    def test_strict_mode_rejects_nonzero_trailing_gap(self):
        record = make_zlib_record(b"payload")
        with self.assertRaises(XLogDecodeError):
            decode_bytes(record + b"corrupt-tail", strict=True)

    def test_reports_invalid_zlib_payload_as_decode_error(self):
        record = bytearray(make_zlib_record(b"payload"))
        record[73] = 0xFF
        with self.assertRaises(XLogDecodeError):
            decode_bytes(bytes(record))

    def test_all_sync_payload_magics_are_raw(self):
        for magic in (0x06, 0x08, 0x0A, 0x0B):
            with self.subTest(magic=f"0x{magic:02x}"):
                self.assertDecodes(make_record(magic, b"raw-sync-payload"), b"raw-sync-payload")

    def test_encrypted_async_zstd_decrypts_before_decompression(self):
        private_key = (FIXTURES / "test_secp256k1_priv.hex").read_text().strip()
        compressed_payload = b"0123456789abcdef"
        record = make_encrypted_async_record(0x0C, compressed_payload, private_key)

        with mock.patch("scripts.xlog_decode._zstd_decompress",
                        return_value=b"decoded-async-zstd") as decompress:
            decoded = self.decode_or_fail(record, private_key)

        self.assertEqual(decoded, b"decoded-async-zstd")
        decompress.assert_called_once_with(compressed_payload)

    def test_no_crypt_async_zstd_decodes_real_frame(self):
        try:
            import zstandard  # noqa: F401
        except ImportError:
            self.skipTest("zstandard Python package is unavailable")

        self.assertDecodes(make_record(0x0D, ZSTD_FRAME), ZSTD_TEXT)

    def test_encrypted_async_zstd_decodes_real_frame(self):
        try:
            import zstandard  # noqa: F401
        except ImportError:
            self.skipTest("zstandard Python package is unavailable")

        private_key = (FIXTURES / "test_secp256k1_priv.hex").read_text().strip()
        record = make_encrypted_async_record(0x0C, ZSTD_FRAME, private_key)
        self.assertDecodes(record, ZSTD_TEXT, private_key)

    def test_strict_mode_rejects_all_leading_gaps(self):
        record = make_zlib_record(b"payload")
        for prefix in (b"non-zero-garbage", bytes(16)):
            with self.subTest(prefix=prefix):
                with self.assertRaises(XLogDecodeError):
                    decode_bytes(prefix + record, strict=True)

    def test_non_strict_mode_still_scans_past_leading_bytes(self):
        record = make_zlib_record(b"payload")
        for prefix in (b"non-zero-garbage", bytes(16)):
            with self.subTest(prefix=prefix):
                self.assertDecodes(prefix + record, b"payload")

    def test_decodes_real_device_fixture(self):
        fixture = Path(__file__).parent / "fixtures" / "sample-sync-zlib.xlog"
        decoded = decode_file(fixture)
        self.assertIn(b"diagnostic message", decoded)
        self.assertGreater(len(decoded), 1000)

    def test_decodes_async_stream_across_records(self):
        fixture = Path(__file__).parent / "fixtures" / "sample-async-zlib.xlog"
        decoded = decode_file(fixture)
        self.assertIn(b"ASYNC_SHORT_SENTINEL_6c1", decoded)

    def test_decodes_encrypted_sync_and_async_fixtures(self):
        fixtures = Path(__file__).parent / "fixtures"
        private_key = (fixtures / "test_secp256k1_priv.hex").read_text().strip()

        sync_text = decode_file(fixtures / "sample-crypt-sync.xlog", private_key)
        self.assertIn(b"CRYPT_SYNC_SENTINEL_9b1", sync_text)

        async_text = decode_file(fixtures / "sample-crypt-async.xlog", private_key)
        self.assertIn(b"CRYPT_ASYNC_SENTINEL_9b2", async_text)


if __name__ == "__main__":
    unittest.main()
