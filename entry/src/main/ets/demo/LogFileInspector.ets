import { fileIo as fs } from '@kit.CoreFileKit';

export interface LogFileInfo {
  name: string;
  size: number;
  mtimeSeconds: number;
}

export class LogFileInspector {
  static list(logDir: string): LogFileInfo[] {
    if (!logDir) {
      throw new Error('日志目录为空，请先初始化');
    }

    try {
      const names = fs.listFileSync(logDir);
      const files: LogFileInfo[] = [];
      names.forEach((name: string) => {
        const stat = fs.statSync(`${logDir}/${name}`);
        if (stat.isFile()) {
          files.push({ name, size: stat.size, mtimeSeconds: stat.mtime });
        }
      });
      files.sort((left: LogFileInfo, right: LogFileInfo) => {
        if (left.mtimeSeconds !== right.mtimeSeconds) {
          return right.mtimeSeconds - left.mtimeSeconds;
        }
        if (left.name === right.name) {
          return 0;
        }
        return left.name < right.name ? -1 : 1;
      });
      return files;
    } catch (error) {
      const message = (error as Error).message;
      throw new Error(`无法读取日志目录 ${logDir}: ${message}`);
    }
  }

  static formatSize(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${Math.round(bytes / 1024 * 100) / 100} KB`;
    }
    return `${Math.round(bytes / (1024 * 1024) * 100) / 100} MB`;
  }

  static formatTime(mtimeSeconds: number): string {
    if (mtimeSeconds <= 0) {
      return '-';
    }
    return new Date(mtimeSeconds * 1000).toLocaleString();
  }
}
