import { Utf8Text } from "./Utf8Text";

const MAX_LOG_BODY_BYTES: number = 65535;
const TRUNCATE_KEEP_BYTES: number = 65000;
const TRUNCATION_MARKER: string = "...[truncated]";
// At most 3 UTF-8 bytes per UTF-16 code unit; smaller strings cannot exceed the limit.
const FAST_PATH_MAX_UTF16_LENGTH: number = 21845;

export class LogText {
  static formatError(error: Error | null | undefined): string {
    if (!error) {
      return "Unknown error";
    }

    let formatted = error.name + "\n" + error.message;
    if (error.stack) {
      formatted += "\n" + error.stack;
    }
    return formatted;
  }

  static limitMessage(message: string): string {
    if (!message || message.length <= FAST_PATH_MAX_UTF16_LENGTH) {
      return message;
    }
    if (Utf8Text.byteLength(message) <= MAX_LOG_BODY_BYTES) {
      return message;
    }
    return Utf8Text.prefix(message, TRUNCATE_KEEP_BYTES) + TRUNCATION_MARKER;
  }

  static limitMessageWithSuffix(message: string, suffix: string): string {
    const newline: string = "\n";
    if (Utf8Text.byteLength(message + newline + suffix) <= MAX_LOG_BODY_BYTES) {
      return message + newline + suffix;
    }

    const markerBytes: number = Utf8Text.byteLength(TRUNCATION_MARKER);
    const suffixBytes: number = Utf8Text.byteLength(suffix);
    if (suffixBytes + newline.length + markerBytes > MAX_LOG_BODY_BYTES) {
      return Utf8Text.prefix(suffix, TRUNCATE_KEEP_BYTES) + TRUNCATION_MARKER;
    }

    const messageAllowance: number = MAX_LOG_BODY_BYTES - suffixBytes - newline.length - markerBytes;
    return Utf8Text.prefix(message, messageAllowance) + TRUNCATION_MARKER + newline + suffix;
  }
}
