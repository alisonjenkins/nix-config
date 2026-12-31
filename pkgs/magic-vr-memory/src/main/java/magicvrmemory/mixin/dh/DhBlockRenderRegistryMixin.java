package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.core.dataObjects.render.textures.BlockRenderRegistry;
import com.seibel.distanthorizons.core.wrapperInterfaces.block.IBlockStateWrapper;
import com.seibel.distanthorizons.core.wrapperInterfaces.world.IClientLevelWrapper;
import org.apache.logging.log4j.LogManager;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/** registerBlockState is the only reader of the cached face textures; once it returns, the entry is dead. */
@Mixin(value = BlockRenderRegistry.class, remap = false)
abstract class DhBlockRenderRegistryMixin {
    @Inject(method = "registerBlockState", at = @At("RETURN"), remap = false, require = 0)
    private void magicvrmemory$dropFaceTextures(IBlockStateWrapper state, IClientLevelWrapper level,
                                                CallbackInfoReturnable<Short> cir) {
        try {
            DhTextureCacheAccessor.magicvrmemory$textures().remove(state);
        } catch (Throwable t) {
            LogManager.getLogger("magicvrmemory").warn("dhTextureCache: entry kept, accessor failed: {}", t.toString());
        }
    }
}
