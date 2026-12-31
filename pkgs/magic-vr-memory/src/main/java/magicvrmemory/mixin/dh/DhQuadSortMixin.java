package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferMergeDirectionEnum;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.LodQuadBuilder;
import java.util.ArrayList;
import magicvrmemory.dh.QuadSorter;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Overwrite;

/** Distant Horizons makes up to seven new arrays each time it sorts the quads of one face. */
@Mixin(value = LodQuadBuilder.class, remap = false)
abstract class DhQuadSortMixin {
    /**
     * @author magic-vr-memory
     * @reason the arrays are local to the method, so only a new body can reuse them
     */
    @Overwrite
    private static void sortQuads(ArrayList<BufferQuad> quads, BufferMergeDirectionEnum direction) {
        QuadSorter.sort(quads, direction);
    }
}
