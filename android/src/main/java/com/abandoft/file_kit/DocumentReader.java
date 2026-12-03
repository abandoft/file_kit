package com.abandoft.file_kit;

import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;

/** One independently positioned stream. Read only as much as Dart requests. */
final class DocumentReader implements Closeable {
  private final InputStream input;
  private long remaining;

  DocumentReader(InputStream input, long start, Long end) throws IOException {
    this.input = input;
    try {
      if (start < 0 || (end != null && end < start)) throw new IOException("Invalid byte range");
      remaining = end == null ? Long.MAX_VALUE : end - start;
      while (start > 0) {
        long skipped = input.skip(start);
        if (skipped == 0) {
          if (input.read() == -1) { remaining = 0; break; }
          skipped = 1;
        }
        start -= skipped;
      }
    } catch (Exception error) {
      input.close();
      throw error;
    }
  }

  byte[] next() throws IOException {
    if (remaining == 0) return null;
    byte[] bytes = new byte[(int)Math.min(256 * 1024, remaining)];
    int count = input.read(bytes);
    if (count < 0) return null;
    remaining -= count;
    return count == bytes.length ? bytes : Arrays.copyOf(bytes, count);
  }

  @Override public void close() throws IOException { input.close(); }
}
