import { LoggerManager } from "./LoggerManager";
import { XLogBuilder } from "./XLogBuilder";
import { LogLevel } from "./Types";
import process from "@ohos.process";
import { XLogClient } from "./client/impl/XLogClient";
import { HiLogClient } from "./client/impl/HiLogClient";
import { ILoggerClient } from "./client/ILoggerClient";
import { XLogConfigValidator } from "./XLogConfigValidator";
import { fileIo } from "@kit.CoreFileKit";

export class XLog {
  private static ownerToken: number = 0;
  private static readonly TAG: string = 'XLog';

  public static init(builder: XLogBuilder): boolean {
    if (XLog.ownerToken > 0) {
      LoggerManager.w(XLog.TAG, "XLog has already initted!");
      return true;
    }

    const validationError = XLogConfigValidator.validate(builder);
    if (validationError.length > 0) {
      XLog.logInitError("Failed to init XLog, " + validationError);
      return false;
    }

    const dirError = XLog.prepareLogDir(builder.logDir);
    if (dirError.length > 0) {
      XLog.logInitError(dirError);
      return false;
    }

    const previousLogger: ILoggerClient = LoggerManager.getLogger();
    let openAttempted: boolean = false;
    let stage: string = 'createClient';

    try {
      const xlog = new XLogClient();
      stage = 'setLogger';
      LoggerManager.setLogger(xlog);
      stage = 'setPubKey';
      LoggerManager.setPubKey(builder.pubKey);
      openAttempted = true;
      stage = 'appenderOpen';
      const ownerToken = LoggerManager.appenderOpen(builder.logLevel, builder.mode, builder.logDir,
        builder.namePrefix, builder.maxFileSize, builder.maxAliveTime, builder.consoleLog);
      if (ownerToken <= 0) {
        throw new Error('another ArkTS runtime already owns the default xlog appender');
      }
      XLog.ownerToken = ownerToken;
      stage = 'setLogDir';
      LoggerManager.setLogDir(builder.logDir);
    } catch (error) {
      if (openAttempted) {
        try {
          LoggerManager.appenderClose(XLog.ownerToken);
        } catch (closeError) {
          XLog.logInitError("Failed to close appender after init failure: " + (closeError as Error).message);
        }
      }
      LoggerManager.setLogger(previousLogger);
      XLog.ownerToken = 0;
      XLog.logInitError("Failed to init XLog at " + stage + ": " + (error as Error).message);
      return false;
    }

    LoggerManager.i(XLog.TAG, "Init XLog success!");
    return true;
  }

  private static prepareLogDir(logDir: string): string {
    try {
      let existsAsDirectory = false;
      try {
        existsAsDirectory = fileIo.statSync(logDir).isDirectory();
      } catch (statError) {
        existsAsDirectory = false;
      }

      if (!existsAsDirectory) {
        try {
          fileIo.mkdirSync(logDir, true);
        } catch (mkdirError) {
          // Some implementations report EEXIST for an existing final directory.
          if (!fileIo.statSync(logDir).isDirectory()) {
            return "Failed to prepare logDir " + logDir + ": " + (mkdirError as Error).message;
          }
        }
      }

      if (!fileIo.accessSync(logDir, fileIo.AccessModeType.WRITE)) {
        return "Failed to init XLog, logDir is not writable: " + logDir;
      }
      return "";
    } catch (error) {
      return "Failed to prepare logDir " + logDir + ": " + (error as Error).message;
    }
  }

  private static logInitError(message: string): void {
    const fallbackLogger = new HiLogClient();
    fallbackLogger.printError(0, XLog.TAG, "", "", 0, process.pid, process.tid, process.pid, message);
  }

  /**
   * 强制将日志写入文件(含日志子实例)
   */
  static flushLog(): void {
    LoggerManager.appenderFlush();
  }

  /**
   * 关闭日志实例
   */
  static closeLog(): void {
    const previousLevel = LoggerManager.getLogLevel();
    const ownerToken = XLog.ownerToken;
    try {
      LoggerManager.appenderClose(ownerToken);
    } finally {
      XLog.ownerToken = 0;
      const fallbackLogger = new HiLogClient();
      fallbackLogger.setLogLevel(0, previousLevel);
      LoggerManager.setLogger(fallbackLogger);
    }
  }

  /**
   * 获取日志等级
   */
  static getLogLevel(): LogLevel {
    return LoggerManager.getLogLevel();
  }

  /**
   * 设置日志等级
   *
   * @param level 日志等级
   */
  static setLogLevel(level: LogLevel): void {
    if (!Number.isInteger(level) || level < LogLevel.LEVEL_ALL || level > LogLevel.LEVEL_NONE) {
      LoggerManager.i(XLog.TAG, "Failed to set log level, log level is invalid.");
      return;
    }
    LoggerManager.setLogLevel(level);
  }

  public static f(tag: string, message: string): void {
    LoggerManager.f(tag, message);
  }

  public static e(tag: string, message: string): void {
    LoggerManager.e(tag, message);
  }

  public static w(tag: string, message: string): void {
    LoggerManager.w(tag, message);
  }

  public static i(tag: string, message: string): void {
    LoggerManager.i(tag, message);
  }

  public static d(tag: string, message: string): void {
    LoggerManager.d(tag, message);
  }

  public static v(tag: string, message: string): void {
    LoggerManager.v(tag, message);
  }

  public static printErrStackTrace(tag: string, error: Error | null | undefined, message: string): void {
    LoggerManager.printErrStackTrace(tag, error, message);
  }
}
