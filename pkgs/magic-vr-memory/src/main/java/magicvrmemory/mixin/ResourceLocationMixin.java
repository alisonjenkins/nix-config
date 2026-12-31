package magicvrmemory.mixin;

import magicvrmemory.core.PathChars;
import net.minecraft.resources.ResourceLocation;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/**
 * Other mods hook validPathChar to allow more characters, and each hook creates an object per character.
 * They never forbid one, so only a character that plain Minecraft forbids has to reach them.
 */
@Mixin(ResourceLocation.class)
abstract class ResourceLocationMixin {
    @Redirect(method = "isValidPath", at = @At(value = "INVOKE",
            target = "Lnet/minecraft/resources/ResourceLocation;validPathChar(C)Z"), require = 0)
    private static boolean magicvrmemory$askHooksLast(char c) {
        return PathChars.vanillaAllows(c) || ResourceLocation.validPathChar(c);
    }
}
