package magicvrmemory.jei;

import magicvrmemory.core.WeakPool;
import net.minecraft.core.component.DataComponentPatch;

/** One shared instance per distinct patch. Patches from ItemStack.getComponentsPatch() are copy-on-write, so sharing is safe. */
public final class PatchPool {
    private static final WeakPool<DataComponentPatch> POOL = new WeakPool<>();

    public static DataComponentPatch intern(DataComponentPatch patch) {
        return patch.isEmpty() ? DataComponentPatch.EMPTY : POOL.intern(patch);
    }

    private PatchPool() {
    }
}
