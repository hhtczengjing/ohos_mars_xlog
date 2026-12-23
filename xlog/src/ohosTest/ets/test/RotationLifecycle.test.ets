import { describe, it, beforeEach, afterEach, expect } from '@ohos/hypium';
import { fileIo as fs } from '@kit.CoreFileKit';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';
import { TestSupport } from './TestSupport';

const KB: number = 1024;

function createBuilder(caseName: string, prefix: string, mode: LogMode,
  maxFileSize: number = 64 * KB): XLogBuilder {
  const builder = new XLogBuilder();
  builder.logDir = TestSupport.prepareDir(caseName);
  builder.namePrefix = prefix;
  builder.logLevel = LogLevel.LEVEL_ALL;
  builder.mode = mode;
  builder.consoleLog = false;
  builder.maxFileSize = maxFileSize;
  builder.maxAliveTime = 7 * 24 * 60 * 60;
  return builder;
}

function batchMessage(index: number): string {
  let state = (index + 1) * 2654435761;
  let text = '';
  for (let i = 0; i < 160; i++) {
    state = (state * 1103515245 + 12345) >>> 0;
    text += String.fromCharCode(65 + (state % 26));
  }
  return 'batch-' + index.toString() + '-' + text;
}

function xlogFiles(dir: string, prefix: string): string[] {
  return fs.listFileSync(dir).filter((name: string) => {
    return name.startsWith(prefix) && name.endsWith('.xlog');
  });
}

function processStatusValue(key: string): number {
  try {
    const status = fs.readTextSync('/proc/self/status');
    const lines = status.split('\n');
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].startsWith(key + ':')) {
        return parseInt(lines[i].substring(key.length + 1).trim(), 10);
      }
    }
  } catch (error) {
    return -1;
  }
  return -1;
}

function delay(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, ms);
  });
}

function totalSize(dir: string, files: string[]): number {
  let total = 0;
  for (let i = 0; i < files.length; i++) {
    total += fs.statSync(dir + '/' + files[i]).size;
  }
  return total;
}

export default function rotationLifecycleTest() {
  describe('RotationAndLifecycle', () => {
    beforeEach(() => {
      XLog.closeLog();
    });
    afterEach(() => {
      XLog.closeLog();
    });

    it('rotates sync logs near 64 KiB', 0, () => {
      const caseName = 'rotation_sync';
      const prefix = TestSupport.uniquePrefix('rotsync');
      const first = 'ROT_SYNC_FIRST_8b1';
      const last = 'ROT_SYNC_LAST_8b2';
      const builder = createBuilder(caseName, prefix, LogMode.Sync);

      expect(XLog.init(builder)).assertTrue();
      for (let i = 0; i < 1000; i++) {
        XLog.i('rotsync', (i === 0 ? first + ' ' : '') + batchMessage(i)
          + (i === 999 ? ' ' + last : ''));
      }
      XLog.flushLog();
      XLog.closeLog();

      const files = xlogFiles(builder.logDir, prefix);
      expect(files.length >= 2).assertTrue();
      expect(totalSize(builder.logDir, files) > 64 * KB).assertTrue();
      for (let i = 0; i < files.length; i++) {
        const size = fs.statSync(builder.logDir + '/' + files[i]).size;
        expect(size > 0).assertTrue();
        expect(size <= 96 * KB).assertTrue();
      }

      const entries: Record<string, string[]> = {};
      entries[prefix] = [first, last];
      TestSupport.writeManifest(caseName, entries);
    });

    it('rotates async logs near 64 KiB', 0, () => {
      const caseName = 'rotation_async';
      const prefix = TestSupport.uniquePrefix('rotasync');
      const first = 'ROT_ASYNC_FIRST_8b3';
      const last = 'ROT_ASYNC_LAST_8b4';
      const builder = createBuilder(caseName, prefix, LogMode.Async);

      expect(XLog.init(builder)).assertTrue();
      for (let i = 0; i < 1000; i++) {
        XLog.i('rotasync', (i === 0 ? first + ' ' : '') + batchMessage(i)
          + (i === 999 ? ' ' + last : ''));
      }
      XLog.flushLog();
      XLog.closeLog();

      const files = xlogFiles(builder.logDir, prefix);
      expect(files.length >= 2).assertTrue();
      expect(totalSize(builder.logDir, files) > 64 * KB).assertTrue();
      for (let i = 0; i < files.length; i++) {
        expect(fs.statSync(builder.logDir + '/' + files[i]).size > 0).assertTrue();
      }

      const entries: Record<string, string[]> = {};
      entries[prefix] = [first, last];
      TestSupport.writeManifest(caseName, entries);
    });

    it('does not split when maxFileSize is zero', 0, () => {
      const caseName = 'rotation_zero';
      const prefix = TestSupport.uniquePrefix('rotzero');
      const last = 'ROT_ZERO_LAST_8b5';
      const builder = createBuilder(caseName, prefix, LogMode.Sync, 0);

      expect(XLog.init(builder)).assertTrue();
      for (let i = 0; i < 1000; i++) {
        XLog.i('rotzero', batchMessage(i) + (i === 999 ? ' ' + last : ''));
      }
      XLog.flushLog();
      XLog.closeLog();

      const files = xlogFiles(builder.logDir, prefix);
      expect(files.length).assertEqual(1);

      const entries: Record<string, string[]> = {};
      entries[prefix] = [last];
      TestSupport.writeManifest(caseName, entries);
    });

    it('survives 20 close/re-init rounds and keeps appending', 0, async () => {
      const caseName = 'reinit_20';
      const prefix = TestSupport.uniquePrefix('reinit20');
      const builder = createBuilder(caseName, prefix, LogMode.Sync, 50 * 1024 * 1024);
      const tokens: string[] = [];
      const threadsBefore = processStatusValue('Threads');
      const rssBefore = processStatusValue('VmRSS');

      expect(XLog.init(builder)).assertTrue();
      const beforeFiles = xlogFiles(builder.logDir, prefix);
      const beforeSize = beforeFiles.length > 0 ? totalSize(builder.logDir, beforeFiles) : 0;

      for (let round = 0; round < 20; round++) {
        const token = 'REINIT_ROUND_' + round.toString() + '_8c' + round.toString();
        tokens.push(token);
        if (round > 0) {
          expect(XLog.init(builder)).assertTrue();
        }
        XLog.i('reinit', token + ' ' + batchMessage(round));
        XLog.flushLog();
        XLog.closeLog();
      }

      const files = xlogFiles(builder.logDir, prefix);
      const afterSize = totalSize(builder.logDir, files);
      expect(afterSize > beforeSize).assertTrue();

      await delay(6000);
      const threadsAfter = processStatusValue('Threads');
      const rssAfter = processStatusValue('VmRSS');
      TestSupport.log('reinit metrics threads=' + threadsBefore + '->' + threadsAfter
        + ' rssKb=' + rssBefore + '->' + rssAfter);
      if (threadsBefore > 0 && threadsAfter > 0) {
        expect(threadsAfter <= threadsBefore + 3).assertTrue();
      }

      const entries: Record<string, string[]> = {};
      entries[prefix] = tokens;
      TestSupport.writeManifest(caseName, entries);
    });

  });
}
