package magicvrmemory.mixin;

import it.unimi.dsi.fastutil.objects.Object2ByteLinkedOpenHashMap;
import magicvrmemory.patch.FaceKeyProbe;
import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.world.level.BlockGetter;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.material.FlowingFluid;
import net.minecraft.world.phys.shapes.Shapes;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Overwrite;
import org.spongepowered.asm.mixin.Shadow;

/** Flowing water and lava check the wall to each neighbour, and nearly always find the answer cached. */
@Mixin(FlowingFluid.class)
abstract class FlowingFluidMixin {
    @Shadow
    @Final
    private static ThreadLocal<Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey>> OCCLUSION_CACHE;

    /**
     * @author magic-vr-memory
     * @reason create the cache key only when the answer is not cached yet
     */
    @Overwrite
    private boolean canPassThroughWall(Direction direction, BlockGetter level, BlockPos pos, BlockState state,
            BlockPos sidePos, BlockState sideState) {
        Object2ByteLinkedOpenHashMap<Block.BlockStatePairKey> cache = null;
        if (!state.getBlock().hasDynamicShape() && !sideState.getBlock().hasDynamicShape()) {
            cache = OCCLUSION_CACHE.get();
            byte cached = FaceKeyProbe.getAndMoveToFirst(cache, state, sideState, direction);
            if (cached != 127) {
                return cached != 0;
            }
        }
        VoxelShape shape = state.getCollisionShape(level, pos);
        VoxelShape sideShape = sideState.getCollisionShape(level, sidePos);
        boolean passes = !Shapes.mergedFaceOccludes(shape, sideShape, direction);
        if (cache != null) {
            if (cache.size() == 200) {
                cache.removeLastByte();
            }
            cache.putAndMoveToFirst(new Block.BlockStatePairKey(state, sideState, direction),
                    (byte) (passes ? 1 : 0));
        }
        return passes;
    }
}
