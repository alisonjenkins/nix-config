package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.llamalad7.mixinextras.sugar.Local;
import com.thaumaturgictinkerer.block.ImbuedFireBlock;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.sounds.SoundEvent;
import net.minecraft.sounds.SoundSource;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.level.block.state.BlockState;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** Fire spreads and converts blocks with the rights of the claim it burns in. Nothing records who lit it. */
@Mixin(ImbuedFireBlock.class)
abstract class ImbuedFireBlockMixin {
    @WrapOperation(method = "tick", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;setBlockAndUpdate(Lnet/minecraft/core/BlockPos;"
                    + "Lnet/minecraft/world/level/block/state/BlockState;)Z"))
    private boolean magicvrclaims$changeBlock(ServerLevel level, BlockPos target, BlockState state,
            Operation<Boolean> original, @Local(argsOnly = true) BlockPos fire) {
        return Claims.mayAffect(level, fire, target) && original.call(level, target, state);
    }

    @WrapOperation(method = "tick", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;playSound(Lnet/minecraft/world/entity/player/Player;"
                    + "Lnet/minecraft/core/BlockPos;Lnet/minecraft/sounds/SoundEvent;Lnet/minecraft/sounds/SoundSource;FF)V"))
    private void magicvrclaims$convertSound(ServerLevel level, Player except, BlockPos target, SoundEvent sound,
            SoundSource source, float volume, float pitch, Operation<Void> original,
            @Local(argsOnly = true) BlockPos fire) {
        if (Claims.mayAffect(level, fire, target)) {
            original.call(level, except, target, sound, source, volume, pitch);
        }
    }
}
