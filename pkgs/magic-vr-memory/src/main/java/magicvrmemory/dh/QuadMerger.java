package magicvrmemory.dh;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferMergeDirectionEnum;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import java.util.ArrayList;

/** Merges one face's sorted quads as LodQuadBuilder does, and keeps the merged-away ones for its next quads. */
public final class QuadMerger {
    /** At most about 3 MB for each builder thread. */
    static final int MAX_SPARE = 32768;

    private QuadMerger() {
    }

    /**
     * A quad goes to spare only after tryMerge returned true. tryMerge refuses quads with hasError set, the one field that
     * BufferQuad.set leaves alone, so a reused quad is the same as a new one.
     */
    public static long merge(ArrayList<BufferQuad> sorted, BufferMergeDirectionEnum direction, byte detailLevel,
            ArrayList<BufferQuad> spare) {
        int size = sorted.size();
        BufferQuad current = sorted.get(0);
        int kept = 1;
        for (int i = 1; i < size; i++) {
            BufferQuad next = sorted.get(i);
            if (!current.tryMerge(next, direction, detailLevel)) {
                sorted.set(kept++, next);
                current = next;
            } else if (spare.size() < MAX_SPARE) {
                spare.add(next);
            }
        }
        if (kept < size) {
            sorted.subList(kept, size).clear();
        }
        return size - kept;
    }
}
