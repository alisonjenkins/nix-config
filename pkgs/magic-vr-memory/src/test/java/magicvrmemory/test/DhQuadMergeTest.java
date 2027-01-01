package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferMergeDirectionEnum;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import com.seibel.distanthorizons.core.enums.EDhDirection;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.ListIterator;
import java.util.Objects;
import java.util.Random;
import magicvrmemory.dh.QuadMerger;

/** Compares the quad merge with the code it replaces. */
public final class DhQuadMergeTest {
    private static final byte DETAIL = 0;

    private DhQuadMergeTest() {
    }

    public static void main(String[] args) {
        mergeTests();
        Checks.finish();
    }

    /** What LodQuadBuilder.mergeQuadsInternal does after sorting. */
    private static long originalMerge(ArrayList<BufferQuad> list, BufferMergeDirectionEnum direction) {
        long merged = 0;
        ListIterator<BufferQuad> quads = list.listIterator();
        BufferQuad current = quads.next();
        while (quads.hasNext()) {
            BufferQuad next = quads.next();
            if (current.tryMerge(next, direction, DETAIL)) {
                merged++;
                quads.set(null);
            } else {
                current = next;
            }
        }
        list.removeIf(Objects::isNull);
        return merged;
    }

    private static void mergeTests() {
        boolean same = true;
        boolean spareClean = true;
        long total = 0;
        ArrayList<BufferQuad> spare = new ArrayList<>();
        for (int seed = 0; seed < 60; seed++) {
            EDhDirection face = EDhDirection.values()[seed % 6];
            int count = 2 + new Random(seed).nextInt(3000);
            ArrayList<BufferQuad> expected = DhQuads.quads(new Random(seed), count, face);
            ArrayList<BufferQuad> actual = DhQuads.quads(new Random(seed), count, face);
            for (BufferMergeDirectionEnum direction : BufferMergeDirectionEnum.values()) {
                sort(expected, direction);
                sort(actual, direction);
                long merged = originalMerge(expected, direction);
                same &= merged == QuadMerger.merge(actual, direction, DETAIL, spare) && DhQuads.sameFields(expected, actual);
                total += merged;
            }
            spareClean &= spare.stream().noneMatch(quad -> quad.hasError) && spare.stream().noneMatch(actual::contains);
        }
        check("merge: quads really merged in this test", total > 1000);
        check("merge: same quads left, field by field", same);
        check("merge: spare quads are unused and carry no error mark", spareClean);
        check("merge: the spare list has a limit", spare.size() == Math.min(total, 32768));

        BufferQuad reused = spare.get(0);
        BufferQuad fresh = new BufferQuad();
        DhQuads.fill(new Random(9), reused, EDhDirection.UP);
        DhQuads.fill(new Random(9), fresh, EDhDirection.UP);
        check("merge: a refilled spare quad equals a new one", DhQuads.sameFields(List.of(fresh), List.of(reused)));
    }

    private static void sort(ArrayList<BufferQuad> quads, BufferMergeDirectionEnum direction) {
        quads.sort(Comparator.comparingLong(quad ->
                direction == BufferMergeDirectionEnum.EastWest ? quad.sortKeyEastWest : quad.sortKeyNorthSouth));
    }
}
