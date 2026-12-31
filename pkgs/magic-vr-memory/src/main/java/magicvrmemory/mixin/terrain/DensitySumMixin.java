package magicvrmemory.mixin.terrain;

import org.spongepowered.asm.mixin.Mixin;

/** Empty on purpose: it makes the plugin see this class, and ScratchArraySwap does the edit. */
@Mixin(targets = "net.minecraft.world.level.levelgen.DensityFunctions$Ap2", remap = false)
abstract class DensitySumMixin {
}
