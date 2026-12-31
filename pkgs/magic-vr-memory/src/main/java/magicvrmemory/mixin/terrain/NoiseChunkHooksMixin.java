package magicvrmemory.mixin.terrain;

import org.spongepowered.asm.mixin.Mixin;

/** Empty on purpose: it makes the plugin see this class, and FluidHookSkip does the edit. */
@Mixin(targets = "net.minecraft.world.level.levelgen.NoiseChunk", remap = false)
abstract class NoiseChunkHooksMixin {
}
