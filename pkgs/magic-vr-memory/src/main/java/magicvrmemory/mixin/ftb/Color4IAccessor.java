package magicvrmemory.mixin.ftb;

import dev.ftb.mods.ftblibrary.icon.Color4I;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.gen.Invoker;

@Mixin(value = Color4I.class, remap = false)
public interface Color4IAccessor {
    @Invoker("<init>")
    static Color4I magicvrmemory$create(int red, int green, int blue, int alpha) {
        throw new AssertionError();
    }
}
