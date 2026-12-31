package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.common.wrappers.block.AbstractDhTintGetter_neoforge;
import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPosMutable;
import magicvrmemory.dh.TintPositions;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/** Distant Horizons converts the block position for every tint Minecraft asks it for. */
@Mixin(value = AbstractDhTintGetter_neoforge.class, remap = false)
abstract class DhTintPositionMixin {
    @Redirect(method = "getBlockTint", at = @At(value = "NEW",
            target = "(III)Lcom/seibel/distanthorizons/core/pos/blockPos/DhBlockPosMutable;"), require = 0)
    private DhBlockPosMutable magicvrmemory$reuse(int x, int y, int z) {
        return TintPositions.forGetter(x, y, z);
    }
}
