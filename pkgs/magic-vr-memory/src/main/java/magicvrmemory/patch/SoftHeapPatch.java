package magicvrmemory.patch;

import java.util.OptionalLong;
import java.util.function.Supplier;
import magicvrmemory.core.SoftHeap;
import magicvrmemory.core.Switches;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/** Called when the singleplayer server starts and stops. A failure is logged and the game continues. */
public final class SoftHeapPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");

    private SoftHeapPatch() {
    }

    public static void onServerStart() {
        change("raised for singleplayer", SoftHeap::raise);
    }

    public static void onServerStop() {
        change("put back", SoftHeap::restore);
    }

    private static void change(String what, Supplier<OptionalLong> body) {
        try {
            body.get().ifPresent(bytes ->
                    LOG.info("{}: soft heap limit {}, now {} MiB", Switches.SOFT_HEAP, what, bytes >> 20));
        } catch (Throwable t) {
            LOG.warn("{}: soft heap limit not {}: {}", Switches.SOFT_HEAP, what, t.toString());
        }
    }
}
