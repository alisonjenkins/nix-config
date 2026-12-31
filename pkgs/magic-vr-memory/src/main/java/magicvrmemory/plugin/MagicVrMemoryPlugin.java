package magicvrmemory.plugin;

import java.nio.file.Path;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.Set;
import magicvrmemory.core.MixinTable;
import magicvrmemory.core.Switches;
import magicvrmemory.ftb.MapGridSwap;
import magicvrmemory.owo.WrapperSkip;
import magicvrmemory.terrain.FluidHookSkip;
import magicvrmemory.terrain.HorizontalLoopSwap;
import magicvrmemory.terrain.NamespaceRulePredicate;
import magicvrmemory.terrain.ScratchArraySwap;
import net.neoforged.fml.loading.FMLPaths;
import net.neoforged.fml.loading.LoadingModList;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;
import org.objectweb.asm.tree.ClassNode;
import org.spongepowered.asm.mixin.extensibility.IMixinConfigPlugin;
import org.spongepowered.asm.mixin.extensibility.IMixinInfo;

/** Reads the switches and decides per mixin class from MixinTable. Holds no mod references. */
public final class MagicVrMemoryPlugin implements IMixinConfigPlugin {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");

    @Override
    public void onLoad(String mixinPackage) {
        Properties file = new Properties();
        try {
            file = Switches.readFile(configPath());
        } catch (Throwable t) {
            LOG.warn("magicvrmemory: config file unreadable, using defaults: {}", t.toString());
        }
        Map<String, String> sysprops = new HashMap<>();
        for (String name : System.getProperties().stringPropertyNames()) {
            if (name.startsWith(Switches.SYSPROP_PREFIX)) {
                sysprops.put(name, System.getProperty(name));
            }
        }
        Switches switches = Switches.resolve(file, sysprops);
        Switches.install(switches);
    }

    private static Path configPath() {
        return FMLPaths.CONFIGDIR.get().resolve(Switches.CONFIG_FILE);
    }

    @Override
    public String getRefMapperConfig() {
        return null;
    }

    @Override
    public boolean shouldApplyMixin(String targetClassName, String mixinClassName) {
        try {
            String simpleName = mixinClassName.substring(mixinClassName.lastIndexOf('.') + 1);
            MixinTable.Entry entry = MixinTable.entry(simpleName);
            if (entry == null) {
                LOG.error("magicvrmemory: mixin {} is not in MixinTable, not applied", mixinClassName);
                return false;
            }
            if (entry.modId() != null && LoadingModList.get().getModFileById(entry.modId()) == null) {
                return false;
            }
            Switches switches = Switches.current();
            for (String patch : entry.switches()) {
                if (switches.isOn(patch)) {
                    return true;
                }
            }
            return false;
        } catch (Throwable t) {
            LOG.warn("magicvrmemory: cannot decide {}, not applied: {}", mixinClassName, t.toString());
            return false;
        }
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
        if (mixinClassName.endsWith(".RenderMapImageTaskMixin") && !MapGridSwap.apply(targetClass)) {
            LOG.warn("magicvrmemory: {} does not create its colour grid as expected, left as it was", targetClassName);
        }
        if (mixinClassName.endsWith(".DensitySumMixin") && !ScratchArraySwap.apply(targetClass)) {
            LOG.warn("magicvrmemory: {} does not add as expected, left as it was", targetClassName);
        }
        if (mixinClassName.endsWith(".NoiseChunkHooksMixin") && !FluidHookSkip.apply(targetClass)) {
            LOG.warn("magicvrmemory: {} has other hooks than expected, left as it was", targetClassName);
        }
        if (mixinClassName.endsWith(".FlowingFluidHorizontalMixin") && !HorizontalLoopSwap.apply(targetClass)) {
            LOG.warn("magicvrmemory: {} has other walks over the horizontal directions than expected, left as it was",
                    targetClassName);
        }
        if (mixinClassName.endsWith(".NamespacedRuleHooksMixin") && !NamespaceRulePredicate.apply(targetClass)) {
            LOG.warn("magicvrmemory: {} does not match the namespace rule as expected, left as it was", targetClassName);
        }
        if (mixinClassName.endsWith(".ItemStackWrapperMixin") && !WrapperSkip.apply(targetClass)) {
            LOG.warn("magicvrmemory: {} has another owo-lib hook than expected, left as it was", targetClassName);
        }
    }
}
