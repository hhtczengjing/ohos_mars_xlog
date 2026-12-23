import { describe, it, beforeEach, afterEach, expect } from '@ohos/hypium';
import { fileIo as fs } from '@kit.CoreFileKit';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';
import { TestSupport } from './TestSupport';

function createBuilder(caseName: string, prefix: string, level: LogLevel = LogLevel.LEVEL_ALL,
  mode: LogMode = LogMode.Sync): XLogBuilder {
  const builder = new XLogBuilder();
  builder.logDir = TestSupport.prepareDir(caseName);
  builder.namePrefix = prefix;
  builder.logLevel = level;
  builder.mode = mode;
  builder.consoleLog = false;
  return builder;
}

function record(caseName: string, prefix: string, sentinels: string[]): void {
  const entries: Record<string, string[]> = {};
  entries[prefix] = sentinels;
  TestSupport.writeManifest(caseName, entries);
}

export default function publicApiTest() {
  describe('PublicApi', () => {
    beforeEach(() => {
      XLog.closeLog();
    });
    afterEach(() => {
      XLog.closeLog();
    });

    it('writes all six log levels', 0, () => {
      const caseName = 'all_levels';
      const prefix = TestSupport.uniquePrefix('levels');
      const tokens = [
        'LEVEL_FATAL_9f1', 'LEVEL_ERROR_9f2', 'LEVEL_WARN_9f3',
        'LEVEL_INFO_9f4', 'LEVEL_DEBUG_9f5', 'LEVEL_VERBOSE_9f6'
      ];

      expect(XLog.init(createBuilder(caseName, prefix))).assertTrue();
      XLog.f('levels', tokens[0]);
      XLog.e('levels', tokens[1]);
      XLog.w('levels', tokens[2]);
      XLog.i('levels', tokens[3]);
      XLog.d('levels', tokens[4]);
      XLog.v('levels', tokens[5]);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, tokens);
    });

    it('filters info at error level and all logs at none level', 0, () => {
      const caseName = 'level_filter';
      const prefix = TestSupport.uniquePrefix('filter');
      const shown = 'FILTER_ERROR_SHOWN_2c1';
      const hiddenInfo = 'FILTER_INFO_HIDDEN_2c2';
      const hiddenNone = 'FILTER_FATAL_HIDDEN_2c3';

      expect(XLog.init(createBuilder(caseName, prefix, LogLevel.LEVEL_ERROR))).assertTrue();
      XLog.i('filter', hiddenInfo);
      XLog.e('filter', shown);
      XLog.setLogLevel(LogLevel.LEVEL_NONE);
      expect(XLog.getLogLevel()).assertEqual(LogLevel.LEVEL_NONE);
      XLog.f('filter', hiddenNone);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, [shown]);
      const forbidden: Record<string, string[]> = {};
      forbidden[prefix] = [hiddenInfo, hiddenNone, 'Init XLog success!'];
      TestSupport.writeForbidden(caseName, forbidden);
    });

    it('preserves long unicode and multiline messages', 0, () => {
      const caseName = 'long_messages';
      const prefix = TestSupport.uniquePrefix('long');
      const asciiEnd = 'LONG_ASCII_END_8a1';
      const chineseEnd = 'LONG_CN_END_8a2';
      const emojiEnd = 'LONG_EMOJI_END_8a3';
      const multilineEnd = 'LONG_MULTILINE_END_8a4';
      const longTagBodyEnd = 'LONG_TAG_BODY_END_8a5';

      expect(XLog.init(createBuilder(caseName, prefix))).assertTrue();
      XLog.i('long', 'A'.repeat(3000) + asciiEnd);
      XLog.i('long', '中'.repeat(1000) + chineseEnd);
      XLog.i('long', '😀'.repeat(500) + emojiEnd);
      XLog.i('long', 'first-line\nsecond-line\n' + multilineEnd);
      XLog.i('T'.repeat(5000), longTagBodyEnd);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, [asciiEnd, chineseEnd, emojiEnd, multilineEnd, longTagBodyEnd]);
    });

    it('preserves a 20 KiB message tail beyond the old stack buffer', 0, () => {
      const caseName = 'message_20k';
      const prefix = TestSupport.uniquePrefix('msg20k');
      const endSentinel = 'MESSAGE_20K_END_6b7';

      expect(XLog.init(createBuilder(caseName, prefix))).assertTrue();
      XLog.i('long20k', 'B'.repeat(20 * 1024) + endSentinel);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, [endSentinel]);
    });

    it('preserves a 65535-byte body tail with a 5000-character tag', 0, () => {
      const caseName = 'message_64k_long_tag';
      const prefix = TestSupport.uniquePrefix('msg64klongtag');
      const endSentinel = 'MESSAGE_64K_LONG_TAG_END_2f8';
      const body = 'F'.repeat(65535 - endSentinel.length) + endSentinel;

      expect(body.length).assertEqual(65535);
      expect(XLog.init(createBuilder(caseName, prefix))).assertTrue();
      XLog.i('T'.repeat(5000), body);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, [endSentinel]);
    });

    it('writes a short async message', 0, () => {
      const caseName = 'async_short';
      const prefix = TestSupport.uniquePrefix('asyncshort');
      const sentinel = 'ASYNC_SHORT_SENTINEL_6c1';

      expect(XLog.init(createBuilder(caseName, prefix, LogLevel.LEVEL_ALL, LogMode.Async))).assertTrue();
      XLog.i('async', sentinel);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, [sentinel]);
    });

    it('preserves a 20 KiB async message tail', 0, () => {
      const caseName = 'message_20k_async';
      const prefix = TestSupport.uniquePrefix('msg20ka');
      const endSentinel = 'MESSAGE_20K_ASYNC_END_6b8';

      expect(XLog.init(createBuilder(caseName, prefix, LogLevel.LEVEL_ALL, LogMode.Async))).assertTrue();
      XLog.i('C'.repeat(5000), 'C'.repeat(20 * 1024) + endSentinel);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, [endSentinel]);
    });

    it('marks messages over the 65535-byte body limit as truncated', 0, () => {
      const caseName = 'message_over_64k';
      const prefix = TestSupport.uniquePrefix('msg64k');
      const endSentinel = 'MESSAGE_OVER_64K_END_6b9';

      expect(XLog.init(createBuilder(caseName, prefix))).assertTrue();
      XLog.i('long64k', 'D'.repeat(70 * 1024) + endSentinel);
      XLog.flushLog();
      XLog.closeLog();

      record(caseName, prefix, ['[truncated]']);
      const forbidden: Record<string, string[]> = {};
      forbidden[prefix] = [endSentinel];
      TestSupport.writeForbidden(caseName, forbidden);
    });

    it('pushes sync bytes to disk on flush without close', 0, () => {
      const caseName = 'flush_sync';
      const prefix = TestSupport.uniquePrefix('flushsync');
      const sentinel = 'FLUSH_SYNC_PERSISTED_9c1';
      const builder = createBuilder(caseName, prefix);

      expect(XLog.init(builder)).assertTrue();
      XLog.i('flush', sentinel);
      XLog.flushLog();

      const names = fs.listFileSync(builder.logDir).filter((name: string) => {
        return name.startsWith(prefix) && name.endsWith('.xlog');
      });
      expect(names.length >= 1).assertTrue();
      let total = 0;
      for (let i = 0; i < names.length; i++) {
        total += fs.statSync(builder.logDir + '/' + names[i]).size;
      }
      expect(total > 0).assertTrue();

      XLog.closeLog();
      record(caseName, prefix, [sentinel]);
    });

    it('allows flush and write before init and after close', 0, () => {
      XLog.closeLog();
      XLog.flushLog();
      XLog.i('before-init', 'no native appender');
      XLog.closeLog();
      XLog.i('after-close', 'no native appender');
      expect(true).assertTrue();
    });

    it('ignores a different builder after successful init', 0, () => {
      const caseName = 'duplicate_init';
      const prefix = TestSupport.uniquePrefix('first');
      const secondPrefix = TestSupport.uniquePrefix('second');
      const secondDir = TestSupport.prepareDir('duplicate_init_second');
      const sentinel = 'DUPLICATE_INIT_FIRST_ONLY_4d1';

      expect(XLog.init(createBuilder(caseName, prefix))).assertTrue();
      const second = createBuilder('duplicate_init_second', secondPrefix);
      second.logDir = secondDir;
      expect(XLog.init(second)).assertTrue();
      XLog.i('duplicate', sentinel);
      XLog.flushLog();
      XLog.closeLog();

      expect(fs.listFileSync(secondDir).length).assertEqual(0);
      record(caseName, prefix, [sentinel]);
    });
  });
}
