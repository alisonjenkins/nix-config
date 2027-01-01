package magicvrclaims.plugin;

import java.util.List;
import java.util.Map;
import magicvrclaims.plugin.TargetShape.Call;

/** What the Amalgam Lib and Thaumic Decoration mixins expect. Like {@link TargetShape#EXPECTED}. */
public final class DecorationShapes {
    private static final String BLOCK_POS = "Lnet/minecraft/core/BlockPos;";
    private static final String LEVEL = "Lnet/minecraft/world/level/Level;";
    private static final String PLAYER = "Lnet/minecraft/world/entity/player/Player;";
    private static final String STACK = "Lnet/minecraft/world/item/ItemStack;";
    private static final String ITEM_RESULT = "Lnet/minecraft/world/ItemInteractionResult;";
    private static final String USE_EVENT = "(Lnet/neoforged/neoforge/event/entity/player/UseItemOnBlockEvent;)V";
    private static final String AMALGAM = "com/bocha/amalgam/AmalgamBlock";
    private static final String SPACE = "com/bocha/amalgam/AmalgamBlockEntity";
    private static final String PIECE = "Lcom/bocha/amalgam/piece/AmalgamPiece;";
    private static final String PLACEABLE = "com/bocha/thaumicdecoration/block/ThaumaturgePlaceableBlock";
    private static final String PICK_UP = "(Lnet/minecraft/world/level/block/state/BlockState;" + LEVEL + BLOCK_POS
            + PLAYER + ")" + ITEM_RESULT;

    public static final Map<String, List<Call>> AMALGAM_LIB = Map.of(
            "AmalgamBlockMixin", List.of(
                    new Call("placePiece", "(Lnet/minecraft/world/item/context/BlockPlaceContext;"
                            + "Lcom/bocha/amalgam/piece/AmalgamPiece$Placement;)Lnet/minecraft/world/InteractionResult;",
                            SPACE, "add", "(" + PIECE + ")V", 2),
                    new Call("onUseItemOnBlock", USE_EVENT, AMALGAM, "takeOff",
                            "(" + LEVEL + BLOCK_POS + "L" + SPACE + ";I)L" + AMALGAM + "$Taken;", 1)));

    public static final Map<String, List<Call>> THAUMIC_DECORATION = Map.of(
            "LabelPieceMixin", List.of(
                    new Call("useItemOn", "(L" + SPACE + ";I" + STACK + LEVEL + BLOCK_POS + PLAYER
                            + "Lnet/minecraft/world/phys/BlockHitResult;)" + ITEM_RESULT,
                            SPACE, "set", "(I" + PIECE + ")V", 1)),
            "ThaumaturgePlaceableBlockMixin", List.of(
                    new Call("onUseItemOnBlock", USE_EVENT, PLACEABLE, "pickUp", PICK_UP, 1),
                    new Call("pickUp", PICK_UP, PLACEABLE, "takenItem",
                            "(Lnet/minecraft/world/level/LevelReader;" + BLOCK_POS + ")" + STACK, 1)));

    private DecorationShapes() {
    }
}
