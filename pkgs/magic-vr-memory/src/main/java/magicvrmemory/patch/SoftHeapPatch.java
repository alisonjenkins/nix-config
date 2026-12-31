package magicvrmemory.patch;

import java.util.OptionalLong;
import java.util.function.Supplier;
import magicvrmemory.core.SoftHeap;
import magicvrmemory.core.Switches;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/** Called when the game starts, and when the singleplayer server starts and stops. A failure is logged and the game continues. */
public final class SoftHeapPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");

    private SoftHeapPatch() {
    }

    /** Before the title screen, so loading the game gains from it too. */
    public static void onGameStart() {
        if (Switches.current().isOn(Switches.SOFT_HEAP_BY_RAM)) {
            change(Switches.SOFT_HEAP_BY_RAM, "raised for this PC's RAM", () -> SoftHeap.fitToRam(SoftHeap.ramBytes()));
        }
    }

    public static void onServerStart() {
        change(Switches.SOFT_HEAP, "raised for singleplayer", SoftHeap::raise);
    }

    public static void onServerStop() {
        change(Switches.SOFT_HEAP, "put back", SoftHeap::restore);
    }

    private static void change(String patch, String what, Supplier<OptionalLong> body) {
        try {
            body.get().ifPresent(bytes ->
                    LOG.info("{}: soft heap limit {}, now {} MiB", patch, what, bytes >> 20));
        } catch (Throwable t) {
            LOG.warn("{}: soft heap limit not {}: {}", patch, what, t.toString());
        }
    }
}
