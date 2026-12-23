import { describe, it, beforeEach, afterEach, expect } from '@ohos/hypium';
import { fileIo as fs } from '@kit.CoreFileKit';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';
import { TestSupport } from './TestSupport';

function builder(logDir: string, prefix: string): XLogBuilder {
  const config = new XLogBuilder();
  config.logDir = logDir;
  config.namePrefix = prefix;
  config.logLevel = LogLevel.LEVEL_ALL;
  config.mode = LogMode.Sync;
  config.consoleLog = false;
  return config;
}

function writeFile(path: string, content: string): void {
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, content);
  } finally {
    fs.closeSync(file);
  }
}

export default function fileSystemTest() {
  describe('FileSystemEdges', () => {
    beforeEach(() => {
      XLog.closeLog();
    });
    afterEach(() => {
      XLog.closeLog();
    });

    it('creates nested directories and reuses an existing directory', 0, () => {
      const caseName = 'dir_existing';
      const dir = TestSupport.rootDir() + '/dir_existing/a/b/c';
      const prefix = TestSupport.uniquePrefix('existing');
      const sentinel = 'EXISTING_DIR_SENTINEL_7a1';

      expect(XLog.init(builder(dir, prefix))).assertTrue();
      XLog.closeLog();
      expect(XLog.init(builder(dir, prefix))).assertTrue();
      XLog.i('fs', sentinel);
      XLog.closeLog();

      const entries: Record<string, string[]> = {};
      entries[prefix] = [sentinel];
      TestSupport.writeManifest(caseName, entries);
    });

    it('rejects a regular file used as logDir', 0, () => {
      const caseName = 'dir_is_file';
      const dir = TestSupport.prepareDir(caseName);
      const filePath = dir + '/not-a-directory';
      writeFile(filePath, 'x');

      expect(XLog.init(builder(filePath, TestSupport.uniquePrefix('fileDir')))).assertFalse();
      XLog.i('fs-fallback', 'must not throw after failed init');
    });

    it('rejects a read-only logDir', 0, () => {
      expect(XLog.init(builder('/proc/xlog-readonly-test',
        TestSupport.uniquePrefix('readonly')))).assertFalse();
    });

    it('rejects an overlong logDir', 0, () => {
      const base = TestSupport.rootDir() + '/dir_long';
      TestSupport.prepareDir('dir_long');
      const longDir = base + '/' + 'x'.repeat(300);
      expect(XLog.init(builder(longDir, TestSupport.uniquePrefix('longdir')))).assertFalse();

      const aggregateDir = TestSupport.rootDir() + '/a'.repeat(200);
      expect(XLog.init(builder(aggregateDir, TestSupport.uniquePrefix('aggdir')))).assertFalse();
    });

    it('enforces prefix UTF-8 byte boundary on device', 0, () => {
      const caseName = 'prefix_bytes';
      const dir = TestSupport.prepareDir(caseName);
      const acceptedPrefix = '中'.repeat(42);
      const sentinel = 'PREFIX_126_BYTES_7a2';

      expect(XLog.init(builder(dir, acceptedPrefix))).assertTrue();
      XLog.i('fs', sentinel);
      XLog.closeLog();

      expect(XLog.init(builder(dir, '中'.repeat(43)))).assertFalse();

      const entries: Record<string, string[]> = {};
      entries[acceptedPrefix] = [sentinel];
      TestSupport.writeManifest(caseName, entries);
    });

    it('rejects malformed pubKey before native init', 0, () => {
      const dir = TestSupport.prepareDir('bad_pubkey');
      const config = builder(dir, TestSupport.uniquePrefix('badkey'));
      config.pubKey = 'abc';
      expect(XLog.init(config)).assertFalse();
    });
  });
}
