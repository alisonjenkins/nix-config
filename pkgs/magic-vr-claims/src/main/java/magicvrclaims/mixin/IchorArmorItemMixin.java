package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.kami.IchorArmorItem;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.level.block.state.BlockState;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/** Only the grass the awakened boots grow is refused; speed and the other effects stay. */
@Mixin(IchorArmorItem.class)
abstract class IchorArmorItemMixin {
    @WrapOperation(method = "tick", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;setBlockAndUpdate(Lnet/minecraft/core/BlockPos;"
                    + "Lnet/minecraft/world/level/block/state/BlockState;)Z"))
    private static boolean magicvrclaims$growGrass(ServerLevel level, BlockPos pos, BlockState state,
            Operation<Boolean> original, Player player, ServerLevel sameLevel) {
        return Claims.mayEdit(player, pos) && original.call(level, pos, state);
    }
}
