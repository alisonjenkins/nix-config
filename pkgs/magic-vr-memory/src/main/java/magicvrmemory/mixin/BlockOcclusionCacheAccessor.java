package magicvrmemory.mixin;

import it.unimi.dsi.fastutil.objects.Object2ByteLinkedOpenHashMap;
import net.minecraft.world.level.block.Block;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.gen.Accessor;

@Mixin(Block.class)
public interface BlockOcclusionCacheAccessor {
    @Accessor("OCCLUSION_CACHE")
    static ThreadLocal<Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey>> magicvrmemory$get() {
        throw new AssertionError();
    }
}
