package magicvrmemory.mixin.owo;

import net.minecraft.world.item.ItemStack;
import org.spongepowered.asm.mixin.Mixin;

/** Empty on purpose: it makes the plugin see this class, and WrapperSkip does the edit. */
@Mixin(value = ItemStack.class, remap = false)
abstract class ItemStackWrapperMixin {
}
