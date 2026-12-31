package magicvrmemory.mixin.ftb;

import dev.ftb.mods.ftblibrary.icon.Color4I;
import magicvrmemory.ftb.ColorCache;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/**
 * The map creates several colours per block it draws, mostly the same few. A Color4I never changes, and FTB Library
 * already shares its shades of black and white, so a repeated colour can be the same object.
 */
@Mixin(value = Color4I.class, remap = false)
abstract class Color4IMixin {
    @Redirect(method = "rgba(IIII)Ldev/ftb/mods/ftblibrary/icon/Color4I;", at = @At(value = "NEW",
            target = "(IIII)Ldev/ftb/mods/ftblibrary/icon/Color4I;"), require = 0)
    private static Color4I magicvrmemory$reuse(int red, int green, int blue, int alpha) {
        ColorCache<Color4I> colors = ColorCache.ofThisThread();
        int packed = ColorCache.pack(red, green, blue, alpha);
        Color4I known = colors.get(packed);
        return known != null ? known : colors.put(packed, Color4IAccessor.magicvrmemory$create(red, green, blue, alpha));
    }
}
