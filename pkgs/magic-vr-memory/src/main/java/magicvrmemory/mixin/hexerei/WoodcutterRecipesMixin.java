package magicvrmemory.mixin.hexerei;

import com.llamalad7.mixinextras.injector.ModifyExpressionValue;
import com.llamalad7.mixinextras.sugar.Local;
import com.llamalad7.mixinextras.sugar.Share;
import com.llamalad7.mixinextras.sugar.ref.LocalRef;
import java.util.Collection;
import magicvrmemory.patch.WoodcutterRecipesPatch;
import net.minecraft.server.MinecraftServer;
import net.minecraft.world.item.crafting.RecipeHolder;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** Hexerei asks for every recipe once per plank. The short list lives for one call, so a later call sees new recipes. */
@Mixin(targets = "net.joefoxe.hexerei.data.recipes.WoodcutterRecipes", remap = false)
abstract class WoodcutterRecipesMixin {
    @ModifyExpressionValue(method = "createRecipes", require = 0, remap = false,
            at = @At(value = "INVOKE", remap = false,
                    target = "Lnet/minecraft/world/item/crafting/RecipeManager;getRecipes()Ljava/util/Collection;"))
    private static Collection<RecipeHolder<?>> magicvrmemory$onlyWoodenRecipes(
            Collection<RecipeHolder<?>> recipes, @Local(argsOnly = true) MinecraftServer server,
            @Share("wooden") LocalRef<Collection<RecipeHolder<?>>> wooden) {
        Collection<RecipeHolder<?>> kept = wooden.get();
        if (kept == null) {
            kept = WoodcutterRecipesPatch.wooden(recipes, server);
            wooden.set(kept);
        }
        return kept;
    }
}
