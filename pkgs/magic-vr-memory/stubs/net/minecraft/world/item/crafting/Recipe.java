// Compile-only stub: signatures only, never packaged.
package net.minecraft.world.item.crafting;

public interface Recipe<T extends net.minecraft.world.item.crafting.RecipeInput> {
    net.minecraft.world.item.ItemStack getResultItem(net.minecraft.core.HolderLookup.Provider arg0);
    net.minecraft.world.item.crafting.RecipeType<?> getType();
}
