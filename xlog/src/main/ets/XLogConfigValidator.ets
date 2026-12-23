import { XLogBuilder } from "./XLogBuilder";
import { LogLevel, LogMode } from "./Types";
import { Utf8Text } from "./Utf8Text";

const MIN_ALIVE_TIME_SECONDS: number = 24 * 60 * 60;
const MAX_NAME_PREFIX_BYTES: number = 128;
// Keep logDir + prefix + ".mmap3" inside the native 512-byte mmap path buffer.
const MAX_LOG_DIR_BYTES: number = 360;
const PUB_KEY_HEX_LENGTH: number = 128;

export class XLogConfigValidator {
  static validate(builder: XLogBuilder): string {
    if (!builder) {
      return "XLog builder is required.";
    }

    if (typeof builder.logDir !== "string" || builder.logDir.trim().length === 0) {
      return "logDir is required.";
    }
    if (builder.logDir.indexOf("\u0000") >= 0) {
      return "logDir contains a NUL character.";
    }

    if (Utf8Text.byteLength(builder.logDir) > MAX_LOG_DIR_BYTES) {
      return `logDir must not exceed ${MAX_LOG_DIR_BYTES} UTF-8 bytes.`;
    }

    if (typeof builder.namePrefix !== "string" || builder.namePrefix.length === 0) {
      return "namePrefix is required.";
    }
    const prefixBytes = Utf8Text.byteLength(builder.namePrefix);
    if (prefixBytes > MAX_NAME_PREFIX_BYTES) {
      return `namePrefix must not exceed ${MAX_NAME_PREFIX_BYTES} UTF-8 bytes.`;
    }
    if (!XLogConfigValidator.isSafeFileName(builder.namePrefix)) {
      return "namePrefix must not contain path separators or control characters.";
    }

    if (!Number.isSafeInteger(builder.logLevel)
      || builder.logLevel < LogLevel.LEVEL_ALL || builder.logLevel > LogLevel.LEVEL_NONE) {
      return `logLevel must be an integer between ${LogLevel.LEVEL_ALL} and ${LogLevel.LEVEL_NONE}.`;
    }

    if (builder.mode !== LogMode.Async && builder.mode !== LogMode.Sync) {
      return "mode must be LogMode.Async or LogMode.Sync.";
    }

    if (typeof builder.consoleLog !== "boolean") {
      return "consoleLog must be a boolean.";
    }

    if (typeof builder.pubKey !== "string") {
      return "pubKey must be a string.";
    }
    if (builder.pubKey.length > 0
      && (builder.pubKey.length !== PUB_KEY_HEX_LENGTH || !XLogConfigValidator.isHex(builder.pubKey))) {
      return `pubKey must be empty or exactly ${PUB_KEY_HEX_LENGTH} hexadecimal characters.`;
    }

    if (!Number.isSafeInteger(builder.maxFileSize) || builder.maxFileSize < 0) {
      return "maxFileSize must be a non-negative safe integer; 0 disables file splitting.";
    }

    if (!Number.isSafeInteger(builder.maxAliveTime)
      || builder.maxAliveTime < MIN_ALIVE_TIME_SECONDS) {
      return `maxAliveTime must be an integer of at least ${MIN_ALIVE_TIME_SECONDS} seconds.`;
    }

    return "";
  }

  private static isHex(value: string): boolean {
    for (let i = 0; i < value.length; i++) {
      const code = value.charCodeAt(i);
      const isDigit = code >= 48 && code <= 57;
      const isLower = code >= 97 && code <= 102;
      const isUpper = code >= 65 && code <= 70;
      if (!isDigit && !isLower && !isUpper) {
        return false;
      }
    }
    return true;
  }

  private static isSafeFileName(value: string): boolean {
    for (let i = 0; i < value.length; i++) {
      const code = value.charCodeAt(i);
      if (value.charAt(i) === "/" || value.charAt(i) === "\\" || code < 32 || code === 127) {
        return false;
      }
    }
    return true;
  }
}
