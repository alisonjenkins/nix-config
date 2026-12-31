package magicvrmemory.mixin.jei;

import com.google.common.cache.LoadingCache;
import mezz.jei.common.ingredients.itemStacks.TypedItemStack;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.gen.Accessor;

@Mixin(value = TypedItemStack.class, remap = false)
public interface TypedItemStackAccessor {
    @Accessor(value = "CACHE", remap = false)
    static LoadingCache<?, ?> magicvrmemory$cache() {
        throw new AssertionError();
    }
}
