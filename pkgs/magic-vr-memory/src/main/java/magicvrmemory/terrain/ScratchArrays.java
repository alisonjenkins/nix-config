package magicvrmemory.terrain;

import java.util.Arrays;

/** Lends the short-lived number arrays that world generation adds two density functions with. */
public final class ScratchArrays {
    static final int KEPT = 16;
    static final int LONGEST = 4096;
    private static final ThreadLocal<Shelf> SHELF = ThreadLocal.withInitial(Shelf::new);

    private ScratchArrays() {
    }

    /** Same as new double[length]. The caller owns it until it gives it back. */
    public static double[] take(int length) {
        double[] kept = SHELF.get().remove(length);
        if (kept == null) {
            return new double[length];
        }
        Arrays.fill(kept, 0.0);
        return kept;
    }

    /** Never called after an exception; the array is then collected as usual. */
    public static void giveBack(double[] array) {
        SHELF.get().add(array);
    }

    private static final class Shelf {
        private final double[][] arrays = new double[KEPT][];
        private int size;

        private double[] remove(int length) {
            for (int i = size - 1; i >= 0; i--) {
                double[] found = arrays[i];
                if (found.length == length) {
                    size--;
                    arrays[i] = arrays[size];
                    arrays[size] = null;
                    return found;
                }
            }
            return null;
        }

        private void add(double[] array) {
            if (size < KEPT && array.length <= LONGEST) {
                arrays[size++] = array;
            }
        }
    }
}
