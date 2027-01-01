package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.spell.SmeltEffect;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.player.Player;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** The focus asks this before it changes the block or drops anything. */
@Mixin(SmeltEffect.class)
abstract class SmeltEffectMixin {
    @WrapOperation(method = "smelt", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;mayInteract(Lnet/minecraft/world/entity/player/Player;"
                    + "Lnet/minecraft/core/BlockPos;)Z"))
    private boolean magicvrclaims$mayInteract(ServerLevel level, Player caster, BlockPos pos, Operation<Boolean> original) {
        return original.call(level, caster, pos) && Claims.mayEdit(caster, pos);
    }
}
