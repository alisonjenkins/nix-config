package magicvrmemory.terrain;

import magicvrmemory.core.SmallGrid;
import net.minecraft.core.BlockPos;

/** The positions inside structure templates, which repeat from one template to the next. */
public final class TemplatePositions {
    // Structure blocks save up to 48 blocks per axis; some mods ship larger templates.
    private static final int SIDE = 64;
    private static final SmallGrid<BlockPos> GRID = new SmallGrid<>(SIDE, BlockPos::new);

    private TemplatePositions() {
    }

    public static BlockPos at(int x, int y, int z) {
        return GRID.at(x, y, z);
    }
}
