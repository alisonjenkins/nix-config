package magicvrclaims.mixin;

import com.thaumaturgictinkerer.mobilizer.MobilizerBlockEntity;
import java.util.List;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.Entity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

/**
 * Asked before anything is picked up, so a refused Mobilizer turns round as it does at a wall.
 * The block it carries is straight above it, so always in the same claim.
 */
@Mixin(MobilizerBlockEntity.class)
abstract class MobilizerBlockEntityMixin {
    @Inject(method = "canMove", at = @At("HEAD"), cancellable = true)
    private void magicvrclaims$checkNext(ServerLevel level, BlockPos next, boolean carry, List<Entity> riders,
            CallbackInfoReturnable<Boolean> cir) {
        BlockPos here = ((MobilizerBlockEntity) (Object) this).getBlockPos();
        if (!Claims.mayAffect(level, here, next)) {
            cir.setReturnValue(false);
        }
    }
}
