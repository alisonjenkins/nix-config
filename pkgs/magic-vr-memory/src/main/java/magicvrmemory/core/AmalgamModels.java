package magicvrmemory.core;

import java.util.Map;
import java.util.function.BiConsumer;

/** The rules behind amalgamModels, free of game classes. */
public final class AmalgamModels {
    /** The rule below was read from this version's code. default.nix compares it with the pack's. */
    public static final String TESTED_VERSION = "0.3.0";

    /** Where Amalgam Lib looks for the models it registers. */
    public static final String FOLDER = "models/amalgam";
    public static final String SUFFIX = ".json";

    private AmalgamModels() {
    }

    /** The model that Amalgam Lib registers for a file in FOLDER: "models/amalgam/a.json" is "amalgam/a". */
    public static String modelPath(String file) {
        return file.substring("models/".length(), file.length() - SUFFIX.length());
    }

    /** Hands over the named models and reads no other: with ModernFix, reading a model loads it. */
    public static <K, V> void forEachNamed(Map<K, V> models, Iterable<? extends K> names,
            BiConsumer<? super K, ? super V> action) {
        for (K name : names) {
            V model = models.get(name);
            if (model != null) {
                action.accept(name, model);
            }
        }
    }

    /** What to log once at the title screen, or null when the patch did its work. */
    public static String warning(String version, boolean ran) {
        if (!TESTED_VERSION.equals(version)) {
            return "Amalgam Lib is " + version + ", tested with " + TESTED_VERSION
                    + ": left as it was, so the game starts more slowly and decorations may have no texture";
        }
        return ran ? null : "Amalgam Lib does not collect its models as expected: left as it was, so the game starts more slowly and decorations may have no texture";
    }
}
