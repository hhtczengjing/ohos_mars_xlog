import { describe, it, expect } from '@ohos/hypium';
import { fileIo as fs } from '@kit.CoreFileKit';
import { TestSupport } from './TestSupport';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';

export default function abilityTest() {
  describe('DeviceTestInfrastructure', () => {
    it('smoke_canAccessAppFilesDir', 0, () => {
      const dir = TestSupport.prepareDir('smoke');
      TestSupport.log('smoke dir=' + dir);

      expect(dir).assertContain('/files/');
      expect(fs.accessSync(dir, fs.AccessModeType.EXIST)).assertTrue();

      fs.rmdirSync(dir);
      expect(fs.accessSync(dir, fs.AccessModeType.EXIST)).assertFalse();
    });

    it('smoke_writesDecodableXlog', 0, () => {
      const caseName = 'smoke_xlog';
      const dir = TestSupport.prepareDir(caseName);
      const prefix = TestSupport.uniquePrefix('smoke');
      const sentinel = 'SMOKE_SENTINEL_20261222_7f3a9c';

      const builder = new XLogBuilder();
      builder.logDir = dir;
      builder.namePrefix = prefix;
      builder.logLevel = LogLevel.LEVEL_ALL;
      builder.mode = LogMode.Sync;
      builder.consoleLog = false;

      expect(XLog.init(builder)).assertTrue();
      XLog.i('smoke-tag', sentinel);
      XLog.flushLog();
      XLog.closeLog();

      const entries: Record<string, string> = {};
      entries[prefix] = sentinel;
      TestSupport.writeManifest(caseName, entries);
      TestSupport.log('smoke xlog dir=' + dir + ', prefix=' + prefix);
    });
  });
}
