import { describe, beforeAll, beforeEach, afterEach, afterAll, it, expect } from '@ohos/hypium';
import { XLogBuilder } from '../main/ets/XLogBuilder';
import { LogLevel, LogMode } from '../main/ets/Types';
import { XLogConfigValidator } from '../main/ets/XLogConfigValidator';
import { LogText } from '../main/ets/LogText';
import { LoggerManager } from '../main/ets/LoggerManager';
import { HiLogClient } from '../main/ets/client/impl/HiLogClient';
import { XLog } from '../main/ets/XLog';

function createValidBuilder(): XLogBuilder {
  const builder = new XLogBuilder();
  builder.logDir = '/tmp/xlog-test-logs';
  return builder;
}

function expectInvalid(builder: XLogBuilder): void {
  expect(XLogConfigValidator.validate(builder).length > 0).assertTrue();
}

class CapturingLogger extends HiLogClient {
  fatalMessages: string[] = [];
  currentLevel: LogLevel = LogLevel.LEVEL_ALL;

  override printFatal(logInstancePtr: number, tag: string, filename: string, funcName: string, line: number,
    pid: number, tid: number, mainTid: number, log: string): void {
    this.fatalMessages.push(log);
  }

  override getLogLevel(logInstancePtr: number): LogLevel {
    return this.currentLevel;
  }

  override setLogLevel(logInstancePtr: number, level: LogLevel): void {
    this.currentLevel = level;
  }
}

export default function localUnitTest() {
  describe('localUnitTest', () => {
    // Defines a test suite. Two parameters are supported: test suite name and test suite function.
    beforeAll(() => {
      // Presets an action, which is performed only once before all test cases of the test suite start.
      // This API supports only one parameter: preset action function.
    });
    beforeEach(() => {
      // Presets an action, which is performed before each unit test case starts.
      // The number of execution times is the same as the number of test cases defined by **it**.
    });
    afterEach(() => {
      // Presets a clear action, which is performed after each unit test case ends.
      // The number of execution times is the same as the number of test cases defined by **it**.
    });
    afterAll(() => {
      // Presets a clear action, which is performed after all test cases of the test suite end.
      // This API supports only one parameter: clear action function.
    });
    it('assertContain', 0, () => {
      // Defines a test case. This API supports three parameters: test case name, filter parameter, and test case function.
      let a = 'abc';
      let b = 'b';
      // Defines a variety of assertion methods, which are used to declare expected boolean conditions.
      expect(a).assertContain(b);
      expect(a).assertEqual(a);
    });
  });

  describe('xlogConfigValidator', () => {
    it('rejects empty logDir and accepts a complete builder', 0, () => {
      const missingDir = new XLogBuilder();
      expectInvalid(missingDir);

      const valid = createValidBuilder();
      expect(XLogConfigValidator.validate(valid)).assertEqual('');
    });

    it('rejects invalid level and mode values', 0, () => {
      const nanLevel = createValidBuilder();
      nanLevel.logLevel = NaN;
      expectInvalid(nanLevel);

      const outOfRangeLevel = createValidBuilder();
      outOfRangeLevel.logLevel = 7;
      expectInvalid(outOfRangeLevel);

      const invalidMode = createValidBuilder();
      invalidMode.mode = 2 as LogMode;
      expectInvalid(invalidMode);

      const infiniteLevel = createValidBuilder();
      infiniteLevel.logLevel = Infinity;
      expectInvalid(infiniteLevel);

      const undefinedLevel = JSON.parse('{"logDir":"/tmp/xlog-test-logs","namePrefix":"x","mode":0,"consoleLog":false,"pubKey":"","maxFileSize":0,"maxAliveTime":86400}') as XLogBuilder;
      expectInvalid(undefinedLevel);

      const longAggregateDir = createValidBuilder();
      longAggregateDir.logDir = '/tmp/' + 'a/'.repeat(200);
      expectInvalid(longAggregateDir);
    });

    it('rejects unsafe name prefixes', 0, () => {
      const parentTraversal = createValidBuilder();
      parentTraversal.namePrefix = '../bad';
      expectInvalid(parentTraversal);

      const pathSeparator = createValidBuilder();
      pathSeparator.namePrefix = 'a/b';
      expectInvalid(pathSeparator);

      const emptyPrefix = createValidBuilder();
      emptyPrefix.namePrefix = '';
      expectInvalid(emptyPrefix);

      const tooManyUtf8Bytes = createValidBuilder();
      tooManyUtf8Bytes.namePrefix = '中'.repeat(43);
      expectInvalid(tooManyUtf8Bytes);

      const withinUtf8ByteLimit = createValidBuilder();
      withinUtf8ByteLimit.namePrefix = '中'.repeat(42);
      expect(XLogConfigValidator.validate(withinUtf8ByteLimit)).assertEqual('');

      const emojiAtByteLimit = createValidBuilder();
      emojiAtByteLimit.namePrefix = '😀'.repeat(32);
      expect(XLogConfigValidator.validate(emojiAtByteLimit)).assertEqual('');

      const emojiOverByteLimit = createValidBuilder();
      emojiOverByteLimit.namePrefix = '😀'.repeat(33);
      expectInvalid(emojiOverByteLimit);
    });

    it('validates pubKey hex format', 0, () => {
      const shortKey = createValidBuilder();
      shortKey.pubKey = 'abc';
      expectInvalid(shortKey);

      const nonHexKey = createValidBuilder();
      nonHexKey.pubKey = 'g'.repeat(128);
      expectInvalid(nonHexKey);

      const validKey = createValidBuilder();
      validKey.pubKey = 'a'.repeat(128);
      expect(XLogConfigValidator.validate(validKey)).assertEqual('');

      const noEncryptionKey = createValidBuilder();
      noEncryptionKey.pubKey = '';
      expect(XLogConfigValidator.validate(noEncryptionKey)).assertEqual('');
    });

    it('validates file size and alive time boundaries', 0, () => {
      const negativeSize = createValidBuilder();
      negativeSize.maxFileSize = -1;
      expectInvalid(negativeSize);

      const nanSize = createValidBuilder();
      nanSize.maxFileSize = NaN;
      expectInvalid(nanSize);

      const shortAliveTime = createValidBuilder();
      shortAliveTime.maxAliveTime = 86399;
      expectInvalid(shortAliveTime);

      const noSplit = createValidBuilder();
      noSplit.maxFileSize = 0;
      noSplit.maxAliveTime = 86400;
      expect(XLogConfigValidator.validate(noSplit)).assertEqual('');

      const int32Boundary = createValidBuilder();
      int32Boundary.maxFileSize = 2147483648;
      expect(XLogConfigValidator.validate(int32Boundary)).assertEqual('');

      const maxSafeInteger = createValidBuilder();
      maxSafeInteger.maxFileSize = 9007199254740991;
      expect(XLogConfigValidator.validate(maxSafeInteger)).assertEqual('');

      const aboveSafeInteger = createValidBuilder();
      aboveSafeInteger.maxFileSize = 9007199254740992;
      expectInvalid(aboveSafeInteger);

      const infiniteSize = createValidBuilder();
      infiniteSize.maxFileSize = Infinity;
      expectInvalid(infiniteSize);

      const undefinedSize = JSON.parse('{"logDir":"/tmp/xlog-test-logs","namePrefix":"x","logLevel":0,"mode":0,"consoleLog":false,"pubKey":"","maxAliveTime":86400}') as XLogBuilder;
      expectInvalid(undefinedSize);

      const aliveBelowMinimum = createValidBuilder();
      aliveBelowMinimum.maxAliveTime = 86399;
      expectInvalid(aliveBelowMinimum);
    });
  });

  describe('logText', () => {
    it('keeps name and message when stack is empty', 0, () => {
      const error = new Error('boom');
      error.name = 'TestError';
      error.stack = '';

      const formatted = LogText.formatError(error);
      expect(formatted).assertContain('TestError');
      expect(formatted).assertContain('boom');
    });

    it('returns a stable fallback for a missing error', 0, () => {
      expect(LogText.formatError(null)).assertEqual('Unknown error');
      expect(LogText.formatError(undefined)).assertEqual('Unknown error');
    });

    it('marks oversized messages as truncated and preserves short unicode', 0, () => {
      const shortUnicode = '中'.repeat(1000);
      expect(LogText.limitMessage(shortUnicode)).assertEqual(shortUnicode);

      const limited = LogText.limitMessage('D'.repeat(70 * 1024) + 'TAIL_SENTINEL_6b9');
      expect(limited).assertContain('[truncated]');
      expect(limited.includes('TAIL_SENTINEL_6b9')).assertFalse();
    });

    it('handles exact 65535 and 65536-byte boundaries', 0, () => {
      const exact = 'E'.repeat(65500) + 'BOUNDARY_END' + 'F'.repeat(23);
      expect(exact.length).assertEqual(65535);
      expect(LogText.limitMessage(exact)).assertEqual(exact);

      const over = LogText.limitMessage('E'.repeat(65536));
      expect(over).assertContain('...[truncated]');
      expect(over.length <= 65535).assertTrue();
    });

    it('does not split a lone high surrogate at the truncation boundary', 0, () => {
      const message = 'A'.repeat(64999) + '\uD800' + 'B'.repeat(1000);
      const limited = LogText.limitMessage(message);
      expect(limited.includes('\uD800')).assertFalse();
      expect(limited).assertContain('...[truncated]');
    });
  });

  describe('loggerManagerStackTrace', () => {
    it('writes stack traces at fatal log level', 0, () => {
      const capture = new CapturingLogger();
      capture.currentLevel = LogLevel.LEVEL_FATAL;
      LoggerManager.setLogger(capture);

      try {
        const error = new Error('boom');
        error.name = 'TestError';
        error.stack = '';
        LoggerManager.printErrStackTrace('stack-tag', error, 'prefix-message');

        expect(capture.fatalMessages.length).assertEqual(1);
        expect(capture.fatalMessages[0]).assertContain('TestError');
        expect(capture.fatalMessages[0]).assertContain('boom');
      } finally {
        LoggerManager.setLogger(new HiLogClient());
      }
    });

    it('preserves the error stack after an oversized prefix message', 0, () => {
      const capture = new CapturingLogger();
      capture.currentLevel = LogLevel.LEVEL_FATAL;
      LoggerManager.setLogger(capture);

      try {
        const error = new Error('STACK_MESSAGE_MARKER_7f3');
        error.name = 'StackPreservedError';
        error.stack = 'StackPreservedError: STACK_MESSAGE_MARKER_7f3\n    at verifyStack (test.ets:1:1)';
        const prefix = 'A'.repeat(70 * 1024);

        LoggerManager.printErrStackTrace('stack-tag', error, prefix);

        expect(capture.fatalMessages.length).assertEqual(1);
        const output = capture.fatalMessages[0];
        expect(output).assertContain('StackPreservedError');
        expect(output).assertContain('STACK_MESSAGE_MARKER_7f3');
        expect(output).assertContain('at verifyStack');
        expect(output).assertContain('...[truncated]');
        expect(output.length <= 65535).assertTrue();
      } finally {
        LoggerManager.setLogger(new HiLogClient());
      }
    });

    it('keeps the error name and message when the stack itself is oversized', 0, () => {
      const error = new Error('HUGE_STACK_HEAD_MARKER_5d2');
      error.name = 'HugeStackError';
      error.stack = 'HugeStackError: HUGE_STACK_HEAD_MARKER_5d2\n' + 'S'.repeat(70 * 1024);

      const formatted = LogText.formatError(error);
      const limited = LogText.limitMessageWithSuffix('short-prefix', formatted);
      expect(limited).assertContain('HugeStackError');
      expect(limited).assertContain('HUGE_STACK_HEAD_MARKER_5d2');
      expect(limited).assertContain('...[truncated]');
      expect(limited.length <= 65535).assertTrue();
    });

    it('formats a null error without throwing', 0, () => {
      const capture = new CapturingLogger();
      capture.currentLevel = LogLevel.LEVEL_FATAL;
      LoggerManager.setLogger(capture);

      try {
        LoggerManager.printErrStackTrace('stack-tag', null, 'null-error');
        expect(capture.fatalMessages.length).assertEqual(1);
        expect(capture.fatalMessages[0]).assertContain('Unknown error');
      } finally {
        LoggerManager.setLogger(new HiLogClient());
      }
    });
  });

  describe('xlogInit', () => {
    it('returns false when builder validation fails', 0, () => {
      const builder = createValidBuilder();
      builder.logLevel = 7;

      const result: boolean = XLog.init(builder);
      expect(result).assertFalse();
    });

    it('restores HiLog after close', 0, () => {
      LoggerManager.setLogger(new CapturingLogger());

      XLog.closeLog();

      expect(LoggerManager.getLogger() instanceof CapturingLogger).assertFalse();
    });
  });
}
