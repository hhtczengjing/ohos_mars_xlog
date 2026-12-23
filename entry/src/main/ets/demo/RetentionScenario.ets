import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { XLog, XLogBuilder, LogLevel, LogMode } from '@devzeng/xlog';

export class RetentionScenario {
  static run(filesDir: string, runId: string): void {
    const dir = filesDir + '/xlog-device-tests/retention_' + runId;
    let exists = false;
    try {
      exists = fs.statSync(dir).isDirectory();
    } catch (error) {
      exists = false;
    }
    if (!exists) {
      fs.mkdirSync(dir, true);
    }

    const oldPrefix = 'expired_' + runId;
    const currentPrefix = 'current_' + runId;

    const oldBuilder = RetentionScenario.builder(dir, oldPrefix);
    oldBuilder.maxAliveTime = 86400;
    if (!XLog.init(oldBuilder)) {
      throw new Error('retention old init failed');
    }
    XLog.i('retention', 'expired file');
    XLog.flushLog();
    XLog.closeLog();

    const oldFiles = fs.listFileSync(dir).filter((name: string) => {
      return name.startsWith(oldPrefix) && name.endsWith('.xlog');
    });
    if (oldFiles.length === 0) {
      throw new Error('retention old file missing');
    }
    fs.utimes(dir + '/' + oldFiles[0], Date.now() - 3 * 24 * 60 * 60 * 1000);

    const currentBuilder = RetentionScenario.builder(dir, currentPrefix);
    currentBuilder.maxAliveTime = 86400;
    if (!XLog.init(currentBuilder)) {
      throw new Error('retention current init failed');
    }
    XLog.i('retention', 'RETENTION_CURRENT_' + runId);
    XLog.flushLog();

    const ready = dir + '/ready.json';
    const file = fs.openSync(ready, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, JSON.stringify({
        dir: dir,
        oldPrefix: oldPrefix,
        currentPrefix: currentPrefix
      }));
    } finally {
      fs.closeSync(file);
    }
    hilog.info(0x0000, 'XLogRetention', 'ready ' + dir);
  }

  private static builder(dir: string, prefix: string): XLogBuilder {
    const builder = new XLogBuilder();
    builder.logDir = dir;
    builder.namePrefix = prefix;
    builder.logLevel = LogLevel.LEVEL_ALL;
    builder.mode = LogMode.Sync;
    builder.consoleLog = false;
    builder.maxFileSize = 50 * 1024;
    builder.maxAliveTime = 7 * 24 * 60 * 60;
    return builder;
  }
}
