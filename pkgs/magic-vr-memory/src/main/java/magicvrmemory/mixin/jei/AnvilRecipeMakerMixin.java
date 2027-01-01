package magicvrmemory.mixin.jei;

import com.llamalad7.mixinextras.injector.ModifyReturnValue;
import java.util.List;
import magicvrmemory.jei.ItemStacks;
import magicvrmemory.jei.LazyStackList;
import mezz.jei.library.plugins.vanilla.anvil.AnvilRecipeMaker;
import net.minecraft.world.item.ItemStack;
import org.apache.logging.log4j.LogManager;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** getEnchantedIngredients builds the enchantment recipes' output list (one stack per book). */
@Mixin(value = AnvilRecipeMaker.class, remap = false)
abstract class AnvilRecipeMakerMixin {
    @ModifyReturnValue(method = "getEnchantedIngredients", at = @At("RETURN"), remap = false, require = 0)
    private List<ItemStack> magicvrmemory$compactOutputs(List<ItemStack> outputs) {
        try {
            return LazyStackList.compact(outputs, ItemStacks.INSTANCE);
        } catch (Throwable t) {
            LogManager.getLogger("magicvrmemory").warn("jeiLazyStacks: anvil outputs kept as built: {}", t.toString());
            return outputs;
        }
    }
}
