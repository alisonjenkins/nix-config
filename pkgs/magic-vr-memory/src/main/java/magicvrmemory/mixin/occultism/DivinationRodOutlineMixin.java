package magicvrmemory.mixin.occultism;

import com.klikli_dev.occultism.Occultism;
import com.klikli_dev.occultism.integration.theurgy.TheurgyIntegration;
import com.llamalad7.mixinextras.sugar.Local;
import net.minecraft.core.BlockPos;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** With Theurgy installed, Occultism sends a particle instead of outlining the block. This does both. */
@Mixin(value = TheurgyIntegration.class, remap = false)
abstract class DivinationRodOutlineMixin {
    /** As long as Occultism's own outline lasts without Theurgy. */
    private static final long OUTLINE_MILLIS = 10_000L;

    @Inject(method = "spawnDivinationResultParticle", at = @At("TAIL"), require = 0, remap = false)
    private static void magicvrmemory$outlineResult(CallbackInfo ci, @Local(argsOnly = true) BlockPos result) {
        if (result != null) {
            Occultism.SELECTED_BLOCK_RENDERER.selectBlock(result, System.currentTimeMillis() + OUTLINE_MILLIS);
        }
    }
}
