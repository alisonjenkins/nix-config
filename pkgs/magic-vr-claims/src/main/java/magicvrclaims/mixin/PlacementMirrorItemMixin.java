package magicvrclaims.mixin;

import com.llamalad7.mixinextras.injector.wrapoperation.Operation;
import com.llamalad7.mixinextras.injector.wrapoperation.WrapOperation;
import com.thaumaturgictinkerer.kami.PlacementMirrorItem;
import magicvrclaims.claim.Claims;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.entity.player.Player;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;

/**
 * FTB Chunks sees one placement with many blocks and checks only the first. The mirror asks this for each block
 * before it uses up any material, so a protected spot is skipped and costs nothing.
 * It asks only about the spot itself, so the far half of a bed can still cross the edge of a claim.
 */
@Mixin(PlacementMirrorItem.class)
abstract class PlacementMirrorItemMixin {
    @WrapOperation(method = "useOn", at = @At(value = "INVOKE", target =
            "Lnet/minecraft/server/level/ServerLevel;mayInteract(Lnet/minecraft/world/entity/player/Player;"
                    + "Lnet/minecraft/core/BlockPos;)Z"))
    private boolean magicvrclaims$mayInteract(ServerLevel level, Player player, BlockPos pos, Operation<Boolean> original) {
        return original.call(level, player, pos) && Claims.mayEdit(player, pos);
    }
}
