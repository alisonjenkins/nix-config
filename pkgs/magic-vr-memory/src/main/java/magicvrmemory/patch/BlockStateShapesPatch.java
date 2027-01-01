package magicvrmemory.patch;

import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.util.concurrent.atomic.AtomicInteger;
import magicvrmemory.core.ShapePool;
import magicvrmemory.mixin.SliceShapeAccessor;
import magicvrmemory.mixin.VoxelShapeAccessor;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/** Shares equal per block state face shapes that MoreCulling builds one by one. */
public final class BlockStateShapesPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");
    /** A summary line roughly every this many states, a handful per reload of the pack's 806k states. */
    private static final int LOG_EVERY = 1 << 18;
    private static final ShapePool POOL = new ShapePool(
            shape -> ((VoxelShapeAccessor) (Object) shape).magicvrmemory$shape(),
            slice -> ((SliceShapeAccessor) (Object) slice).magicvrmemory$delegate());
    private static final AtomicInteger CULLING_CALLS = new AtomicInteger();

    private static volatile VarHandle cullingField;
    private static volatile boolean cullingOff;

    private BlockStateShapesPatch() {
    }

    /** TAIL of MoreCulling's initShapeCache. The lookup must be the one of BlockStateBase. */
    public static void afterCullingShapes(BlockBehaviour.BlockStateBase state, MethodHandles.Lookup lookup) {
        if (cullingOff) {
            return;
        }
        try {
            VarHandle field = cullingField;
            if (field == null) {
                field = lookup.findVarHandle(BlockBehaviour.BlockStateBase.class,
                        "moreculling$cullingShapesByFace", VoxelShape[].class);
                cullingField = field;
                LOG.info("blockStateShapes: sharing MoreCulling face shapes");
            }
            VoxelShape[] faces = (VoxelShape[]) field.get(state);
            if (faces != null && faces.length != LazyCullingShapesPatch.PENDING_LENGTH) {
                VoxelShape[] shared = POOL.faces(faces);
                if (shared != faces) {
                    field.set(state, shared);
                }
            }
            if (CULLING_CALLS.incrementAndGet() % LOG_EVERY == 0) {
                logSummary();
            }
        } catch (Throwable t) {
            cullingOff = true;
            LOG.warn("blockStateShapes: MoreCulling face sharing off: {}", t.toString());
        }
    }

    static VoxelShape[] share(VoxelShape[] faces) {
        return POOL.faces(faces);
    }

    public static void logSummary() {
        LOG.info("blockStateShapes: {}", POOL.summary());
    }
}
