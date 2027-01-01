package magicvrmemory.mixin;

import ca.fxco.moreculling.api.blockstate.MoreStateCulling;
import ca.fxco.moreculling.api.blockstate.StateCullingShapeCache;
import ca.fxco.moreculling.utils.CullingUtils;
import it.unimi.dsi.fastutil.objects.Object2ByteLinkedOpenHashMap;
import magicvrmemory.patch.FaceKeyProbe;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.world.level.BlockGetter;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.shapes.BooleanOp;
import net.minecraft.world.phys.shapes.Shapes;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Overwrite;

/** MoreCulling checks every block face of a chunk that is being built, and nearly always finds it cached. */
@Mixin(value = CullingUtils.class, remap = false)
abstract class CullingUtilsMixin {
    /**
     * @author magic-vr-memory
     * @reason create the cache key only when the answer is not cached yet
     */
    @Overwrite
    private static boolean shouldDrawFace(BlockGetter level, BlockState state, BlockState sideState, BlockPos pos,
            BlockPos sidePos, Direction direction) {
        if (((MoreStateCulling) sideState).moreculling$cantCullAgainst(direction)) {
            return true;
        }
        Direction opposite = direction.getOpposite();
        VoxelShape sideShape = ((StateCullingShapeCache) sideState).moreculling$getFaceCullingShape(opposite);
        if (sideShape == Shapes.empty() || sideShape.isEmpty()) {
            return true;
        }
        VoxelShape shape = ((StateCullingShapeCache) state).moreculling$getFaceCullingShape(direction);
        if (shape == Shapes.empty() || shape.isEmpty()) {
            return true;
        }
        Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> cache = BlockOcclusionCacheAccessor.magicvrmemory$get().get();
        byte cached = FaceKeyProbe.getAndMoveToFirst(cache, state, sideState, direction);
        if (cached != 127) {
            return cached != 0;
        }
        boolean draws = Shapes.joinIsNotEmpty(shape, sideShape, BooleanOp.ONLY_FIRST);
        if (cache.size() == 2048) {
            cache.removeLastByte();
        }
        cache.putAndMoveToFirst(new Block.BlockStatePairKey(state, sideState, direction), (byte) (draws ? 1 : 0));
        return draws;
    }
}
