package magicvrmemory.dh;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferMergeDirectionEnum;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import java.util.ArrayList;
import java.util.Arrays;
import magicvrmemory.core.StableKeySort;

/** Sorts one face's quads as LodQuadBuilder does, in arrays that each builder thread keeps. */
public final class QuadSorter {
    private static final ThreadLocal<QuadSorter> PER_THREAD = ThreadLocal.withInitial(QuadSorter::new);
    private static final BufferQuad[] NONE = new BufferQuad[0];
    /** A longer copy of the quads is dropped afterwards. The kept one needs at most 256 KB. */
    private static final int MAX_KEPT = 65536;

    private final StableKeySort sorter = new StableKeySort();
    private BufferQuad[] quads = NONE;

    private QuadSorter() {
    }

    public static void sort(ArrayList<BufferQuad> list, BufferMergeDirectionEnum direction) {
        PER_THREAD.get().sortList(list, direction);
    }

    private void sortList(ArrayList<BufferQuad> list, BufferMergeDirectionEnum direction) {
        int n = list.size();
        long[] keys = this.sorter.keys(n);
        if (this.quads.length < n) {
            this.quads = new BufferQuad[keys.length];
        }
        BufferQuad[] unsorted = list.toArray(this.quads);
        boolean eastWest = direction == BufferMergeDirectionEnum.EastWest;
        for (int i = 0; i < n; i++) {
            keys[i] = eastWest ? unsorted[i].sortKeyEastWest : unsorted[i].sortKeyNorthSouth;
        }
        int[] order = this.sorter.sort(n);
        for (int i = 0; i < n; i++) {
            list.set(i, unsorted[order[i]]);
        }
        this.sorter.release();
        if (unsorted.length > MAX_KEPT) {
            this.quads = NONE;
        } else {
            Arrays.fill(unsorted, 0, n, null);
        }
    }
}
