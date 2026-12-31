package magicvrmemory;

import magicvrmemory.patch.SoftHeapPatch;
import net.neoforged.api.distmarker.Dist;
import net.neoforged.fml.common.Mod;

/** Entry class. Loads on the client only. Every other patch is a mixin or the title screen hook. */
@Mod(value = "magicvrmemory", dist = Dist.CLIENT)
public final class MagicVrMemoryMod {
    public MagicVrMemoryMod() {
        SoftHeapPatch.onGameStart();
    }
}
