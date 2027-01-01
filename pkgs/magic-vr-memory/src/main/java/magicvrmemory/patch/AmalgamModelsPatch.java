package magicvrmemory.patch;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.function.BiConsumer;
import magicvrmemory.core.AmalgamModels;
import net.minecraft.client.Minecraft;
import net.minecraft.client.resources.model.ModelResourceLocation;
import net.minecraft.resources.ResourceLocation;
import net.neoforged.fml.loading.LoadingModList;
import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Lets Amalgam Lib find its models under ModernFix. It walks the model map, where ModernFix lists block and
 * item models but not these: the walk loaded every model in the game and still missed its own.
 */
public final class AmalgamModelsPatch {
    private static final Logger LOG = LogManager.getLogger("magicvrmemory");
    private static final String MOD_ID = "amalgam_lib";
    private static volatile boolean ran;

    private AmalgamModelsPatch() {
    }

    /** False when this version was not tested: the caller then does what Amalgam Lib does. */
    public static boolean collect(Map<ModelResourceLocation, Object> models,
            BiConsumer<ModelResourceLocation, Object> action) {
        if (!AmalgamModels.TESTED_VERSION.equals(version())) {
            return false;
        }
        List<ModelResourceLocation> names = new ArrayList<>();
        for (ResourceLocation file : Minecraft.getInstance().getResourceManager().listResources(AmalgamModels.FOLDER,
                id -> id.getPath().endsWith(AmalgamModels.SUFFIX)).keySet()) {
            names.add(ModelResourceLocation.standalone(file.withPath(AmalgamModels.modelPath(file.getPath()))));
        }
        AmalgamModels.forEachNamed(models, names, action);
        ran = true;
        return true;
    }

    static void check() {
        String version = version();
        String warning = version == null ? null : AmalgamModels.warning(version, ran);
        if (warning != null) {
            LOG.warn("amalgamModels: {}", warning);
        }
    }

    /** null when Amalgam Lib is not installed. */
    private static String version() {
        var file = LoadingModList.get().getModFileById(MOD_ID);
        return file == null ? null : file.versionString();
    }
}
