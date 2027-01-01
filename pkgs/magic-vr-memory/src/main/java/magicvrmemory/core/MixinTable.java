package magicvrmemory.core;

import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Every mixin in magicvrmemory.mixins.json, keyed by simple class name. A mixin applies when its mod is
 * loaded (modId null means vanilla) and at least one of its switches is on.
 */
public final class MixinTable {
    public record Entry(String modId, List<String> switches) {
        public Entry {
            switches = List.copyOf(switches);
        }
    }

    private static final Map<String, Entry> ENTRIES = Map.ofEntries(
            Map.entry("BlockStateShapesMixin",
                    new Entry("moreculling", List.of(Switches.BLOCK_STATE_SHAPES))),
            Map.entry("LazyCullingShapesMixin",
                    new Entry("moreculling", List.of(Switches.LAZY_CULLING_SHAPES))),
            Map.entry("VoxelShapeAccessor",
                    new Entry("moreculling", List.of(Switches.BLOCK_STATE_SHAPES))),
            Map.entry("SliceShapeAccessor",
                    new Entry("moreculling", List.of(Switches.BLOCK_STATE_SHAPES))),
            Map.entry("BlockStatePairKeyAccessor", new Entry(null, List.of(Switches.FACE_KEYS))),
            Map.entry("RenderMapImageTaskMixin", new Entry("ftbchunks", List.of(Switches.FTB_MAP_GRIDS))),
            Map.entry("Color4IAccessor", new Entry("ftblibrary", List.of(Switches.FTB_COLORS))),
            Map.entry("Color4IMixin", new Entry("ftblibrary", List.of(Switches.FTB_COLORS))),
            Map.entry("DhColumnViewPoolMixin", new Entry("distanthorizons", List.of(Switches.DH_COLUMN_VIEWS))),
            Map.entry("DhColorPositionMixin", new Entry("distanthorizons", List.of(Switches.DH_TINT_POS))),
            Map.entry("DhTintPositionMixin", new Entry("distanthorizons", List.of(Switches.DH_TINT_POS))),
            Map.entry("DensitySumMixin", new Entry(null, List.of(Switches.DENSITY_SUMS))),
            Map.entry("NoiseChunkPointMixin", new Entry(null, List.of(Switches.SPLINE_POINTS))),
            Map.entry("SplineMixin", new Entry(null, List.of(Switches.SPLINE_POINTS))),
            Map.entry("NoiseChunkHooksMixin", new Entry(null, List.of(Switches.FLUID_HOOKS))),
            Map.entry("FlowingFluidHorizontalMixin", new Entry(null, List.of(Switches.FLUID_HORIZONTAL))),
            Map.entry("NamespacedRuleHooksMixin", new Entry("terrablender", List.of(Switches.NAMESPACED_RULES))),
            Map.entry("StructureTemplateMixin", new Entry(null, List.of(Switches.TEMPLATE_POSITIONS))),
            Map.entry("ResourceLocationMixin", new Entry(null, List.of(Switches.PATH_CHARS))),
            Map.entry("FlowingFluidMixin", new Entry(null, List.of(Switches.FACE_KEYS))),
            Map.entry("BlockOcclusionCacheAccessor", new Entry("moreculling", List.of(Switches.FACE_KEYS))),
            Map.entry("CullingUtilsMixin", new Entry("moreculling", List.of(Switches.FACE_KEYS))),
            Map.entry("SpriteMipsMixin", new Entry(null, List.of(Switches.SPRITE_MIPS))),
            Map.entry("ShaderInstanceMixin", new Entry(null, List.of(Switches.SAMPLER_NAMES))),
            Map.entry("TitleScreenMixin", new Entry(null,
                    List.of(Switches.MIXIN_TREES, Switches.SCAN_DATA, Switches.SPRITE_MIPS, Switches.AMALGAM_MODELS))),
            Map.entry("IntegratedServerMixin", new Entry(null, List.of(Switches.SOFT_HEAP))),
            Map.entry("PathPackResourcesMixin",new Entry(null, List.of(Switches.LAZY_RESOURCE_PATHS))),
            Map.entry("DhBlockRenderRegistryMixin", new Entry("distanthorizons", List.of(Switches.DH_TEXTURE_CACHE))),
            Map.entry("DhTextureCacheAccessor", new Entry("distanthorizons", List.of(Switches.DH_TEXTURE_CACHE))),
            Map.entry("DhLightStackCapacityMixin", new Entry("distanthorizons", List.of(Switches.DH_LIGHT))),
            Map.entry("DhChunkPosMixin", new Entry("distanthorizons", List.of(Switches.DH_CHUNK_HASH))),
            Map.entry("DhQuadSortMixin", new Entry("distanthorizons", List.of(Switches.DH_QUAD_SORT))),
            Map.entry("DhQuadReuseMixin", new Entry("distanthorizons", List.of(Switches.DH_QUAD_REUSE))),
            Map.entry("DhColumnSortMixin", new Entry("distanthorizons", List.of(Switches.DH_COLUMN_SORT))),
            Map.entry("BakedAnimationsAdapterMixin", new Entry("geckolib", List.of(Switches.GECKO_DEDUP))),
            Map.entry("AnvilRecipeMakerMixin", new Entry("jei", List.of(Switches.JEI_LAZY_STACKS))),
            Map.entry("GrindstoneRecipeMakerMixin", new Entry("jei", List.of(Switches.JEI_LAZY_STACKS))),
            Map.entry("DerivedComponentMapMixin", new Entry("owo", List.of(Switches.OWO_DERIVED_MAPS))),
            Map.entry("ItemStackWrapperMixin", new Entry("owo", List.of(Switches.OWO_SKIP_WRAPPER))),
            Map.entry("WoodcutterRecipesMixin", new Entry("hexerei", List.of(Switches.WOODCUTTER_RECIPES))),
            Map.entry("ClientBackpackShapesMixin",
                    new Entry("sophisticatedbackpacks", List.of(Switches.LAZY_BACKPACK_SHAPES))),
            Map.entry("NormalizedTypedItemStackMixin", new Entry("jei", List.of(Switches.JEI_PATCH_POOL))),
            Map.entry("JeiStarterMixin", new Entry("jei", List.of(Switches.JEI_START_CACHE))),
            Map.entry("TypedItemStackAccessor", new Entry("jei", List.of(Switches.JEI_START_CACHE))),
            Map.entry("IngredientSupplierBuilderMixin", new Entry("jei", List.of(Switches.JEI_FOCUS_LISTS))),
            Map.entry("FocusLinkSlotAccessor", new Entry("jei", List.of(Switches.JEI_FOCUS_LISTS))),
            Map.entry("DivinationRodOutlineMixin", new Entry("occultism", List.of(Switches.DIVINATION_ROD_OUTLINE))),
            Map.entry("AmalgamClientMixin", new Entry("amalgam_lib", List.of(Switches.AMALGAM_MODELS))),
            Map.entry("HttpServerIdleMixin", new Entry("kubejs", List.of(Switches.KUBEJS_WEB_IDLE))));

    private MixinTable() {
    }

    /** null for a name that is not in the table. */
    public static Entry entry(String simpleName) {
        return ENTRIES.get(simpleName);
    }

    public static Set<String> names() {
        return ENTRIES.keySet();
    }
}
