import { LogLevel, LogMode, XLog, XLogBuilder } from '@devzeng/xlog';
import { LogFileInfo, LogFileInspector } from '../demo/LogFileInspector';

const TAG = 'XLogDemo';

@Entry
@Component
struct Index {
  @State logDir: string = '';
  @State namePrefix: string = '';
  @State message: string = 'diagnostic message';
  @State statusText: string = '尚未初始化';
  @State stackText: string = '';
  @State files: LogFileInfo[] = [];
  @State mode: LogMode = LogMode.Async;
  @State maxFileSize: number = 256 * 1024;
  @State hasInitCall: boolean = false;
  @State initCallCount: number = 0;
  @State batchBusy: boolean = false;
  @State flushBusy: boolean = false;

  private readonly sizeOptions: number[] = [64 * 1024, 256 * 1024, 1024 * 1024];
  private flushGeneration: number = 0;

  aboutToAppear(): void {
    this.logDir = getContext(this).filesDir + '/logs';
    this.namePrefix = `demo_${Date.now()}`;
  }

  aboutToDisappear(): void {
    this.flushGeneration++;
  }

  private delay(milliseconds: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, milliseconds);
    });
  }

  private errorMessage(error: Error): string {
    return error.message;
  }

  private initXLog(): void {
    try {
      const builder = new XLogBuilder();
      builder.logDir = this.logDir;
      builder.namePrefix = this.namePrefix;
      builder.logLevel = LogLevel.LEVEL_ALL;
      builder.mode = this.mode;
      builder.consoleLog = true;
      builder.pubKey = '';
      builder.maxFileSize = this.maxFileSize;
      builder.maxAliveTime = 7 * 24 * 60 * 60;
      this.initCallCount++;
      this.hasInitCall = true;
      this.flushGeneration++;
      XLog.init(builder);
      const count = this.refreshFiles(false);
      if (count >= 0) {
        this.statusText = `第 ${this.initCallCount} 次 init 已调用（不代表 native 已重开）；文件 ${count} 个`;
      }
    } catch (error) {
      this.statusText = `init 失败：${this.errorMessage(error as Error)}`;
    }
  }

  private closeXLog(): void {
    try {
      this.flushGeneration++;
      XLog.closeLog();
      const count = this.refreshFiles(false);
      if (count >= 0) {
        this.statusText = `close 已调用；可再次 init 验证 #6 的 initialed 守卫；文件 ${count} 个`;
      }
    } catch (error) {
      this.statusText = `close 失败：${this.errorMessage(error as Error)}`;
    }
  }

  private writeOne(): void {
    try {
      XLog.i(TAG, this.message);
      this.statusText = '已写入 1 条 Info 日志';
    } catch (error) {
      this.statusText = `写入失败：${this.errorMessage(error as Error)}`;
    }
  }

  private async writeBatch(): Promise<void> {
    if (this.batchBusy) {
      return;
    }
    this.batchBusy = true;
    try {
      const total = 1000;
      for (let index = 0; index < total; index++) {
        XLog.i(TAG, `batch ${index}: ${this.message}`);
        if (index % 50 === 0) {
          this.statusText = `批量写入进度 ${index}/${total}`;
          await this.delay(0);
        }
      }
      const count = this.refreshFiles(false);
      if (count >= 0) {
        this.statusText = `批量写入完成：${total} 条；文件 ${count} 个`;
      }
    } catch (error) {
      this.statusText = `批量写入失败：${this.errorMessage(error as Error)}`;
    } finally {
      this.batchBusy = false;
    }
  }

  private async flushAndRefresh(): Promise<void> {
    if (this.flushBusy) {
      return;
    }
    this.flushBusy = true;
    const generation = ++this.flushGeneration;
    try {
      XLog.flushLog();
      let count = this.refreshFiles(false);
      if (count >= 0) {
        this.statusText = 'flush 已调用并立即刷新；等待 800 ms 后再次刷新';
      }
      await this.delay(800);
      if (generation !== this.flushGeneration) {
        return;
      }
      count = this.refreshFiles(false);
      if (count >= 0) {
        this.statusText = `flush 后约 800 ms 文件已刷新；文件 ${count} 个`;
      }
    } catch (error) {
      this.statusText = `flush 失败：${this.errorMessage(error as Error)}`;
    } finally {
      this.flushBusy = false;
    }
  }

  private refreshFiles(showStatus: boolean = true): number {
    try {
      this.files = LogFileInspector.list(this.logDir);
      if (showStatus) {
        this.statusText = `文件列表已刷新：${this.files.length} 个文件`;
      }
      return this.files.length;
    } catch (error) {
      this.files = [];
      this.statusText = `刷新文件失败：${this.errorMessage(error as Error)}`;
      return -1;
    }
  }

  private probeStack(): void {
    try {
      const probe = new Error('xlog stack probe');
      this.stackText = probe.stack ?? '<stack unavailable>';
      XLog.printErrStackTrace(TAG, probe, 'stack probe');
      this.statusText = '堆栈探针已执行，原始 stack 显示在下方';
    } catch (error) {
      this.statusText = `堆栈探针失败：${this.errorMessage(error as Error)}`;
    }
  }

  @Builder
  modeButton(label: string, value: LogMode) {
    Button(label)
      .fontSize(13)
      .height(34)
      .layoutWeight(1)
      .margin({ left: 4, right: 4 })
      .enabled(!this.hasInitCall)
      .backgroundColor(this.mode === value ? '#344F9C' : '#D9DEE8')
      .fontColor(this.mode === value ? '#FFFFFF' : '#333333')
      .onClick(() => {
        this.mode = value;
      })
  }

  @Builder
  sizeButton(size: number) {
    Button(LogFileInspector.formatSize(size))
      .fontSize(12)
      .height(34)
      .layoutWeight(1)
      .margin({ left: 4, right: 4 })
      .enabled(!this.hasInitCall)
      .backgroundColor(this.maxFileSize === size ? '#344F9C' : '#D9DEE8')
      .fontColor(this.maxFileSize === size ? '#FFFFFF' : '#333333')
      .onClick(() => {
        this.maxFileSize = size;
      })
  }

  build() {
    Column() {
      Text('XLog 诊断面板')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .margin({ top: 8, bottom: 8 })

      Scroll() {
        Column() {
          Text(`目录：${this.logDir}`)
            .fontSize(12)
            .width('100%')
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .maxLines(2)
          Text(`prefix：${this.namePrefix}`)
            .fontSize(12)
            .width('100%')
            .margin({ top: 4 })
          Text(`状态：${this.statusText}`)
            .fontSize(13)
            .fontColor('#8A3B12')
            .width('100%')
            .margin({ top: 6, bottom: 8 })
            .maxLines(3)

          Row() {
            this.modeButton('Async', LogMode.Async)
            this.modeButton('Sync', LogMode.Sync)
          }
          .width('100%')

          Row() {
            ForEach(this.sizeOptions, (size: number) => {
              this.sizeButton(size)
            }, (size: number) => size.toString())
          }
          .width('100%')
          .margin({ bottom: 8 })

          Button(this.initCallCount === 0 ? '初始化' : `重新 init（第 ${this.initCallCount + 1} 次调用）`)
            .fontSize(14)
            .width('100%')
            .height(38)
            .margin({ top: 4, bottom: 8 })
            .enabled(!this.batchBusy)
            .onClick(() => this.initXLog())

          TextInput({ text: this.message, placeholder: '输入单条日志消息' })
            .fontSize(14)
            .width('100%')
            .onChange((value: string) => {
              this.message = value;
            })

          Row() {
            Button('写入 1 条')
              .fontSize(13)
              .layoutWeight(1)
              .height(38)
              .margin({ left: 4, right: 4 })
              .enabled(this.hasInitCall && !this.batchBusy)
              .onClick(() => this.writeOne())
            Button('写入 1000 条')
              .fontSize(13)
              .layoutWeight(1)
              .height(38)
              .margin({ left: 4, right: 4 })
              .enabled(this.hasInitCall && !this.batchBusy)
              .onClick(() => {
                this.writeBatch();
              })
          }
          .width('100%')
          .margin({ top: 6 })

          Row() {
            Button('flush')
              .fontSize(13)
              .layoutWeight(1)
              .height(38)
              .margin({ left: 4, right: 4 })
              .enabled(this.hasInitCall && !this.batchBusy && !this.flushBusy)
              .onClick(() => {
                this.flushAndRefresh();
              })
            Button('close')
              .fontSize(13)
              .layoutWeight(1)
              .height(38)
              .margin({ left: 4, right: 4 })
              .enabled(this.hasInitCall && !this.batchBusy)
              .onClick(() => this.closeXLog())
            Button('堆栈探针')
              .fontSize(13)
              .layoutWeight(1)
              .height(38)
              .margin({ left: 4, right: 4 })
              .onClick(() => this.probeStack())
          }
          .width('100%')
          .margin({ top: 6, bottom: 8 })

          if (this.stackText) {
            Text(this.stackText)
              .fontSize(11)
              .fontColor('#444444')
              .width('100%')
              .maxLines(10)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding(6)
              .backgroundColor('#F2F4F7')
              .margin({ bottom: 8 })
          }

          Row() {
            Text(`日志文件（${this.files.length}）`)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
            Button('刷新文件')
              .fontSize(12)
              .height(32)
              .onClick(() => this.refreshFiles())
          }
          .width('100%')

          if (this.files.length === 0) {
            Text('暂无文件或目录尚不存在')
              .fontSize(12)
              .fontColor('#777777')
              .margin({ top: 8, bottom: 8 })
          }

          List({ space: 6 }) {
            ForEach(this.files, (file: LogFileInfo) => {
              ListItem() {
                Column() {
                  Text(file.name)
                    .fontSize(13)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Row() {
                    Text(LogFileInspector.formatSize(file.size))
                      .fontSize(12)
                      .fontColor('#344F9C')
                    Blank()
                    Text(LogFileInspector.formatTime(file.mtimeSeconds))
                      .fontSize(11)
                      .fontColor('#777777')
                  }
                  .width('100%')
                  .margin({ top: 2 })
                }
                .padding(6)
                .backgroundColor('#F7F8FA')
                .width('100%')
              }
            }, (file: LogFileInfo) => `${file.name}_${file.size}_${file.mtimeSeconds}`)
          }
          .width('100%')
          .height(260)
          .margin({ bottom: 12 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 12, right: 12 })
    }
    .height('100%')
    .width('100%')
  }
}
