package magicvrmemory;

import magicvrmemory.patch.SoftHeapPatch;
import net.neoforged.api.distmarker.Dist;
import net.neoforged.fml.common.Mod;

/** Client entry class, so a server keeps its own heap limit. Every other patch is a mixin or the title screen hook. */
@Mod(value = "magicvrmemory", dist = Dist.CLIENT)
public final class MagicVrMemoryMod {
    public MagicVrMemoryMod() {
        SoftHeapPatch.onGameStart();
    }
}
