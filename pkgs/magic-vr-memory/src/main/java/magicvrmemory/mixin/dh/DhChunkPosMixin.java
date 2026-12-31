package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.core.pos.DhChunkPos;
import magicvrmemory.core.ChunkPosHash;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Overwrite;
import org.spongepowered.asm.mixin.Shadow;

/** Distant Horizons hashes every queued position each time it picks the next chunk. */
@Mixin(value = DhChunkPos.class, remap = false)
abstract class DhChunkPosMixin {
    @Shadow
    protected int x;
    @Shadow
    protected int z;

    /**
     * @author magic-vr-memory
     * @reason an injector would create a callback object for every call
     */
    @Override
    @Overwrite
    public int hashCode() {
        return ChunkPosHash.of(this.x, this.z);
    }
}
