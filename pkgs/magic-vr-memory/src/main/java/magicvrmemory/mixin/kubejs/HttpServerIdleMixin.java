package magicvrmemory.mixin.kubejs;

import dev.latvian.apps.tinyserver.HTTPServer;
import dev.latvian.mods.kubejs.web.KJSHTTPRequest;
import dev.latvian.mods.kubejs.web.KJSHTTPServer;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.LockSupport;
import java.util.function.Supplier;
import org.spongepowered.asm.mixin.Mixin;

/**
 * KubeJS polls its local web page's socket without a pause, which keeps one CPU core busy. The loop is
 * in HTTPServer, a plain library that mixins cannot change, but it calls isRunning before every check.
 */
@Mixin(value = KJSHTTPServer.class, remap = false)
abstract class HttpServerIdleMixin extends HTTPServer<KJSHTTPRequest> {
    /** The longest a new connection can wait. */
    private static final long IDLE_WAIT_NANOS = TimeUnit.MILLISECONDS.toNanos(10);

    private HttpServerIdleMixin(Supplier<KJSHTTPRequest> requestFactory) {
        super(requestFactory);
    }

    @Override
    public boolean isRunning() {
        if (super.isRunning()) {
            LockSupport.parkNanos(IDLE_WAIT_NANOS);
        }
        return super.isRunning();
    }
}
