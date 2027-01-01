package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferMergeDirectionEnum;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.BufferQuad;
import com.seibel.distanthorizons.core.dataObjects.render.bufferBuilding.LodQuadBuilder;
import com.seibel.distanthorizons.core.enums.EDhDirection;
import java.util.ArrayList;
import magicvrmemory.dh.QuadMerger;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Overwrite;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.Unique;

/** Distant Horizons reuses the quads it draws, but drops every quad that it merged into a neighbour. */
@Mixin(value = LodQuadBuilder.class, remap = false)
abstract class DhQuadReuseMixin {
    @Shadow @Final private ArrayList<BufferQuad>[] opaqueQuads;
    @Shadow @Final private ArrayList<BufferQuad>[] transparentQuads;
    @Shadow @Final private ArrayList<BufferQuad> bufferQuadCacheList;
    @Shadow private boolean doTransparency;
    @Shadow private byte detailLevel;

    @Shadow
    private static void sortQuads(ArrayList<BufferQuad> quads, BufferMergeDirectionEnum direction) {
        throw new AssertionError();
    }

    /**
     * @author magic-vr-memory
     * @reason the method that merges is static and cannot reach the builder's list of spare quads
     */
    @Overwrite
    public void mergeQuads() {
        for (int face = 0; face < this.opaqueQuads.length; face++) {
            magicvrmemory$mergeFace(face, BufferMergeDirectionEnum.EastWest);
            if (face == EDhDirection.UP.faceIndex || face == EDhDirection.DOWN.faceIndex) {
                magicvrmemory$mergeFace(face, BufferMergeDirectionEnum.NorthSouthOrUpDown);
            }
        }
    }

    @Unique
    private void magicvrmemory$mergeFace(int face, BufferMergeDirectionEnum direction) {
        magicvrmemory$mergeList(this.opaqueQuads[face], direction);
        if (this.doTransparency) {
            magicvrmemory$mergeList(this.transparentQuads[face], direction);
        }
    }

    @Unique
    private void magicvrmemory$mergeList(ArrayList<BufferQuad> quads, BufferMergeDirectionEnum direction) {
        if (quads.size() > 1) {
            sortQuads(quads, direction);
            QuadMerger.merge(quads, direction, this.detailLevel, this.bufferQuadCacheList);
        }
    }
}
