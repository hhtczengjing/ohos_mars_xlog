export class Utf8Text {
  static byteLength(value: string): number {
    let bytes = 0;
    for (let i = 0; i < value.length; i++) {
      const code = value.charCodeAt(i);
      if (code <= 0x7F) {
        bytes += 1;
      } else if (code <= 0x7FF) {
        bytes += 2;
      } else if (code >= 0xD800 && code <= 0xDBFF && i + 1 < value.length) {
        const next = value.charCodeAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          bytes += 4;
          i++;
        } else {
          bytes += 3;
        }
      } else {
        bytes += 3;
      }
    }
    return bytes;
  }

  static prefix(value: string, maxBytes: number): string {
    let bytes = 0;
    let end = 0;
    while (end < value.length) {
      const code = value.charCodeAt(end);
      let width = 3;
      let units = 1;
      if (code <= 0x7F) {
        width = 1;
      } else if (code <= 0x7FF) {
        width = 2;
      } else if (code >= 0xD800 && code <= 0xDBFF && end + 1 < value.length) {
        const next = value.charCodeAt(end + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          width = 4;
          units = 2;
        }
      }
      if (bytes + width > maxBytes) {
        break;
      }
      bytes += width;
      end += units;
    }
    return value.slice(0, end);
  }
}
