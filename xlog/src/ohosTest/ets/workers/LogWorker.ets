import worker, { MessageEvents, ThreadWorkerGlobalScope } from '@ohos.worker';
import process from '@ohos.process';
import xlog from 'libmarsxlog.so';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';

class WorkerRequest {
  dir: string = '';
  prefix: string = '';
  sentinel: string = '';
  maxFileSize: number = 0;
  behavior: string = 'race';
}

const workerPort: ThreadWorkerGlobalScope = worker.workerPort;

workerPort.onmessage = (event: MessageEvents) => {
  const request = JSON.parse(event.data as string) as WorkerRequest;
  if (request.behavior === 'directWrite') {
    for (let i = 0; i < 3000; i++) {
      xlog.logWrite2(0, LogLevel.LEVEL_INFO, 'direct-write', 'LogWorker.ets', 'directWrite', 1,
        0, 0, 0, request.sentinel + '_' + i.toString());
    }
    xlog.appenderFlush(0, true);
    workerPort.postMessage('written:' + request.prefix);
    return;
  }

  const builder = new XLogBuilder();
  builder.logDir = request.dir;
  builder.namePrefix = request.prefix;
  builder.logLevel = LogLevel.LEVEL_ALL;
  builder.mode = LogMode.Sync;
  builder.consoleLog = false;
  builder.maxFileSize = request.maxFileSize;
  builder.maxAliveTime = 86400;

  const initialized = XLog.init(builder);
  if (initialized) {
    XLog.i('worker-race', request.sentinel);
    XLog.flushLog();
  }

  let acceptedOwnerSetters = 0;
  if (initialized) {
    const expectAccepted = (action: () => void): void => {
      try {
        action();
        acceptedOwnerSetters++;
      } catch (error) {
        // The returned count is asserted by the device test.
      }
    };
    expectAccepted(() => xlog.setLogLevel(0, LogLevel.LEVEL_ALL));
    expectAccepted(() => xlog.setMaxFileSize(0, request.maxFileSize));
    expectAccepted(() => xlog.setMaxAliveTime(0, 86400));
    expectAccepted(() => xlog.setConsoleLogOpen(0, false));
    expectAccepted(() => xlog.setAppenderMode(0, LogMode.Sync));
  }

  let rejectedSetters = 0;
  if (!initialized) {
    const expectRejected = (action: () => void): void => {
      try {
        action();
      } catch (error) {
        rejectedSetters++;
      }
    };
    expectRejected(() => xlog.setLogLevel(0, LogLevel.LEVEL_NONE));
    expectRejected(() => xlog.setMaxFileSize(0, 123456));
    expectRejected(() => xlog.setMaxAliveTime(0, 86401));
    expectRejected(() => xlog.setConsoleLogOpen(0, true));
    expectRejected(() => xlog.setAppenderMode(0, LogMode.Sync));
  }

  const result = process.pid.toString() + ':' + process.tid.toString() + ':'
    + initialized.toString() + ':' + rejectedSetters.toString() + ':' + acceptedOwnerSetters.toString();
  workerPort.postMessage(result);

  if (initialized && request.behavior === 'abandon') {
    setTimeout(() => {
    }, 600000);
  } else if (initialized) {
    setTimeout(() => {
      XLog.i('worker-race', request.sentinel + '_AFTER_NON_OWNER_CLOSE');
      XLog.flushLog();
      XLog.closeLog();
      workerPort.postMessage('closed:' + request.prefix);
    }, 300);
  } else {
    XLog.closeLog();
    workerPort.postMessage('closed:' + request.prefix);
  }
};
