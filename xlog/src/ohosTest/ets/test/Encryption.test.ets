import { describe, it, beforeEach, afterEach, expect } from '@ohos/hypium';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';
import { TestSupport } from './TestSupport';

const TEST_PUB_KEY: string = '2c307bb887061eb43517ef837ae9e1e337cbf965c1b034eb0952fa906a7c895192d2fe2a3bb81eb47940cdd5ed74ab116f3bc392693f4176b2523767a57ff91f';

function runEncryptedCase(caseName: string, mode: LogMode, sentinel: string, prefixTag: string): void {
  const dir = TestSupport.prepareDir(caseName);
  const prefix = TestSupport.uniquePrefix(prefixTag);
  const builder = new XLogBuilder();
  builder.logDir = dir;
  builder.namePrefix = prefix;
  builder.logLevel = LogLevel.LEVEL_ALL;
  builder.mode = mode;
  builder.consoleLog = false;
  builder.pubKey = TEST_PUB_KEY;
  builder.maxFileSize = 50 * 1024 * 1024;
  builder.maxAliveTime = 86400;

  expect(XLog.init(builder)).assertTrue();
  XLog.i('encryption', sentinel);
  XLog.flushLog();
  XLog.closeLog();

  const entries: Record<string, string[]> = {};
  entries[prefix] = [sentinel];
  TestSupport.writeManifest(caseName, entries);
}

export default function encryptionTest() {
  describe('Encryption', () => {
    beforeEach(() => {
      XLog.closeLog();
    });
    afterEach(() => {
      XLog.closeLog();
    });

    it('writes decryptable sync encrypted logs', 0, () => {
      runEncryptedCase('crypt_sync', LogMode.Sync, 'CRYPT_SYNC_SENTINEL_9b1', 'cryptsync');
    });

    it('writes decryptable async encrypted logs', 0, () => {
      runEncryptedCase('crypt_async', LogMode.Async, 'CRYPT_ASYNC_SENTINEL_9b2', 'cryptasync');
    });

    it('rejects a syntactically valid point that is not on secp256k1', 0, () => {
      const dir = TestSupport.prepareDir('crypt_invalid_point');
      const builder = new XLogBuilder();
      builder.logDir = dir;
      builder.namePrefix = TestSupport.uniquePrefix('badpoint');
      builder.logLevel = LogLevel.LEVEL_ALL;
      builder.mode = LogMode.Sync;
      builder.pubKey = '0'.repeat(128);
      expect(XLog.init(builder)).assertFalse();
    });
  });
}
