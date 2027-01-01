package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.core.util.RenderDataPointReducingList;
import it.unimi.dsi.fastutil.Arrays;
import it.unimi.dsi.fastutil.Swapper;
import it.unimi.dsi.fastutil.ints.IntComparator;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Overwrite;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.Unique;

/** Distant Horizons creates four small objects for every column it simplifies, though one set serves a whole list. */
@Mixin(value = RenderDataPointReducingList.class, remap = false)
abstract class DhColumnSortMixin {
    @Unique private IntComparator magicvrmemory$bySize;
    @Unique private IntComparator magicvrmemory$byPosition;
    @Unique private Swapper magicvrmemory$sizeSwapper;
    @Unique private Swapper magicvrmemory$positionSwapper;

    @Shadow
    private int sortBySizeComparator(int index1, int index2) {
        throw new AssertionError();
    }

    @Shadow
    private void sortBySizeSwapper(int index1, int index2) {
        throw new AssertionError();
    }

    @Shadow
    private int sortByPositionComparator(int index1, int index2) {
        throw new AssertionError();
    }

    @Shadow
    private void sortByPositionSwapper(int index1, int index2) {
        throw new AssertionError();
    }

    /**
     * @author magic-vr-memory
     * @reason keeps the comparator and swapper for the next column
     */
    @Overwrite
    public void sortBySize(int size) {
        if (this.magicvrmemory$bySize == null) {
            this.magicvrmemory$bySize = (a, b) -> this.sortBySizeComparator(a, b);
            this.magicvrmemory$sizeSwapper = (a, b) -> this.sortBySizeSwapper(a, b);
        }
        Arrays.quickSort(0, size, this.magicvrmemory$bySize, this.magicvrmemory$sizeSwapper);
    }

    /**
     * @author magic-vr-memory
     * @reason keeps the comparator and swapper for the next column
     */
    @Overwrite
    public void sortByPosition(int size) {
        if (this.magicvrmemory$byPosition == null) {
            this.magicvrmemory$byPosition = (a, b) -> this.sortByPositionComparator(a, b);
            this.magicvrmemory$positionSwapper = (a, b) -> this.sortByPositionSwapper(a, b);
        }
        Arrays.quickSort(0, size, this.magicvrmemory$byPosition, this.magicvrmemory$positionSwapper);
    }
}
