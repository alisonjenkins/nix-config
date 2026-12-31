package magicvrmemory.core;

/** Names reached by reflection or by mixin target. The test runner resolves each one against the installed jars. */
public final class Names {
    private Names() {
    }

    public static final String MIXIN_CONFIG = "org.spongepowered.asm.mixin.transformer.Config";
    public static final String MIXIN_CONFIG_ALL_FIELD = "allConfigs";
    public static final String MIXIN_CONFIG_GET = "get";

    public static final String MIXIN_CONFIG_CLASS = "org.spongepowered.asm.mixin.transformer.MixinConfig";
    public static final String MIXIN_CONFIG_MAPPING_FIELD = "mixinMapping";
    public static final String MIXIN_CONFIG_UNHANDLED = "getUnhandledTargets";

    public static final String MIXIN_INFO = "org.spongepowered.asm.mixin.transformer.MixinInfo";
    public static final String MIXIN_INFO_GET_STATE = "getState";
    public static final String MIXIN_INFO_GET_CLASS_NAME = "getClassName";
    public static final String MIXIN_INFO_GET_TARGETS = "getTargetClasses";
    public static final String MIXIN_INFO_IS_ACCESSOR = "isAccessor";

    public static final String MIXIN_STATE = "org.spongepowered.asm.mixin.transformer.MixinInfo$State";
    public static final String MIXIN_STATE_GET_CLASS_NODE = "getClassNode";
    public static final String MIXIN_STATE_CLASS_NODE_FIELD = "classNode";

    public static final String TEXTURE_ATLAS = "net.minecraft.client.renderer.texture.TextureAtlas";
    public static final String TEXTURE_ATLAS_SPRITES_FIELD = "sprites";
    public static final String TEXTURE_ATLAS_UPLOAD = "upload";

    public static final String SPRITE_CONTENTS = "net.minecraft.client.renderer.texture.SpriteContents";
    public static final String SPRITE_CONTENTS_BY_MIP_FIELD = "byMipLevel";
    public static final String SPRITE_CONTENTS_ANIMATED_FIELD = "animatedTexture";

    public static final String TITLE_SCREEN = "net.minecraft.client.gui.screens.TitleScreen";
    public static final String TITLE_SCREEN_INIT = "init";

    public static final String MOD_LIST = "net.neoforged.fml.ModList";
    public static final String MOD_LIST_GET = "get";
    public static final String MOD_LIST_ALL_SCAN_DATA = "getAllScanData";

    public static final String MOD_FILE_SCAN_DATA = "net.neoforged.neoforgespi.language.ModFileScanData";
    public static final String MOD_FILE_SCAN_DATA_GET_CLASSES = "getClasses";

    public static final String DH_BLOCK_RENDER_REGISTRY = "com.seibel.distanthorizons.core.dataObjects.render.textures.BlockRenderRegistry";
    public static final String DH_REGISTER_BLOCK_STATE = "registerBlockState";
    public static final String DH_TEXTURE_CACHE = "com.seibel.distanthorizons.common.wrappers.block.ClientBlockStateTextureCache_neoforge";
    public static final String DH_TEXTURES_FIELD = "TEXTURES_BY_BLOCK_WRAPPER";
    public static final String DH_LIGHT_STACK = "com.seibel.distanthorizons.core.generation.DhLightingEngine$StableLightPosStack";

    public static final String GECKO_ADAPTER = "software.bernie.geckolib.loading.json.typeadapter.BakedAnimationsAdapter";
    public static final String GECKO_DESERIALIZE = "deserialize";

    public static final String JEI_ANVIL = "mezz.jei.library.plugins.vanilla.anvil.AnvilRecipeMaker";
    public static final String JEI_ANVIL_ENCHANTED = "getEnchantedIngredients";
    public static final String JEI_GRINDSTONE = "mezz.jei.library.plugins.vanilla.grindstone.GrindstoneRecipeMaker";
    public static final String JEI_GRINDSTONE_DISENCHANT = "getDisenchantRecipes";
    public static final String JEI_GRINDSTONE_RECIPE = "mezz.jei.library.plugins.vanilla.grindstone.GrindstoneRecipe";
    public static final String JEI_STARTER = "mezz.jei.library.startup.JeiStarter";
    public static final String JEI_STARTER_START = "start";
    public static final String JEI_NORMALIZED = "mezz.jei.common.ingredients.itemStacks.NormalizedTypedItemStack";
    public static final String JEI_NORMALIZED_CREATE = "create";
    public static final String JEI_TYPED = "mezz.jei.common.ingredients.itemStacks.TypedItemStack";
    public static final String JEI_TYPED_CACHE_FIELD = "CACHE";
    public static final String JEI_SUPPLIER_BUILDER = "mezz.jei.library.gui.recipes.supplier.builder.IngredientSupplierBuilder";
    public static final String JEI_SUPPLIER_BUILD = "buildIngredientSupplier";
    public static final String JEI_FOCUS_SLOT = "mezz.jei.library.ingredients.RecipeIngredientSupplier$FocusLink$Slot";
    public static final String JEI_FOCUS_SLOT_INGREDIENTS_FIELD = "ingredients";

    public static final String OWO_DERIVED_MAP = "io.wispforest.owo.ext.DerivedComponentMap";
    public static final String OWO_DERIVED_BASE_FIELD = "base";
    public static final String OWO_DERIVED_DELEGATE_FIELD = "delegate";
    public static final String OWO_DERIVED_DERIVE = "derive";
    public static final String OWO_DERIVED_KEY_SET = "keySet";
    public static final String OWO_DERIVED_GET = "get";
}
