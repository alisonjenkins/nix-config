package magicvrmemory.owo;

import io.wispforest.owo.ext.OwoItem;
import net.minecraft.core.component.DataComponentMap;
import net.minecraft.core.component.DataComponentPatch;
import net.minecraft.world.level.ItemLike;

/** Knows which items compute extra components through owo-lib. */
public final class OwoItems {
    private static final ClassValue<Boolean> PLAIN = new ClassValue<>() {
        @Override
        protected Boolean computeValue(Class<?> type) {
            return derivesNothing(type);
        }
    };

    private OwoItems() {
    }

    /** True when owo-lib's component wrapper would never do anything for this item. */
    public static boolean plain(ItemLike item) {
        return PLAIN.get(item.asItem().getClass());
    }

    /** False when unsure, so that the item keeps its wrapper. */
    public static boolean derivesNothing(Class<?> itemClass) {
        try {
            return itemClass.getMethod("deriveStackComponents", DataComponentMap.class,
                    DataComponentPatch.Builder.class).getDeclaringClass() == OwoItem.class;
        } catch (NoSuchMethodException | LinkageError e) {
            return false;
        } catch (RuntimeException e) {
            // getMethod loads every class the item's methods name; NeoForge throws this for client classes on a server.
            return false;
        }
    }
}
