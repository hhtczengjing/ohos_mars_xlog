import { describe, it, expect } from '@ohos/hypium';
import { worker, MessageEvents } from '@kit.ArkTS';
import { XLog, XLogBuilder, LogLevel, LogMode } from '../../../../Index';
import { TestSupport } from './TestSupport';

const WORKER_PATH: string = 'xlog_test/ets/workers/LogWorker.ets';

function sleep(milliseconds: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, milliseconds);
  });
}

function runWorker(dir: string, prefix: string, sentinel: string, maxFileSize: number,
  behavior: string = 'race'): Promise<string> {
  return new Promise<string>((resolve: (value: string) => void) => {
    const instance = new worker.ThreadWorker(WORKER_PATH);
    let initResult = '';
    let settled = false;
    instance.onmessage = (event: MessageEvents) => {
      const message = event.data as string;
      if (message.startsWith('closed:')) {
        if (!settled) {
          settled = true;
          instance.terminate();
          resolve(initResult);
        }
      } else if (initResult.length === 0) {
        initResult = message;
      }
    };
    const request = JSON.stringify({
      dir: dir,
      prefix: prefix,
      sentinel: sentinel,
      maxFileSize: maxFileSize,
      behavior: behavior
    });
    instance.postMessage(request);
  });
}

function runAbandonedWorker(dir: string, prefix: string, sentinel: string): Promise<string> {
  return new Promise<string>((resolve: (value: string) => void) => {
    const instance = new worker.ThreadWorker(WORKER_PATH);
    instance.onmessage = (event: MessageEvents) => {
      const message = event.data as string;
      if (!message.startsWith('closed:') && !message.startsWith('abandon-waiting:')) {
        instance.terminate();
        resolve(message);
      }
    };
    const request = JSON.stringify({
      dir: dir,
      prefix: prefix,
      sentinel: sentinel,
      maxFileSize: 0,
      behavior: 'abandon'
    });
    instance.postMessage(request);
  });
}

function runDirectWriter(dir: string, prefix: string, sentinel: string): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    const instance = new worker.ThreadWorker(WORKER_PATH);
    instance.onmessage = (event: MessageEvents) => {
      const message = event.data as string;
      if (message.startsWith('written:')) {
        instance.terminate();
        resolve();
      }
    };
    const request = JSON.stringify({
      dir: dir,
      prefix: prefix,
      sentinel: sentinel,
      maxFileSize: 0,
      behavior: 'directWrite'
    });
    instance.postMessage(request);
  });
}

function createOwnerBuilder(dir: string, prefix: string): XLogBuilder {
  const builder = new XLogBuilder();
  builder.logDir = dir;
  builder.namePrefix = prefix;
  builder.logLevel = LogLevel.LEVEL_ALL;
  builder.mode = LogMode.Sync;
  builder.consoleLog = false;
  builder.maxFileSize = 0;
  builder.maxAliveTime = 86400;
  return builder;
}

export default function concurrencyTest() {
  describe('ConcurrencyOwnership', () => {
    it('allows exactly one owner across independent worker runtimes', 0, async () => {
      const caseName = 'concurrency';
      const dir = TestSupport.prepareDir(caseName);
      const entries: Record<string, string[]> = {};

      for (let round = 0; round < 10; round++) {
        const prefixA = TestSupport.uniquePrefix('race_a_' + round.toString());
        const prefixB = TestSupport.uniquePrefix('race_b_' + round.toString());
        const sentinel = 'CONCURRENT_WINNER_ROUND_' + round.toString() + '_9a1';

        const results = await Promise.all([
          runWorker(dir, prefixA, sentinel, 64 * 1024),
          runWorker(dir, prefixB, sentinel, 0)
        ]);
        TestSupport.log('worker race round=' + round.toString() + ' A=' + results[0] + ' B=' + results[1]);

        const partsA = results[0].split(':');
        const partsB = results[1].split(':');
        const wonA = partsA[2] === 'true';
        const wonB = partsB[2] === 'true';
        expect(wonA || wonB).assertTrue();
        expect(wonA && wonB).assertFalse();

        const winnerResult = wonA ? results[0] : results[1];
        const loserResult = wonA ? results[1] : results[0];
        expect(loserResult.split(':')[3]).assertEqual('5');
        expect(winnerResult.split(':')[4]).assertEqual('5');

        const afterClose = sentinel + '_AFTER_NON_OWNER_CLOSE';
        if (wonA) {
          entries[prefixA] = [sentinel, afterClose];
        } else {
          entries[prefixB] = [sentinel, afterClose];
        }
      }

      TestSupport.writeManifest(caseName, entries);
    });

    it('recovers after an owner worker is terminated without close', 0, async () => {
      const caseName = 'owner_abandon';
      const dir = TestSupport.prepareDir(caseName);
      const prefix = TestSupport.uniquePrefix('ownerabandon');
      const sentinel = 'OWNER_ABANDON_RECOVERED_8d3';

      const workerResult = await runAbandonedWorker(dir, prefix, sentinel);
      expect(workerResult.split(':')[2]).assertEqual('true');

      let recovered = false;
      for (let attempt = 0; attempt < 30; attempt++) {
        XLog.closeLog();
        recovered = XLog.init(createOwnerBuilder(dir, prefix));
        if (recovered) {
          break;
        }
        await sleep(100);
      }
      expect(recovered).assertTrue();

      if (recovered) {
        XLog.i('owner-abandon', sentinel);
        XLog.flushLog();
        XLog.closeLog();
        const entries: Record<string, string[]> = {};
        entries[prefix] = [sentinel];
        TestSupport.writeManifest(caseName, entries);
      }
    });

    it('survives close and reopen while direct writers are active', 0, async () => {
      const caseName = 'close_write_stress';
      const dir = TestSupport.prepareDir(caseName);
      const prefix = TestSupport.uniquePrefix('closewritestress');
      const finalSentinel = 'CLOSE_WRITE_STRESS_FINAL_1c7';
      const builder = createOwnerBuilder(dir, prefix);
      builder.mode = LogMode.Async;

      expect(XLog.init(builder)).assertTrue();
      const writers = [
        runDirectWriter(dir, prefix, 'CLOSE_WRITE_STRESS_A_1c7'),
        runDirectWriter(dir, prefix, 'CLOSE_WRITE_STRESS_B_1c7')
      ];

      for (let round = 0; round < 10; round++) {
        await sleep(50);
        XLog.closeLog();
        expect(XLog.init(builder)).assertTrue();
      }
      await Promise.all(writers);

      XLog.i('close-write-stress', finalSentinel);
      XLog.flushLog();
      XLog.closeLog();
      const entries: Record<string, string[]> = {};
      entries[prefix] = [finalSentinel];
      TestSupport.writeManifest(caseName, entries);
    });
  });
}
