package magicvrmemory.patch;

import magicvrmemory.core.Switches;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/** Runs the once-only work when the title screen is first reached. Each patch is isolated: a failure is logged. */
public final class StartupPatches {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");
    private static boolean done;

    private StartupPatches() {
    }

    public static synchronized void onTitleScreen() {
        if (done) {
            return;
        }
        done = true;
        Switches switches = Switches.current();
        if (switches.isOn(Switches.MIXIN_TREES)) {
            guarded(Switches.MIXIN_TREES, () -> MixinTreesPatch.run());
        }
        if (switches.isOn(Switches.SCAN_DATA)) {
            guarded(Switches.SCAN_DATA, () -> ScanDataPatch.run());
        }
        if (switches.isOn(Switches.SPRITE_MIPS)) {
            guarded(Switches.SPRITE_MIPS, () -> SpriteMipsPatch.logSummary());
        }
        if (switches.isOn(Switches.LAZY_CULLING_SHAPES) && LazyCullingShapesPatch.CHECK) {
            guarded(Switches.LAZY_CULLING_SHAPES, () -> LazyCullingShapesPatch.check());
        }
        if (switches.isOn(Switches.AMALGAM_MODELS)) {
            guarded(Switches.AMALGAM_MODELS, () -> AmalgamModelsPatch.check());
        }
        if (LazyBackpackShapesPatch.CHECK) {
            guarded(Switches.LAZY_BACKPACK_SHAPES, () -> LazyBackpackShapesPatch.check());
        }
    }

    private interface Body {
        void run() throws Throwable;
    }

    private static void guarded(String patch, Body body) {
        try {
            body.run();
        } catch (Throwable t) {
            LOG.error("{}: failed, game continues unpatched for this part: {}", patch, t.toString(), t);
        }
    }
}
