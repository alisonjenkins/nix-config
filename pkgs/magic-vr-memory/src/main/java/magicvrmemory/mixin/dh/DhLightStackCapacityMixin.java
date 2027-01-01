package magicvrmemory.mixin.dh;

import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.Constant;
import org.spongepowered.asm.mixin.injection.ModifyConstant;

/** Start the pooled light stacks small; fastutil grows them on demand and the pool keeps the grown arrays. */
@Mixin(targets = "com.seibel.distanthorizons.core.generation.DhLightingEngine$StableLightPosStack", remap = false)
abstract class DhLightStackCapacityMixin {
    private static final int INITIAL_CAPACITY = 1024;

    @ModifyConstant(method = "<init>()V", constant = @Constant(intValue = 120000), remap = false, require = 0)
    private int magicvrmemory$initialCapacity(int original) {
        return INITIAL_CAPACITY;
    }
}
