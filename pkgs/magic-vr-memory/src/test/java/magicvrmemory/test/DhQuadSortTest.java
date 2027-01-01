package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferMergeDirectionEnum;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import com.seibel.distanthorizons.core.enums.EDhDirection;
import it.unimi.dsi.fastutil.longs.LongArrays;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import java.util.stream.IntStream;
import magicvrmemory.core.StableKeySort;
import magicvrmemory.dh.QuadSorter;

/** Compares the quad sort with the code it replaces. */
public final class DhQuadSortTest {
    private static final int[] SIZES = {0, 1, 2, 3, 17, 1023, 1024, 1025, 5000, 65536, 65537, 90000, 40};

    private DhQuadSortTest() {
    }

    public static void main(String[] args) {
        keySortTests();
        quadSortTests();
        Checks.finish();
    }

    private static void keySortTests() {
        StableKeySort sorter = new StableKeySort();
        Random random = new Random(1);
        for (int kind = 0; kind < 4; kind++) {
            boolean same = true;
            for (int n : SIZES) {
                long[] keys = new long[n];
                for (int i = 0; i < n; i++) {
                    keys[i] = key(random, kind);
                }
                same &= sameOrder(sorter, keys);
            }
            check("sort: same order as fastutil for " + List.of("random", "few distinct", "edge", "equal").get(kind)
                    + " keys", same);
        }
    }

    private static long key(Random random, int kind) {
        long[] edges = {0, 1, -1, 255, 256, Long.MAX_VALUE, Long.MIN_VALUE, Integer.MAX_VALUE, Integer.MIN_VALUE};
        return switch (kind) {
            case 0 -> random.nextLong();
            case 1 -> (long) random.nextInt(5) << (Byte.SIZE * random.nextInt(8));
            case 2 -> edges[random.nextInt(edges.length)];
            default -> 7L;
        };
    }

    private static boolean sameOrder(StableKeySort sorter, long[] keys) {
        int n = keys.length;
        System.arraycopy(keys, 0, sorter.keys(n), 0, n);
        int[] actual = sorter.sort(n);
        int[] expected = originalOrder(keys);
        boolean same = true;
        for (int i = 0; i < n; i++) {
            same &= actual[i] == expected[i];
        }
        sorter.release();
        return same;
    }

    private static int[] originalOrder(long[] keys) {
        int[] order = IntStream.range(0, keys.length).toArray();
        LongArrays.radixSortIndirect(order, keys, true);
        return order;
    }

    /** What LodQuadBuilder.sortQuads does. */
    private static void originalSort(ArrayList<BufferQuad> list, BufferMergeDirectionEnum direction) {
        BufferQuad[] quads = list.toArray(new BufferQuad[0]);
        long[] keys = new long[quads.length];
        for (int i = 0; i < keys.length; i++) {
            keys[i] = direction == BufferMergeDirectionEnum.EastWest ? quads[i].sortKeyEastWest : quads[i].sortKeyNorthSouth;
        }
        int[] order = originalOrder(keys);
        for (int i = 0; i < quads.length; i++) {
            list.set(i, quads[order[i]]);
        }
    }

    private static void quadSortTests() {
        boolean same = IntStream.range(0, 64).parallel().allMatch(seed -> {
            Random random = new Random(seed);
            ArrayList<BufferQuad> expected = DhQuads.quads(random, random.nextInt(4000), EDhDirection.UP);
            ArrayList<BufferQuad> actual = new ArrayList<>(expected);
            boolean equal = true;
            for (BufferMergeDirectionEnum direction : BufferMergeDirectionEnum.values()) {
                originalSort(expected, direction);
                QuadSorter.sort(actual, direction);
                equal &= sameObjects(expected, actual);
            }
            return equal;
        });
        check("quads: sorted lists hold the same objects in the same order, on many threads", same);
    }

    private static boolean sameObjects(List<BufferQuad> a, List<BufferQuad> b) {
        return a.size() == b.size() && IntStream.range(0, a.size()).allMatch(i -> a.get(i) == b.get(i));
    }
}
