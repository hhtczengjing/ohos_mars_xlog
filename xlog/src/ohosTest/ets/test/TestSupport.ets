import { abilityDelegatorRegistry } from '@kit.TestKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TEST_DOMAIN: number = 0x0000;
const TEST_TAG: string = 'XLogDeviceTest';

export class TestSupport {
  static log(message: string): void {
    hilog.info(TEST_DOMAIN, TEST_TAG, '%{public}s', message);
  }

  static filesDir(): string {
    const context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
    return context.filesDir;
  }

  static rootDir(): string {
    return TestSupport.filesDir() + '/xlog-device-tests';
  }

  static prepareDir(caseName: string): string {
    const dir = TestSupport.rootDir() + '/' + caseName;
    let exists = false;
    try {
      exists = fs.statSync(dir).isDirectory();
    } catch (error) {
      exists = false;
    }
    if (!exists) {
      fs.mkdirSync(dir, true);
    }
    return dir;
  }

  static uniquePrefix(caseName: string): string {
    const safeName = caseName.replace(/[^A-Za-z0-9_-]/g, '_');
    return safeName + '_' + Date.now().toString();
  }

  static writeManifest(caseName: string, entries: Record<string, string | string[]>): void {
    TestSupport.writeJson(caseName, 'manifest.json', entries);
  }

  static writeForbidden(caseName: string, entries: Record<string, string[]>): void {
    TestSupport.writeJson(caseName, 'forbidden.json', entries);
  }

  private static writeJson(caseName: string, fileName: string, value: Object): void {
    const dir = TestSupport.prepareDir(caseName);
    const path = dir + '/' + fileName;
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, JSON.stringify(value));
    } finally {
      fs.closeSync(file);
    }
    TestSupport.log(fileName + '=' + path);
  }
}
