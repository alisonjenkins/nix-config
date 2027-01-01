package magicvrmemory.mixin.jei;

import java.util.List;
import mezz.jei.api.ingredients.ITypedIngredient;
import mezz.jei.library.ingredients.RecipeIngredientSupplier;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Mutable;
import org.spongepowered.asm.mixin.gen.Accessor;

@Mixin(value = RecipeIngredientSupplier.FocusLink.Slot.class, remap = false)
public interface FocusLinkSlotAccessor {
    @Mutable
    @Accessor(value = "ingredients", remap = false)
    void magicvrmemory$setIngredients(List<ITypedIngredient<?>> ingredients);
}
