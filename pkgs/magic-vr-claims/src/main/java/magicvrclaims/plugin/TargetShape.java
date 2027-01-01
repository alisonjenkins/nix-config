package magicvrclaims.plugin;

import java.util.List;
import java.util.Map;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** What each mixin expects of the class it changes. Checked at build time and again before it is applied. */
public final class TargetShape {
    private static final String SERVER_LEVEL = "net/minecraft/server/level/ServerLevel";
    private static final String SET_BLOCK =
            "(Lnet/minecraft/core/BlockPos;Lnet/minecraft/world/level/block/state/BlockState;)Z";
    private static final String MAY_INTERACT =
            "(Lnet/minecraft/world/entity/player/Player;Lnet/minecraft/core/BlockPos;)Z";
    private static final String CAST_CONTEXT = "Lcom/leclowndu93150/thaumaturge/api/spell/cast/CastContext;";
    private static final String LIVING_ENTITY = "Lnet/minecraft/world/entity/LivingEntity;";
    private static final String BLOCK_MOVER = "com/thaumaturgictinkerer/device/BlockMover";
    private static final String MOBILIZER = "com/thaumaturgictinkerer/mobilizer/MobilizerBlockEntity";
    private static final String CAN_MOVE = "(L" + SERVER_LEVEL + ";Lnet/minecraft/core/BlockPos;ZLjava/util/List;)Z";

    private static final String DIMENSION_KIND = "Lcom/thaumaturgictinkerer/kami/DimensionHop$Kind;";
    private static final String CUTTER = "com/thaumaturgictinkerer/kami/DimensionalCutterItem";

    /** A method must make exactly {@code count} calls to {@code owner.name desc}. */
    public record Call(String method, String methodDesc, String owner, String name, String desc, int count) {
    }

    /** The Thaumaturgic Tinkerer mixins. */
    public static final Map<String, List<Call>> EXPECTED = Map.ofEntries(
            Map.entry("MobilizerBlockEntityMixin", List.of(
                    new Call("serverTick", "(Lnet/minecraft/world/level/Level;Lnet/minecraft/core/BlockPos;"
                            + "Lnet/minecraft/world/level/block/state/BlockState;L" + MOBILIZER + ";)V",
                            MOBILIZER, "canMove", CAN_MOVE, 2),
                    new Call("canMove", CAN_MOVE, MOBILIZER, "between", "(Lnet/minecraft/core/BlockPos;"
                            + "Lnet/minecraft/core/BlockPos;Lnet/minecraft/core/BlockPos;)Z", 1))),
            Map.entry("RemotePlacerBlockEntityMixin", List.of(
                    new Call("place", "(L" + SERVER_LEVEL + ";Lnet/minecraft/core/Direction;)V",
                            "net/minecraft/world/item/BlockItem", "place",
                            "(Lnet/minecraft/world/item/context/BlockPlaceContext;)"
                                    + "Lnet/minecraft/world/InteractionResult;", 1))),
            Map.entry("IchorArmorItemMixin", List.of(
                    new Call("tick", "(Lnet/minecraft/world/entity/player/Player;L" + SERVER_LEVEL + ";)V",
                            SERVER_LEVEL, "setBlockAndUpdate", SET_BLOCK, 1))),
            Map.entry("PlacementMirrorItemMixin", List.of(
                    new Call("useOn", "(Lnet/minecraft/world/item/context/UseOnContext;)"
                            + "Lnet/minecraft/world/InteractionResult;", SERVER_LEVEL, "mayInteract", MAY_INTERACT, 1))),
            Map.entry("SmeltEffectMixin", List.of(
                    new Call("smelt", "(" + CAST_CONTEXT + "Lnet/minecraft/core/BlockPos;)V",
                            SERVER_LEVEL, "mayInteract", MAY_INTERACT, 1))),
            Map.entry("InfusedEffectsMixin", List.of(
                    new Call("onPlayerTick", "(Lnet/neoforged/neoforge/event/tick/PlayerTickEvent$Post;)V",
                            SERVER_LEVEL, "getFluidState", "(Lnet/minecraft/core/BlockPos;)"
                                    + "Lnet/minecraft/world/level/material/FluidState;", 1))),
            Map.entry("ImbuedFireBlockMixin", List.of(
                    fireTick("setBlockAndUpdate", SET_BLOCK, 2),
                    fireTick("playSound", "(Lnet/minecraft/world/entity/player/Player;Lnet/minecraft/core/BlockPos;"
                            + "Lnet/minecraft/sounds/SoundEvent;Lnet/minecraft/sounds/SoundSource;FF)V", 1))),
            Map.entry("DislocatorBlockEntityMixin", List.of(
                    new Call("pulse", "()V", BLOCK_MOVER, "placeAt",
                            "(L" + SERVER_LEVEL + ";Lnet/minecraft/core/BlockPos;)V", 2),
                    new Call("pulse", "()V", "com/thaumaturgictinkerer/transvector/DislocatorBlockEntity", "target",
                            "()Lnet/minecraft/core/BlockPos;", 1))),
            Map.entry("DislocateEffectMixin", List.of(
                    new Call("lift", "(" + CAST_CONTEXT + LIVING_ENTITY + "Lnet/minecraft/core/BlockPos;)V",
                            SERVER_LEVEL, "mayInteract", MAY_INTERACT, 1),
                    new Call("place", "(" + CAST_CONTEXT + LIVING_ENTITY + "L" + BLOCK_MOVER
                            + ";Lnet/minecraft/world/phys/BlockHitResult;)V",
                            SERVER_LEVEL, "mayInteract", MAY_INTERACT, 1))),
            Map.entry("PortalRiftEntityMixin", List.of(
                    new Call("eat", "(L" + SERVER_LEVEL + ";)V", SERVER_LEVEL, "levelEvent",
                            "(ILnet/minecraft/core/BlockPos;I)V", 1),
                    new Call("eat", "(L" + SERVER_LEVEL + ";)V", SERVER_LEVEL, "setBlockAndUpdate", SET_BLOCK, 1))),
            Map.entry("ReinforcedPhialItemMixin", List.of(
                    usePhial(SERVER_LEVEL, "destroyBlock", "(Lnet/minecraft/core/BlockPos;Z)Z"),
                    usePhial(SERVER_LEVEL, "setBlockAndUpdate", SET_BLOCK),
                    usePhial("com/thaumaturgictinkerer/kami/PortalRiftEntity", "open",
                            "(L" + SERVER_LEVEL + ";Lnet/minecraft/core/BlockPos;" + DIMENSION_KIND + ")V"))),
            Map.entry("DimensionalCutterItemMixin", List.of(
                    cut(SERVER_LEVEL, "explode", "(Lnet/minecraft/world/entity/Entity;DDDF"
                            + "Lnet/minecraft/world/level/Level$ExplosionInteraction;)Lnet/minecraft/world/level/Explosion;"),
                    cut(CUTTER, "connected", "(L" + SERVER_LEVEL + ";Lnet/minecraft/core/BlockPos;"
                            + "Lnet/minecraft/world/level/block/Block;)Ljava/util/Set;"),
                    cut(CUTTER, "frame", "(L" + SERVER_LEVEL + ";Ljava/util/Set;" + DIMENSION_KIND + ")Ljava/util/Set;"))));

    private TargetShape() {
    }

    private static Call fireTick(String name, String desc, int count) {
        return new Call("tick", "(Lnet/minecraft/world/level/block/state/BlockState;L" + SERVER_LEVEL
                + ";Lnet/minecraft/core/BlockPos;Lnet/minecraft/util/RandomSource;)V", SERVER_LEVEL, name, desc, count);
    }

    private static Call usePhial(String owner, String name, String desc) {
        return new Call("useOn", "(Lnet/minecraft/world/item/context/UseOnContext;)Lnet/minecraft/world/InteractionResult;",
                owner, name, desc, 1);
    }

    private static Call cut(String owner, String name, String desc) {
        return new Call("releaseUsing", "(Lnet/minecraft/world/item/ItemStack;Lnet/minecraft/world/level/Level;"
                + LIVING_ENTITY + "I)V", owner, name, desc, 1);
    }

    /** Returns what is different from what the mixin expects, or null when nothing is. */
    public static String mismatch(Map<String, List<Call>> expected, String mixin, ClassNode target) {
        List<Call> calls = expected.get(mixin);
        if (calls == null) {
            return "no expected shape for " + mixin;
        }
        for (Call call : calls) {
            MethodNode method = find(target, call);
            if (method == null) {
                return "no method " + call.method() + call.methodDesc();
            }
            int found = count(method, call);
            if (found != call.count()) {
                return call.method() + " calls " + call.name() + " " + found + " times, not " + call.count();
            }
        }
        return null;
    }

    private static MethodNode find(ClassNode target, Call call) {
        for (MethodNode method : target.methods) {
            if (method.name.equals(call.method()) && method.desc.equals(call.methodDesc())) {
                return method;
            }
        }
        return null;
    }

    private static int count(MethodNode method, Call call) {
        int found = 0;
        for (AbstractInsnNode insn : method.instructions) {
            if (insn instanceof MethodInsnNode m && m.owner.equals(call.owner()) && m.name.equals(call.name())
                    && m.desc.equals(call.desc())) {
                found++;
            }
        }
        return found;
    }
}
