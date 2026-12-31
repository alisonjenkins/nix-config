package magicvrmemory.mixin.jei;

import magicvrmemory.jei.PatchPool;
import net.minecraft.core.component.DataComponentPatch;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.ModifyVariable;

/** Every count-1 JEI ingredient with components passes through this factory. */
@Mixin(targets = "mezz.jei.common.ingredients.itemStacks.NormalizedTypedItemStack", remap = false)
abstract class NormalizedTypedItemStackMixin {
    @ModifyVariable(method = "create", at = @At("HEAD"), argsOnly = true, remap = false, require = 0)
    private static DataComponentPatch magicvrmemory$poolPatch(DataComponentPatch patch) {
        return PatchPool.intern(patch);
    }
}
