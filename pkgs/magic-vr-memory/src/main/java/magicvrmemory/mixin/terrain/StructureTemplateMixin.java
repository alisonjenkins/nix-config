package magicvrmemory.mixin.terrain;

import magicvrmemory.terrain.TemplatePositions;
import net.minecraft.core.BlockPos;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/** Loaded templates keep one position per block, so equal ones are shared. */
@Mixin(targets = "net.minecraft.world.level.levelgen.structure.templatesystem.StructureTemplate", remap = false)
abstract class StructureTemplateMixin {
    @Redirect(method = "loadPalette", remap = false, require = 0,
            at = @At(value = "NEW", target = "(III)Lnet/minecraft/core/BlockPos;", remap = false))
    private BlockPos magicvrmemory$sharePosition(int x, int y, int z) {
        return TemplatePositions.at(x, y, z);
    }
}
