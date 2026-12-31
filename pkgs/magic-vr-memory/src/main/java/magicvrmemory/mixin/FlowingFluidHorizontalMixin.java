package magicvrmemory.mixin;

import net.minecraft.world.level.material.FlowingFluid;
import org.spongepowered.asm.mixin.Mixin;

/** Adds no methods. The plugin rewrites FlowingFluid's walks over the horizontal directions after this applies. */
@Mixin(FlowingFluid.class)
abstract class FlowingFluidHorizontalMixin {
}
