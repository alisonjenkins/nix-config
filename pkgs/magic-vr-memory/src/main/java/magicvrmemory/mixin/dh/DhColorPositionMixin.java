package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.common.wrappers.block.ClientBlockStateColorCache_neoforge;
import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPos;
import com.seibel.distanthorizons.core.pos.blockPos.DhBlockPosMutable;
import magicvrmemory.dh.TintPositions;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/** Distant Horizons copies the block position for every tint it looks up. */
@Mixin(value = ClientBlockStateColorCache_neoforge.class, remap = false)
abstract class DhColorPositionMixin {
    @Redirect(method = "getColor", at = @At(value = "NEW",
            target = "(Lcom/seibel/distanthorizons/core/pos/blockPos/DhBlockPos;)"
                    + "Lcom/seibel/distanthorizons/core/pos/blockPos/DhBlockPosMutable;"), require = 0)
    private DhBlockPosMutable magicvrmemory$reuse(DhBlockPos position) {
        return TintPositions.forLookup(position);
    }
}
