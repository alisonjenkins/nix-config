package magicvrmemory.patch;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import net.minecraft.core.HolderLookup;
import net.minecraft.server.MinecraftServer;
import net.minecraft.tags.ItemTags;
import net.minecraft.tags.TagKey;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.crafting.RecipeHolder;
import net.minecraft.world.item.crafting.RecipeType;

/** woodcutterRecipes: the recipes that Hexerei 0.5.0.3's plank loop can use, in their original order. */
public final class WoodcutterRecipesPatch {
    private WoodcutterRecipesPatch() {
    }

    public static Collection<RecipeHolder<?>> wooden(Collection<RecipeHolder<?>> recipes, MinecraftServer server) {
        // The tags that the loop tests a result against. It ignores a recipe that matches none.
        List<TagKey<Item>> tags = List.of(
                ItemTags.BOATS, ItemTags.SIGNS, ItemTags.WOODEN_SLABS, ItemTags.WOODEN_STAIRS,
                ItemTags.WOODEN_DOORS, ItemTags.WOODEN_TRAPDOORS, ItemTags.WOODEN_BUTTONS,
                ItemTags.WOODEN_FENCES, ItemTags.FENCE_GATES, ItemTags.WOODEN_PRESSURE_PLATES);
        HolderLookup.Provider registries = server.registryAccess();
        List<RecipeHolder<?>> kept = new ArrayList<>();
        for (RecipeHolder<?> holder : recipes) {
            if (holder.value().getType() != RecipeType.CRAFTING) {
                continue;
            }
            ItemStack result = holder.value().getResultItem(registries);
            for (TagKey<Item> tag : tags) {
                if (result.is(tag)) {
                    kept.add(holder);
                    break;
                }
            }
        }
        return kept;
    }
}
