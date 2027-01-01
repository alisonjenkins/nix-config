package magicvrmemory.patch;

import ca.fxco.moreculling.MoreCulling;
import ca.fxco.moreculling.api.blockstate.StateCullingShapeCache;
import ca.fxco.moreculling.api.model.BakedOpacity;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicBoolean;
import magicvrmemory.core.Switches;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.world.level.EmptyBlockGetter;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.shapes.BooleanOp;
import net.minecraft.world.phys.shapes.Shapes;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Works out a block state's culling shapes when a face is first drawn. MoreCulling does it for every state in
 * the game at each resource load, which makes ModernFix load nearly every block model before the title screen.
 */
public final class LazyCullingShapesPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");
    /** Debug only: compare every state's shapes with MoreCulling's own at the title screen. */
    static final boolean CHECK = Boolean.getBoolean("magicvrmemory.lazyCullingShapesCheck");
    private static final Direction[] DIRECTIONS = Direction.values();
    /** One more than a real array, so a length test tells them apart. Every index a caller uses still works. */
    public static final int PENDING_LENGTH = DIRECTIONS.length + 1;
    private static final VoxelShape[] EMPTY = filled(DIRECTIONS.length, Shapes.empty());
    private static final VoxelShape[] FULL = filled(DIRECTIONS.length, Shapes.block());
    private static final AtomicBoolean FAILURE_LOGGED = new AtomicBoolean();

    private static volatile VarHandle field;
    private static volatile VoxelShape[] pending = filled(PENDING_LENGTH, Shapes.empty());
    /** MoreCulling visits every state in the same order, so seeing this one again means a new resource load. */
    private static BlockBehaviour.BlockStateBase firstState;
    private static volatile boolean off;

    private LazyCullingShapesPatch() {
    }

    /** HEAD of MoreCulling's initShapeCache. False leaves the work to MoreCulling. */
    public static boolean defer(BlockBehaviour.BlockStateBase state, MethodHandles.Lookup lookup) {
        if (off) {
            return false;
        }
        try {
            VarHandle handle = field;
            if (handle == null) {
                handle = lookup.findVarHandle(BlockBehaviour.BlockStateBase.class,
                        "moreculling$cullingShapesByFace", VoxelShape[].class);
                field = handle;
                LOG.info("lazyCullingShapes: working out MoreCulling face shapes on first use");
            }
            VoxelShape[] marker = pending;
            if (firstState == null) {
                firstState = state;
            } else if (firstState == state) {
                // A new resource load. A new marker stops a thread still on the old models from storing its result.
                marker = filled(PENDING_LENGTH, Shapes.empty());
                pending = marker;
            }
            handle.setVolatile(state, marker);
            return true;
        } catch (Throwable t) {
            off = true;
            LOG.warn("lazyCullingShapes: off: {}", t.toString());
            return false;
        }
    }

    /** Any thread. Threads that race do the same work, and one result is stored. */
    public static VoxelShape[] resolve(BlockBehaviour.BlockStateBase state, VoxelShape[] marker) {
        VoxelShape[] faces;
        try {
            faces = compute((BlockState) state);
            if (Switches.current().isOn(Switches.BLOCK_STATE_SHAPES)) {
                faces = BlockStateShapesPatch.share(faces);
            }
        } catch (RuntimeException | LinkageError e) {
            // Empty shapes cull nothing, so the block still draws correctly.
            faces = EMPTY;
            if (FAILURE_LOGGED.compareAndSet(false, true)) {
                LOG.warn("lazyCullingShapes: no culling shapes for {}, further failures not logged", state, e);
            }
        }
        field.compareAndSet(state, marker, faces);
        return faces;
    }

    /** MoreCulling 1.0.11's initShapeCache, writing to a local array. */
    private static VoxelShape[] compute(BlockState state) {
        VoxelShape shape = null;
        if (!state.canOcclude() && MoreCulling.blockRenderManager != null) {
            Object model = MoreCulling.blockRenderManager.getBlockModel(state);
            if (model != null) {
                shape = ((BakedOpacity) model).moreculling$getCullingShape(state);
            }
        }
        if (shape == null) {
            shape = state.getOcclusionShape(EmptyBlockGetter.INSTANCE, BlockPos.ZERO);
        }
        if (shape == null || shape.isEmpty()) {
            return EMPTY;
        }
        VoxelShape[] faces;
        if (Block.isShapeFullBlock(shape)) {
            faces = FULL;
        } else {
            faces = new VoxelShape[DIRECTIONS.length];
            for (Direction direction : DIRECTIONS) {
                faces[direction.ordinal()] = shape.getFaceShape(direction);
            }
        }
        if (state.canOcclude()) {
            for (Direction direction : DIRECTIONS) {
                int face = direction.ordinal();
                if (!faces[face].isEmpty() && state.getFaceOcclusionShape(
                        EmptyBlockGetter.INSTANCE, BlockPos.ZERO, direction).isEmpty()) {
                    if (faces == FULL) {
                        faces = FULL.clone();
                    }
                    faces[face] = Shapes.empty();
                }
            }
        }
        return faces;
    }

    /** At the title screen. Leaves MoreCulling's own shapes in place, so it is for a test launch only. */
    static void check() {
        if (field == null) {
            LOG.error("lazyCullingShapes check: the patch never ran");
            return;
        }
        int states = 0;
        int different = 0;
        for (BlockState state : Block.BLOCK_STATE_REGISTRY) {
            StateCullingShapeCache cache = (StateCullingShapeCache) state;
            VoxelShape[] lazy = new VoxelShape[DIRECTIONS.length];
            for (Direction direction : DIRECTIONS) {
                lazy[direction.ordinal()] = cache.moreculling$getFaceCullingShape(direction);
            }
            off = true;
            cache.moreculling$initShapeCache();
            off = false;
            states++;
            for (Direction direction : DIRECTIONS) {
                VoxelShape original = cache.moreculling$getFaceCullingShape(direction);
                if (!same(lazy[direction.ordinal()], original)) {
                    if (different++ < 20) {
                        LOG.error("lazyCullingShapes check: {} {} differs: {} instead of {}",
                                state, direction, lazy[direction.ordinal()], original);
                    }
                }
            }
        }
        LOG.info("lazyCullingShapes check: {} states, {} faces differ, a failure was logged: {}",
                states, different, FAILURE_LOGGED.get());
    }

    private static boolean same(VoxelShape a, VoxelShape b) {
        if (a == b) {
            return true;
        }
        // Callers compare with these two by identity.
        if (a == Shapes.empty() || b == Shapes.empty() || a == Shapes.block() || b == Shapes.block()) {
            return false;
        }
        return !Shapes.joinIsNotEmpty(a, b, BooleanOp.NOT_SAME);
    }

    private static VoxelShape[] filled(int length, VoxelShape shape) {
        VoxelShape[] shapes = new VoxelShape[length];
        Arrays.fill(shapes, shape);
        return shapes;
    }
}
