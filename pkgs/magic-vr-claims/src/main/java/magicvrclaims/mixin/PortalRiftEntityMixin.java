package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.kami.PortalRiftEntity;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.block.state.BlockState;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** A rift eats blocks with the rights of the claim it stands in. Nothing records who opened it. */
@Mixin(PortalRiftEntity.class)
abstract class PortalRiftEntityMixin {
    @WrapOperation(method = "eat", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;levelEvent(ILnet/minecraft/core/BlockPos;I)V"))
    private void magicvrclaims$breakEffect(ServerLevel level, int event, BlockPos target, int data,
            Operation<Void> original) {
        if (magicvrclaims$mayEat(level, target)) {
            original.call(level, event, target, data);
        }
    }

    @WrapOperation(method = "eat", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;setBlockAndUpdate(Lnet/minecraft/core/BlockPos;"
                    + "Lnet/minecraft/world/level/block/state/BlockState;)Z"))
    private boolean magicvrclaims$eatBlock(ServerLevel level, BlockPos target, BlockState state,
            Operation<Boolean> original) {
        return magicvrclaims$mayEat(level, target) && original.call(level, target, state);
    }

    private boolean magicvrclaims$mayEat(ServerLevel level, BlockPos target) {
        return Claims.mayAffect(level, ((PortalRiftEntity) (Object) this).blockPosition(), target);
    }
}
