package magicvrmemory.mixin.jei;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import java.util.List;
import magicvrmemory.jei.GrindstoneBottoms;
import magicvrmemory.jei.ItemStacks;
import magicvrmemory.jei.LazyStackList;
import mezz.jei.library.plugins.vanilla.grindstone.GrindstoneRecipe;
import mezz.jei.library.plugins.vanilla.grindstone.GrindstoneRecipeMaker;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.world.item.ItemStack;
import org.apache.logging.log4j.LogManager;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

@Mixin(value = GrindstoneRecipeMaker.class, remap = false)
abstract class GrindstoneRecipeMakerMixin {
    @WrapOperation(
            method = "getDisenchantRecipes",
            at = @At(value = "NEW",
                    target = "Lmezz/jei/library/plugins/vanilla/grindstone/GrindstoneRecipe;<init>("
                            + "Ljava/util/List;Ljava/util/List;Ljava/util/List;IILnet/minecraft/resources/ResourceLocation;)V"),
            remap = false, require = 0)
    private static GrindstoneRecipe magicvrmemory$compactLists(
            List<ItemStack> topInputs, List<ItemStack> bottomInputs, List<ItemStack> outputs,
            int minXp, int maxXp, ResourceLocation uid, Operation<GrindstoneRecipe> original) {
        List<ItemStack> top = topInputs;
        List<ItemStack> bottom = bottomInputs;
        List<ItemStack> out = outputs;
        try {
            top = LazyStackList.compact(topInputs, ItemStacks.INSTANCE);
            bottom = GrindstoneBottoms.sharedIfEmpty(bottomInputs, ItemStack.EMPTY, ItemStack::isEmpty);
            out = LazyStackList.compact(outputs, ItemStacks.INSTANCE);
        } catch (Throwable t) {
            LogManager.getLogger("magicvrmemory").warn("jeiLazyStacks: grindstone lists kept as built: {}", t.toString());
        }
        return original.call(top, bottom, out, minXp, maxXp, uid);
    }
}
