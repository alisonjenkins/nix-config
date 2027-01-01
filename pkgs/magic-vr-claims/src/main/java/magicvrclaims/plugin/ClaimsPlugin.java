package magicvrclaims.plugin;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import net.neoforged.fml.loading.LoadingModList;
import net.neoforged.fml.loading.moddiscovery.ModFileInfo;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.tree.ClassNode;
import org.spongepowered.asm.mixin.extensibility.IMixinConfigPlugin;
import org.spongepowered.asm.mixin.extensibility.IMixinInfo;

/** Applies a mixin only when its mod and FTB Chunks are there and the target still looks as expected. */
public abstract class ClaimsPlugin implements IMixinConfigPlugin {
    private static final Logger LOG = LogManager.getLogger("magicvrclaims");
    private static final String CHUNKS = "ftbchunks";

    private final String modId;
    private final Map<String, List<TargetShape.Call>> expected;
    private final AtomicBoolean warnedMissing = new AtomicBoolean();

    /** {@code expected} holds the shape of every mixin in this plugin's config, by the mixin's simple name. */
    protected ClaimsPlugin(String modId, Map<String, List<TargetShape.Call>> expected) {
        this.modId = modId;
        this.expected = expected;
    }

    @Override
    public boolean shouldApplyMixin(String targetClassName, String mixinClassName) {
        String mixin = mixinClassName.substring(mixinClassName.lastIndexOf('.') + 1);
        try {
            ModFileInfo mod = LoadingModList.get().getModFileById(modId);
            if (mod == null || LoadingModList.get().getModFileById(CHUNKS) == null) {
                if (warnedMissing.compareAndSet(false, true)) {
                    LOG.warn("magicvrclaims: {} is not installed, so {} items are not checked against claims",
                            mod == null ? modId : CHUNKS, modId);
                }
                return false;
            }
            Path file = mod.getFile().findResource(targetClassName.replace('.', '/') + ".class");
            ClassNode target = new ClassNode();
            new ClassReader(Files.readAllBytes(file)).accept(target, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
            String mismatch = TargetShape.mismatch(expected, mixin, target);
            if (mismatch != null) {
                warnUnprotected(targetClassName, mismatch);
                return false;
            }
            LOG.info("magicvrclaims: {} respects claims", targetClassName);
            return true;
        } catch (Exception | LinkageError e) {
            warnUnprotected(targetClassName, e.toString());
            return false;
        }
    }

    private static void warnUnprotected(String target, String reason) {
        LOG.warn("magicvrclaims: {} is NOT stopped by claims, because it is not as expected: {}", target, reason);
    }

    @Override
    public void onLoad(String mixinPackage) {
    }

    @Override
    public String getRefMapperConfig() {
        return null;
    }

    @Override
    public void acceptTargets(Set<String> myTargets, Set<String> otherTargets) {
    }

    @Override
    public List<String> getMixins() {
        return null;
    }

    @Override
    public void preApply(String targetClassName, ClassNode targetClass, String mixinClassName, IMixinInfo mixinInfo) {
    }

    @Override
    public void postApply(String targetClassName, ClassNode targetClass, String mixinClassName, IMixinInfo mixinInfo) {
    }
}
