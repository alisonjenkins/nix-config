package magicvrmemory.mixin.jei;

import com.llamalad7.mixinextras.injector.ModifyReturnValue;
import java.util.List;
import java.util.Objects;
import mezz.jei.api.ingredients.ITypedIngredient;
import mezz.jei.library.gui.recipes.supplier.builder.IngredientSupplierBuilder;
import mezz.jei.library.ingredients.RecipeIngredientSupplier;
import org.apache.logging.log4j.LogManager;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/**
 * RecipeTypeData keeps the focus links for good. Each slot list is an unmodifiable view of an
 * ArrayList; an immutable copy is one object less. JEI only iterates and indexes these lists.
 */
@Mixin(value = IngredientSupplierBuilder.class, remap = false)
abstract class IngredientSupplierBuilderMixin {
    @ModifyReturnValue(method = "buildIngredientSupplier", at = @At("RETURN"), remap = false, require = 0)
    private RecipeIngredientSupplier magicvrmemory$compactFocusLinkLists(RecipeIngredientSupplier supplier) {
        try {
            for (RecipeIngredientSupplier.FocusLink link : supplier.getFocusLinks()) {
                for (RecipeIngredientSupplier.FocusLink.Slot slot : link.slots()) {
                    // List.copyOf rejects nulls, which mark empty positions.
                    if (slot.ingredients().stream().allMatch(Objects::nonNull)) {
                        List<ITypedIngredient<?>> copy = List.copyOf(slot.ingredients());
                        ((FocusLinkSlotAccessor) (Object) slot).magicvrmemory$setIngredients(copy);
                    }
                }
            }
        } catch (Throwable t) {
            LogManager.getLogger("magicvrmemory").warn("jeiFocusLists: focus lists kept as built: {}", t.toString());
        }
        return supplier;
    }
}
