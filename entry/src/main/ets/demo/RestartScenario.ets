import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { XLog, XLogBuilder, LogLevel, LogMode } from '@devzeng/xlog';

export class RestartScenario {
  static run(filesDir: string, runId: string, phase: string): void {
    const dir = filesDir + '/xlog-device-tests/restart_' + runId;
    let exists = false;
    try {
      exists = fs.statSync(dir).isDirectory();
    } catch (error) {
      exists = false;
    }
    if (!exists) {
      fs.mkdirSync(dir, true);
    }
    const prefix = 'restart_' + runId;
    const sentinel = 'RESTART_' + phase.toUpperCase() + '_' + runId;

    const builder = new XLogBuilder();
    builder.logDir = dir;
    builder.namePrefix = prefix;
    builder.logLevel = LogLevel.LEVEL_ALL;
    builder.mode = LogMode.Sync;
    builder.consoleLog = false;
    builder.maxFileSize = 50 * 1024 * 1024;
    builder.maxAliveTime = 86400;

    if (!XLog.init(builder)) {
      throw new Error('restart init failed: ' + phase);
    }
    XLog.i('restart', sentinel);
    XLog.flushLog();

    if (phase === 'B') {
      const entries: Record<string, string[]> = {};
      entries[prefix] = ['RESTART_A_' + runId, 'RESTART_B_' + runId];
      const manifest = dir + '/manifest.json';
      const file = fs.openSync(manifest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, JSON.stringify(entries));
      } finally {
        fs.closeSync(file);
      }
      XLog.closeLog();
    }

    hilog.info(0x0000, 'XLogRestart', 'ready ' + phase + ' ' + dir);
  }
}
