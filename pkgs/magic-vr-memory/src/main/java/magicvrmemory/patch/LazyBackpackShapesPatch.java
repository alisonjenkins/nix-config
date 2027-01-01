package magicvrmemory.patch;

import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Function;
import magicvrmemory.core.LazyMap;
import net.minecraft.core.BlockPos;
import net.minecraft.world.level.EmptyBlockGetter;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Works out a placed backpack's outline when a player first points at it. Sophisticated Backpacks does it for
 * every facing and upgrade of its six backpacks at each resource load, by joining hundreds of model boxes.
 */
public final class LazyBackpackShapesPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");
    /** Debug only: log a hash of every backpack outline at the title screen, to compare a launch without the patch. */
    static final boolean CHECK = Boolean.getBoolean("magicvrmemory.lazyBackpackShapesCheck");
    private static final AtomicBoolean FAILURE_LOGGED = new AtomicBoolean();

    private static volatile Map<BlockState, VoxelShape> latest = Map.of();

    private LazyBackpackShapesPatch() {
    }

    /** A new map for each resource load, so a thread still on the old models can't store into it. */
    public static Map<BlockState, VoxelShape> shapes(Function<BlockState, VoxelShape> compute) {
        LOG.info("lazyBackpackShapes: working out backpack outlines on first use");
        Map<BlockState, VoxelShape> shapes = new LazyMap<>(compute, LazyBackpackShapesPatch::failed);
        latest = shapes;
        return shapes;
    }

    /** The mod then uses the outline of the plain model. */
    private static void failed(Throwable t) {
        if (FAILURE_LOGGED.compareAndSet(false, true)) {
            LOG.warn("lazyBackpackShapes: no outline for a backpack, further failures not logged", t);
        }
    }

    /** At the title screen. It asks for every outline, so it is for a test launch only. */
    static void check() {
        int before = latest.size();
        int states = 0;
        int boxes = 0;
        long hash = 0;
        for (BlockState state : Block.BLOCK_STATE_REGISTRY) {
            String name = state.toString();
            if (name.startsWith("Block{sophisticatedbackpacks:")) {
                // Every box: a shape's own toString gives only its outer bounds.
                List<?> parts = state.getShape(EmptyBlockGetter.INSTANCE, BlockPos.ZERO).toAabbs();
                states++;
                boxes += parts.size();
                hash = hash * 31 + (name + parts).hashCode();
            }
        }
        LOG.info("lazyBackpackShapes check: {} states, {} boxes, hash {}, worked out before {} and after {}, "
                + "a failure was logged: {}", states, boxes, Long.toHexString(hash), before, latest.size(),
                FAILURE_LOGGED.get());
    }
}
