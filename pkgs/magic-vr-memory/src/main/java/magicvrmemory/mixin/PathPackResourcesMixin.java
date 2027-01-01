package magicvrmemory.mixin;

import java.nio.file.Path;
import magicvrmemory.patch.LazyResourcePaths;
import net.minecraft.server.packs.PackResources;
import net.minecraft.server.packs.PathPackResources;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.ModifyVariable;

@Mixin(PathPackResources.class)
public abstract class PathPackResourcesMixin {
    @ModifyVariable(method = "listPath", at = @At("HEAD"), argsOnly = true, require = 0)
    private static PackResources.ResourceOutput magicvrmemory$lazyPaths(
            PackResources.ResourceOutput output, String namespace, Path namespacePath) {
        return LazyResourcePaths.wrap(output, namespacePath);
    }
}
