package magicvrmemory.core;

import java.io.IOException;
import java.io.InputStream;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;

/** One on/off switch per patch. System property beats the config file; both default to on. */
public final class Switches {
    public static final String SYSPROP_PREFIX = "magicvrmemory.";
    public static final String CONFIG_FILE = "magicvrmemory.properties";
    public static final String SPRITE_MIPS = "spriteMips";
    public static final String MIXIN_TREES = "mixinTrees";
    public static final String SCAN_DATA = "scanData";
    public static final String DH_LIGHT = "dhLight";
    public static final String DH_TEXTURE_CACHE = "dhTextureCache";
    public static final String GECKO_DEDUP = "geckoDedup";
    public static final String JEI_LAZY_STACKS = "jeiLazyStacks";
    public static final String OWO_DERIVED_MAPS = "owoDerivedMaps";
    public static final String JEI_PATCH_POOL = "jeiPatchPool";
    public static final String JEI_START_CACHE = "jeiStartCache";
    public static final String JEI_FOCUS_LISTS = "jeiFocusLists";
    public static final String LAZY_RESOURCE_PATHS = "lazyResourcePaths";
    public static final String BLOCK_STATE_SHAPES = "blockStateShapes";
    public static final String LAZY_CULLING_SHAPES = "lazyCullingShapes";
    public static final String SOFT_HEAP = "softHeap";
    public static final String SOFT_HEAP_BY_RAM = "softHeapByRam";
    public static final String KUBEJS_WEB_IDLE = "kubejsWebIdle";
    public static final String DH_CHUNK_HASH = "dhChunkHash";
    public static final String SAMPLER_NAMES = "samplerNames";
    public static final String DH_QUAD_SORT = "dhQuadSort";
    public static final String DH_QUAD_REUSE = "dhQuadReuse";
    public static final String DH_COLUMN_SORT = "dhColumnSort";
    public static final String FACE_KEYS = "faceKeys";
    public static final String PATH_CHARS = "pathChars";
    public static final String FTB_MAP_GRIDS = "ftbMapGrids";
    public static final String FTB_COLORS = "ftbColors";
    public static final String DH_COLUMN_VIEWS = "dhColumnViews";
    public static final String DH_TINT_POS = "dhTintPos";
    public static final String DENSITY_SUMS = "densitySums";
    public static final String SPLINE_POINTS = "splinePoints";
    public static final String FLUID_HOOKS = "fluidHooks";
    public static final String FLUID_HORIZONTAL = "fluidHorizontal";
    public static final String TEMPLATE_POSITIONS = "templatePositions";
    public static final String OWO_SKIP_WRAPPER = "owoSkipWrapper";
    public static final String NAMESPACED_RULES = "namespacedRules";
    public static final String WOODCUTTER_RECIPES = "woodcutterRecipes";
    public static final String LAZY_BACKPACK_SHAPES = "lazyBackpackShapes";
    public static final String DIVINATION_ROD_OUTLINE = "divinationRodOutline";
    public static final String AMALGAM_MODELS = "amalgamModels";
    public static final String[] PATCHES = {
        SPRITE_MIPS, MIXIN_TREES, SCAN_DATA,
        DH_LIGHT, DH_TEXTURE_CACHE, GECKO_DEDUP,
        JEI_LAZY_STACKS, OWO_DERIVED_MAPS, JEI_PATCH_POOL, JEI_START_CACHE, JEI_FOCUS_LISTS,
        LAZY_RESOURCE_PATHS, BLOCK_STATE_SHAPES, LAZY_CULLING_SHAPES, SOFT_HEAP, SOFT_HEAP_BY_RAM, KUBEJS_WEB_IDLE,
        DH_CHUNK_HASH, SAMPLER_NAMES,
        DH_QUAD_SORT,
        DH_QUAD_REUSE,
        DH_COLUMN_SORT, FACE_KEYS, PATH_CHARS,
        FTB_MAP_GRIDS,
        FTB_COLORS,
        DH_COLUMN_VIEWS,
        DH_TINT_POS,
        DENSITY_SUMS,
        SPLINE_POINTS,
        FLUID_HOOKS,
        FLUID_HORIZONTAL,
        TEMPLATE_POSITIONS,
        OWO_SKIP_WRAPPER,
        NAMESPACED_RULES,
        WOODCUTTER_RECIPES,
        LAZY_BACKPACK_SHAPES,
        DIVINATION_ROD_OUTLINE,
        AMALGAM_MODELS,
    };

    private static volatile Switches current = resolve(new Properties(), Collections.emptyMap());

    private final Map<String, Boolean> values;

    private Switches(Map<String, Boolean> values) {
        this.values = values;
    }

    public static Switches resolve(Properties file, Map<String, String> sysprops) {
        Map<String, Boolean> values = new LinkedHashMap<>();
        for (String patch : PATCHES) {
            String raw = sysprops.get(SYSPROP_PREFIX + patch);
            if (raw == null) {
                raw = file.getProperty(patch);
            }
            values.put(patch, parse(raw));
        }
        return new Switches(Collections.unmodifiableMap(values));
    }

    /** null (missing) and unrecognised values mean on. */
    public static boolean parse(String raw) {
        if (raw == null) {
            return true;
        }
        switch (raw.trim().toLowerCase(Locale.ROOT)) {
            case "false":
            case "off":
            case "no":
            case "0":
                return false;
            default:
                return true;
        }
    }

    /** A missing file gives empty properties, so every patch uses its default. */
    public static Properties readFile(Path path) throws IOException {
        Properties props = new Properties();
        if (!Files.isRegularFile(path)) {
            return props;
        }
        try (InputStream in = Files.newInputStream(path); Reader reader = new java.io.InputStreamReader(in, StandardCharsets.UTF_8)) {
            props.load(reader);
        }
        return props;
    }

    public static Switches current() {
        return current;
    }

    public static void install(Switches switches) {
        current = switches;
    }

    public boolean isOn(String patch) {
        Boolean value = values.get(patch);
        if (value == null) {
            throw new IllegalArgumentException("unknown patch: " + patch);
        }
        return value;
    }

    public boolean anyOn() {
        for (String patch : PATCHES) {
            if (values.get(patch)) {
                return true;
            }
        }
        return false;
    }
}
