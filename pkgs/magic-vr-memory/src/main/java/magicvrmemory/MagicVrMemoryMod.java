package magicvrmemory;

import net.neoforged.api.distmarker.Dist;
import net.neoforged.fml.common.Mod;

/** Entry class only. Patches are mixins and the title screen hook; this class loads on the client. */
@Mod(value = "magicvrmemory", dist = Dist.CLIENT)
public final class MagicVrMemoryMod {
    public MagicVrMemoryMod() {
    }
}
