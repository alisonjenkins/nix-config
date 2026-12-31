package magicvrmemory.mixin.owo;

import io.wispforest.owo.ext.DerivedComponentMap;
import io.wispforest.owo.ext.OwoItem;
import java.util.Set;
import net.minecraft.core.component.DataComponentMap;
import net.minecraft.core.component.DataComponentPatch;
import net.minecraft.core.component.DataComponentType;
import net.minecraft.core.component.PatchedDataComponentMap;
import net.minecraft.world.item.ItemStack;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Mutable;
import org.spongepowered.asm.mixin.Overwrite;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** delegate == null means "nothing derived, read base". Items that derive still get one. */
@Mixin(value = DerivedComponentMap.class, remap = false)
abstract class DerivedComponentMapMixin {
    @Shadow @Final private DataComponentMap base;
    @Shadow @Final @Mutable private PatchedDataComponentMap delegate;

    @Inject(method = "<init>", at = @At("RETURN"), remap = false, require = 0)
    private void magicvrmemory$dropEmptyDelegate(CallbackInfo ci) {
        this.delegate = null;
    }

    /** @reason delegate may be null */
    @Overwrite(remap = false)
    public <T> T get(DataComponentType<? extends T> type) {
        PatchedDataComponentMap derived = this.delegate;
        return derived == null ? this.base.get(type) : derived.get(type);
    }

    /** @reason delegate may be null */
    @Overwrite(remap = false)
    public Set<DataComponentType<?>> keySet() {
        PatchedDataComponentMap derived = this.delegate;
        return derived == null ? this.base.keySet() : derived.keySet();
    }

    /** @reason only allocate a delegate when the item derives something */
    @Overwrite(remap = false)
    public void derive(ItemStack stack) {
        // Cleared first: the item reads the stack's components through this map.
        this.delegate = null;
        DataComponentPatch.Builder builder = DataComponentPatch.builder();
        ((OwoItem) (Object) stack.getItem()).deriveStackComponents(stack.getComponents(), builder);
        DataComponentPatch patch = builder.build();
        if (!patch.isEmpty()) {
            PatchedDataComponentMap derived = new PatchedDataComponentMap(this.base);
            derived.restorePatch(patch);
            this.delegate = derived;
        }
    }
}
