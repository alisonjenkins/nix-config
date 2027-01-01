package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.spell.DislocateEffect;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.player.Player;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** The focus asks this before it pays vis, moves a block or changes what is held, so a refusal changes nothing. */
@Mixin(DislocateEffect.class)
abstract class DislocateEffectMixin {
    @WrapOperation(method = {"lift", "place"}, at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;mayInteract(Lnet/minecraft/world/entity/player/Player;"
                    + "Lnet/minecraft/core/BlockPos;)Z"))
    private boolean magicvrclaims$mayInteract(ServerLevel level, Player caster, BlockPos pos, Operation<Boolean> original) {
        return original.call(level, caster, pos) && Claims.mayEdit(caster, pos);
    }
}
