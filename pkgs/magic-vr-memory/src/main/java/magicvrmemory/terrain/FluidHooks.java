package magicvrmemory.terrain;

import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.state.BlockState;

/** The question that YUNG's API and Iron's Spells ask first about each generated block. */
public final class FluidHooks {
    private FluidHooks() {
    }

    /** False when both mods leave the block as it is. */
    public static boolean matter(BlockState state) {
        return state != null && (state.is(Blocks.WATER) || state.is(Blocks.LAVA));
    }
}
