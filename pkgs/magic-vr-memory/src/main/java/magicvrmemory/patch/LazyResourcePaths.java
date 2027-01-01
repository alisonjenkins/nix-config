package magicvrmemory.patch;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.atomic.AtomicBoolean;
import net.minecraft.server.packs.PackResources;
import net.minecraft.server.packs.resources.IoSupplier;
import org.apache.logging.log4j.LogManager;

/** Replaces the per-file Path held by each listed resource with its pack folder plus the location's path string. */
public final class LazyResourcePaths {
    private static final AtomicBoolean LOGGED = new AtomicBoolean();

    private LazyResourcePaths() {
    }

    /** Valid only for listings where the location path is the file path relative to namespacePath. */
    public static PackResources.ResourceOutput wrap(PackResources.ResourceOutput output, Path namespacePath) {
        if (LOGGED.compareAndSet(false, true)) {
            LogManager.getLogger("magicvrmemory").info("magicvrmemory: lazyResourcePaths active");
        }
        return (location, ignored) -> output.accept(location, new PackFile(namespacePath, location.getPath()));
    }

    /** base is shared by one listing; relative is the string the ResourceLocation already holds. */
    record PackFile(Path base, String relative) implements IoSupplier<InputStream> {
        @Override
        public InputStream get() throws IOException {
            return Files.newInputStream(base.resolve(relative));
        }
    }
}
