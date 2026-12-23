import { describe, it, expect } from '@ohos/hypium';
import xlog from 'libmarsxlog.so';
import { LogConfig } from '../../../main/ets/LogConfig';
import { LogLevel, LogMode, CompressMode, CompressLevel } from '../../../main/ets/Types';

function throws(action: () => void): boolean {
  try {
    action();
    return false;
  } catch (error) {
    return true;
  }
}

function validConfig(): LogConfig {
  const config = new LogConfig();
  config.level = LogLevel.LEVEL_INFO;
  config.mode = LogMode.Async;
  config.logDir = '/tmp/xlog-napi-boundary';
  config.namePrefix = 'napi_boundary';
  config.pubKey = '';
  config.compressMode = CompressMode.ZLIB;
  config.compressLevel = CompressLevel.ZSTD_COMPRESS_LEVEL6;
  config.cacheDir = '';
  config.cacheDays = 0;
  return config;
}

export default function napiBoundaryTest() {
  describe('NapiBoundary', () => {
    it('rejects negative and unsafe numeric values', 0, () => {
      expect(throws(() => xlog.setMaxFileSize(0, -1))).assertTrue();
      expect(throws(() => xlog.setMaxFileSize(0, 9007199254740992))).assertTrue();
      expect(throws(() => xlog.setMaxAliveTime(0, -1))).assertTrue();
      expect(throws(() => xlog.setMaxAliveTime(0, NaN))).assertTrue();

      const wrongType = JSON.parse('"not-a-number"') as number;
      expect(throws(() => xlog.setMaxAliveTime(0, wrongType))).assertTrue();
    });

    it('accepts int32 boundary and restores default size', 0, () => {
      xlog.setMaxFileSize(0, 2147483648);
      xlog.setMaxFileSize(0, 50 * 1024 * 1024);
      expect(true).assertTrue();
    });

    it('rejects appenderClose without an owner token', 0, () => {
      const closeWithoutToken = xlog.appenderClose as () => boolean;
      expect(throws(closeWithoutToken)).assertTrue();
    });

    it('rejects incomplete config objects', 0, () => {
      const emptyConfig = JSON.parse('{}') as Object;
      expect(throws(() => xlog.appenderOpen(emptyConfig, 0, 86400, false))).assertTrue();
    });

    it('rejects invalid write levels and setter ranges at NAPI boundary', 0, () => {
      const write = (level: number): void => {
        xlog.logWrite2(0, level, 'tag', 'file', 'func', 0, 0, 0, 0, 'invalid-level');
      };
      expect(throws(() => write(-1))).assertTrue();
      expect(throws(() => write(6))).assertTrue();
      expect(throws(() => xlog.setLogLevel(0, -1))).assertTrue();
      expect(throws(() => xlog.setLogLevel(0, 7))).assertTrue();
      expect(throws(() => xlog.setAppenderMode(0, 2))).assertTrue();
    });

    it('validates paths and compression fields without ArkTS validator', 0, () => {
      const traversalPrefix = validConfig();
      traversalPrefix.namePrefix = '../escape';
      expect(throws(() => xlog.appenderOpen(traversalPrefix, 0, 86400, false))).assertTrue();

      const longDir = validConfig();
      longDir.logDir = 'a'.repeat(361);
      expect(throws(() => xlog.appenderOpen(longDir, 0, 86400, false))).assertTrue();

      const invalidCompressMode = validConfig();
      invalidCompressMode.compressMode = 2 as CompressMode;
      expect(throws(() => xlog.appenderOpen(invalidCompressMode, 0, 86400, false))).assertTrue();

      const invalidCompressLevel = validConfig();
      invalidCompressLevel.compressLevel = 0 as CompressLevel;
      expect(throws(() => xlog.appenderOpen(invalidCompressLevel, 0, 86400, false))).assertTrue();
    });
  });
}
