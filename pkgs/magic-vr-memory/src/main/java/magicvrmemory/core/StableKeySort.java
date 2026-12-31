package magicvrmemory.core;

import it.unimi.dsi.fastutil.longs.LongArrays;
import java.util.Arrays;

/**
 * Orders positions by a long key, keeping equal keys in their original order. That order is unique, so the result is the
 * same as {@code LongArrays.radixSortIndirect(perm, keys, true)}, without new arrays for every sort. Not thread-safe.
 */
public final class StableKeySort {
    /** Longer sorts use arrays that are dropped afterwards. Kept arrays need at most 1.3 MB. */
    static final int MAX_KEPT = 65536;
    /** Below this, sorting by comparisons is faster than counting bytes. fastutil uses the same limit. */
    private static final int RADIX_MIN = 1024;
    private static final int BYTES = Long.BYTES;
    private static final int RADIX = 256;
    private static final int TOP_BYTE = BYTES - 1;

    private long[] keys = new long[0];
    private int[] order = new int[0];
    private int[] spare = new int[0];
    private int[] counts;

    /** The array to fill with one key per position before calling {@link #sort}. It may be longer than n. */
    public long[] keys(int n) {
        if (this.keys.length < n) {
            int length = capacity(n);
            this.keys = new long[length];
            this.order = new int[length];
            this.spare = new int[0];
        }
        return this.keys;
    }

    /** Entry i is the original position of the i-th smallest key. Valid for the first n entries, until the next call. */
    public int[] sort(int n) {
        for (int i = 0; i < n; i++) {
            this.order[i] = i;
        }
        if (n < RADIX_MIN) {
            LongArrays.quickSortIndirect(this.order, this.keys, 0, n);
            LongArrays.stabilize(this.order, this.keys, 0, n);
            return this.order;
        }
        return radixSort(n);
    }

    /** Call after the result has been used: lets go of arrays that are too big to keep. */
    public void release() {
        if (this.keys.length > MAX_KEPT) {
            this.keys = new long[0];
            this.order = new int[0];
            this.spare = new int[0];
        }
    }

    private int[] radixSort(int n) {
        if (this.spare.length < n) {
            this.spare = new int[this.order.length];
        }
        countBytes(n);
        for (int b = 0; b < BYTES; b++) {
            if (!allEqual(b, n)) {
                scatter(b, n);
                int[] sorted = this.spare;
                this.spare = this.order;
                this.order = sorted;
            }
        }
        return this.order;
    }

    private void countBytes(int n) {
        if (this.counts == null) {
            this.counts = new int[BYTES * RADIX];
        } else {
            Arrays.fill(this.counts, 0);
        }
        for (int i = 0; i < n; i++) {
            long key = this.keys[i];
            for (int b = 0; b < BYTES; b++) {
                this.counts[b * RADIX + digit(key, b)]++;
            }
        }
    }

    private boolean allEqual(int b, int n) {
        return this.counts[b * RADIX + digit(this.keys[0], b)] == n;
    }

    private void scatter(int b, int n) {
        int base = b * RADIX;
        int next = 0;
        for (int d = 0; d < RADIX; d++) {
            int count = this.counts[base + d];
            this.counts[base + d] = next;
            next += count;
        }
        for (int i = 0; i < n; i++) {
            int position = this.order[i];
            this.spare[this.counts[base + digit(this.keys[position], b)]++] = position;
        }
    }

    /** Flipping the sign bit puts negative keys first. */
    private static int digit(long key, int b) {
        int digit = (int) (key >>> (b * Byte.SIZE)) & 0xFF;
        return b == TOP_BYTE ? digit ^ 0x80 : digit;
    }

    private static int capacity(int n) {
        return n > MAX_KEPT ? n : Math.min(MAX_KEPT, Math.max(RADIX_MIN, Integer.highestOneBit(n) << 1));
    }
}
