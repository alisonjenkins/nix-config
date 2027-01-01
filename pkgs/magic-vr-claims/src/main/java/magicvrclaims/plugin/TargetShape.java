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

    /** A method must make exactly {@code count} calls to {@code owner.name desc}. */
    public record Call(String method, String methodDesc, String owner, String name, String desc, int count) {
    }

    public static final Map<String, List<Call>> EXPECTED = Map.of(
            "ImbuedFireBlockMixin", List.of(
                    fireTick("setBlockAndUpdate", SET_BLOCK, 2),
                    fireTick("playSound", "(Lnet/minecraft/world/entity/player/Player;Lnet/minecraft/core/BlockPos;"
                            + "Lnet/minecraft/sounds/SoundEvent;Lnet/minecraft/sounds/SoundSource;FF)V", 1)),
            "DislocatorBlockEntityMixin", List.of(
                    new Call("pulse", "()V", BLOCK_MOVER, "placeAt",
                            "(L" + SERVER_LEVEL + ";Lnet/minecraft/core/BlockPos;)V", 2),
                    new Call("pulse", "()V", "com/thaumaturgictinkerer/transvector/DislocatorBlockEntity", "target",
                            "()Lnet/minecraft/core/BlockPos;", 1)),
            "DislocateEffectMixin", List.of(
                    new Call("lift", "(" + CAST_CONTEXT + LIVING_ENTITY + "Lnet/minecraft/core/BlockPos;)V",
                            SERVER_LEVEL, "mayInteract", MAY_INTERACT, 1),
                    new Call("place", "(" + CAST_CONTEXT + LIVING_ENTITY + "L" + BLOCK_MOVER
                            + ";Lnet/minecraft/world/phys/BlockHitResult;)V",
                            SERVER_LEVEL, "mayInteract", MAY_INTERACT, 1)));

    private TargetShape() {
    }

    private static Call fireTick(String name, String desc, int count) {
        return new Call("tick", "(Lnet/minecraft/world/level/block/state/BlockState;L" + SERVER_LEVEL
                + ";Lnet/minecraft/core/BlockPos;Lnet/minecraft/util/RandomSource;)V", SERVER_LEVEL, name, desc, count);
    }

    /** Returns what is different from what the mixin expects, or null when nothing is. */
    public static String mismatch(String mixin, ClassNode target) {
        List<Call> calls = EXPECTED.get(mixin);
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
