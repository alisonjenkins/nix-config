package magicvrmemory.patch;

import com.mojang.blaze3d.platform.NativeImage;
import java.lang.reflect.Field;
import java.util.List;
import magicvrmemory.core.Names;
import magicvrmemory.core.SpriteMipPlan;
import magicvrmemory.core.Switches;
import net.minecraft.client.renderer.texture.SpriteContents;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Drops mip levels 1+ of static sprites after each atlas upload (design A in agents/sprites/NOTES.md).
 * Totals accumulate across atlases and reloads; one info line is logged at title screen.
 */
public final class SpriteMipsPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");

    private static Field animatedField;
    private static boolean animatedFieldFailed;
    private static boolean animatedReadWarned;

    private static long sprites;
    private static long levelsClosed;
    private static long bytesFreed;
    private static long failures;

    private SpriteMipsPatch() {
    }

    /** Called from the TAIL of TextureAtlas.upload. */
    public static synchronized void afterUpload(List<SpriteContents> spriteList) {
        if (!Switches.current().isOn(Switches.SPRITE_MIPS)) {
            return;
        }
        for (SpriteContents contents : spriteList) {
            try {
                shrink(contents);
            } catch (RuntimeException | LinkageError e) {
                failures++;
                if (failures <= 3) {
                    LOG.warn("spriteMips: left one sprite whole after error: {}", e.toString());
                }
            }
        }
    }

    /** Called once from the title screen hook. */
    public static synchronized void logSummary() {
        LOG.info("spriteMips: closed {} mip levels of {} static sprites, freed {} bytes of pixels "
                + "(exact: width*height*components per level; level 0 kept; {} sprites left whole after errors)",
                levelsClosed, sprites, bytesFreed, failures);
    }

    private static void shrink(SpriteContents contents) {
        NativeImage[] levels = contents.byMipLevel;
        boolean plain = contents.getClass() == SpriteContents.class;
        List<Integer> toClose = SpriteMipPlan.levelsToClose(plain, isAnimated(contents), levels);
        if (toClose.isEmpty()) {
            return;
        }
        NativeImage base = levels[0];
        int components = base.format().components();
        long bytes = 0;
        for (int index : toClose) {
            NativeImage level = levels[index];
            bytes += SpriteMipPlan.bytesOf(level.getWidth(), level.getHeight(), components);
        }
        contents.byMipLevel = new NativeImage[] {base};
        for (int index : toClose) {
            levels[index].close();
        }
        sprites++;
        levelsClosed += toClose.size();
        bytesFreed += bytes;
    }

    /** Unknown state counts as animated, so the sprite is left alone. */
    private static boolean isAnimated(SpriteContents contents) {
        if (animatedField == null && !animatedFieldFailed) {
            try {
                Field f = SpriteContents.class.getDeclaredField(Names.SPRITE_CONTENTS_ANIMATED_FIELD);
                f.setAccessible(true);
                animatedField = f;
            } catch (ReflectiveOperationException | RuntimeException e) {
                animatedFieldFailed = true;
                LOG.warn("spriteMips: cannot read animatedTexture, leaving all sprites whole: {}", e.toString());
            }
        }
        if (animatedField == null) {
            return true;
        }
        try {
            return animatedField.get(contents) != null;
        } catch (IllegalAccessException e) {
            if (!animatedReadWarned) {
                animatedReadWarned = true;
                LOG.warn("spriteMips: animatedTexture read denied, leaving sprites whole: {}", e.toString());
            }
            return true;
        }
    }
}
