package magicvrclaims.mixin;

import com.thaumaturgictinkerer.transvector.DislocatorBlockEntity;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.block.state.properties.BlockStateProperties;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/** Checks both ends at every swap, so a link made before the claim is covered too. */
@Mixin(DislocatorBlockEntity.class)
abstract class DislocatorBlockEntityMixin {
    @Inject(method = "pulse", at = @At("HEAD"), cancellable = true)
    private void magicvrclaims$checkBothEnds(CallbackInfo ci) {
        DislocatorBlockEntity self = (DislocatorBlockEntity) (Object) this;
        BlockPos end = self.target();
        if (end == null || !(self.getLevel() instanceof ServerLevel level)) {
            return;
        }
        BlockPos here = self.getBlockPos();
        BlockPos front = here.relative(self.getBlockState().getValue(BlockStateProperties.FACING));
        if (!Claims.mayAffect(level, here, front) || !Claims.mayAffect(level, here, end)) {
            ci.cancel();
        }
    }
}
