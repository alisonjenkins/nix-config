package magicvrmemory.mixin.dh;

import java.util.concurrent.ConcurrentHashMap;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.gen.Accessor;

@Mixin(targets = "com.seibel.distanthorizons.common.wrappers.block.ClientBlockStateTextureCache_neoforge", remap = false)
public interface DhTextureCacheAccessor {
    @Accessor(value = "TEXTURES_BY_BLOCK_WRAPPER", remap = false)
    static ConcurrentHashMap<?, ?> magicvrmemory$textures() {
        throw new AssertionError();
    }
}
