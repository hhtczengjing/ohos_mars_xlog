import { describe, it, beforeEach, afterEach, expect } from '@ohos/hypium';
import xlog from 'libmarsxlog.so';
import { XLog, LogMode, LogLevel } from '../../../../Index';
import { LogConfig } from '../../../main/ets/LogConfig';
import { CompressMode, CompressLevel } from '../../../main/ets/Types';
import { TestSupport } from './TestSupport';

function runZstdCase(caseName: string, mode: LogMode, prefixTag: string, sentinel: string): void {
  const dir = TestSupport.prepareDir(caseName);
  const prefix = TestSupport.uniquePrefix(prefixTag);
  const config = new LogConfig();
  config.level = LogLevel.LEVEL_ALL;
  config.mode = mode;
  config.logDir = dir;
  config.namePrefix = prefix;
  config.pubKey = '';
  config.compressMode = CompressMode.ZSTD;
  config.compressLevel = CompressLevel.ZSTD_COMPRESS_LEVEL6;
  config.cacheDir = '';
  config.cacheDays = 0;

  const ownerToken = xlog.appenderOpen(config, 0, 86400, false);
  expect(ownerToken > 0).assertTrue();
  xlog.logWrite2(0, LogLevel.LEVEL_INFO, 'zstd', 'zstd_test.ets', 'runZstdCase', 1, 0, 0, 0, sentinel);
  xlog.appenderFlush(0, true);
  expect(xlog.appenderClose(ownerToken)).assertTrue();

  const entries: Record<string, string[]> = {};
  entries[prefix] = [sentinel];
  TestSupport.writeManifest(caseName, entries);
}

export default function compressionTest() {
  describe('Compression', () => {
    beforeEach(() => {
      XLog.closeLog();
    });
    afterEach(() => {
      XLog.closeLog();
    });

    it('writes sync zstd-named records as raw payloads', 0, () => {
      runZstdCase('zstd_sync', LogMode.Sync, 'zstdsync', 'ZSTD_SYNC_SENTINEL_6e1');
    });

    it('writes async zstd records', 0, () => {
      runZstdCase('zstd_async', LogMode.Async, 'zstdasync', 'ZSTD_ASYNC_SENTINEL_6e2');
    });
  });
}
