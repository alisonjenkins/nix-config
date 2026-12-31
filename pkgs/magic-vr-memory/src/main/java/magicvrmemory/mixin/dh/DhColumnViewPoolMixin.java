package magicvrmemory.mixin.dh;

import com.seibel.distanthorizons.core.dataObjects.render.columnViews.ColumnRenderView;
import java.util.concurrent.ConcurrentLinkedQueue;
import magicvrmemory.dh.ViewRing;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;

/** Distant Horizons reuses its column views, but the shared queue it keeps them in creates a node per return. */
@Mixin(value = ColumnRenderView.class, remap = false)
abstract class DhColumnViewPoolMixin {
    @Redirect(method = "getPooled(Lit/unimi/dsi/fastutil/longs/LongArrayList;Lit/unimi/dsi/fastutil/longs/LongArrayList;IIII)"
            + "Lcom/seibel/distanthorizons/core/dataObjects/render/columnViews/ColumnRenderView;",
            at = @At(value = "INVOKE", target = "Ljava/util/concurrent/ConcurrentLinkedQueue;poll()Ljava/lang/Object;"),
            require = 0)
    private static Object magicvrmemory$take(ConcurrentLinkedQueue<?> shared) {
        return ViewRing.take(shared);
    }

    @Redirect(method = "close", at = @At(value = "INVOKE",
            target = "Ljava/util/concurrent/ConcurrentLinkedQueue;add(Ljava/lang/Object;)Z"), require = 0)
    private boolean magicvrmemory$give(ConcurrentLinkedQueue<Object> shared, Object view) {
        return ViewRing.give(shared, view);
    }
}
