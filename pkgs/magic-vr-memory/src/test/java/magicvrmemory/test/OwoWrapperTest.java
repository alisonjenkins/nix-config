package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;

import com.mojang.blaze3d.vertex.PoseStack;
import io.wispforest.owo.ext.OwoItem;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;
import magicvrmemory.owo.OwoItems;
import magicvrmemory.owo.WrapperSkip;
import net.minecraft.core.component.DataComponentMap;
import net.minecraft.core.component.DataComponentPatch;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/** Which items keep owo-lib's wrapper, and where the question goes in the hook. */
public final class OwoWrapperTest {
    private static final String WRAPPER = "io/wispforest/owo/ext/DerivedComponentMap";
    private static final String HOOK = "handler$fel000$owo$injectDerivedComponentMap";
    private static final String HOOK_DESC = "(Lnet/minecraft/world/level/ItemLike;I"
            + "Lnet/minecraft/core/component/PatchedDataComponentMap;"
            + "Lorg/spongepowered/asm/mixin/injection/callback/CallbackInfo;)V";

    private static class Plain implements OwoItem {
    }

    private static final class PlainChild extends Plain {
    }

    private static class Derives implements OwoItem {
        @Override
        public void deriveStackComponents(DataComponentMap source, DataComponentPatch.Builder target) {
        }
    }

    private static final class DerivesChild extends Derives {
    }

    private interface DerivesByDefault extends OwoItem {
        @Override
        default void deriveStackComponents(DataComponentMap source, DataComponentPatch.Builder target) {
        }
    }

    private static final class UsesDefault extends Plain implements DerivesByDefault {
    }

    private static class NamesClientClass implements OwoItem {
        public void render(PoseStack pose) {
        }
    }

    private static final class NamesClientChild extends NamesClientClass {
    }

    private static final class HidesClientClass implements OwoItem {
        void render(PoseStack pose) {
        }
    }

    /** Refuses PoseStack the way a dedicated server refuses client classes. */
    private static final class ServerLoader extends ClassLoader {
        private static final String CLIENT_CLASS = "com.mojang.blaze3d.vertex.PoseStack";
        private final boolean readable;
        private int refused;

        ServerLoader(boolean readable) {
            super(OwoWrapperTest.class.getClassLoader());
            this.readable = readable;
        }

        @Override
        public InputStream getResourceAsStream(String name) {
            return readable ? super.getResourceAsStream(name) : null;
        }

        @Override
        protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
            if (name.equals(CLIENT_CLASS)) {
                refused++;
                throw new RuntimeException("Attempted to load class " + name + " for invalid dist DEDICATED_SERVER");
            }
            if (!name.startsWith(OwoWrapperTest.class.getName() + "$")) {
                return super.loadClass(name, resolve);
            }
            Class<?> loaded = findLoadedClass(name);
            if (loaded != null) {
                return loaded;
            }
            try (InputStream in = super.getResourceAsStream(name.replace('.', '/') + ".class")) {
                byte[] bytes = in.readAllBytes();
                return defineClass(name, bytes, 0, bytes.length);
            } catch (IOException e) {
                throw new ClassNotFoundException(name, e);
            }
        }
    }

    private static boolean onServer(Class<?> item, boolean readable, boolean plain) {
        ServerLoader loader = new ServerLoader(readable);
        try {
            return OwoItems.derivesNothing(loader.loadClass(item.getName()), true) == plain && loader.refused == 0;
        } catch (ClassNotFoundException | RuntimeException e) {
            System.out.println("  " + e);
            return false;
        }
    }

    public static void main(String[] args) {
        check("item: nothing derived", OwoItems.derivesNothing(Plain.class, false));
        check("item: nothing derived, inherited", OwoItems.derivesNothing(PlainChild.class, false));
        check("item: derives", !OwoItems.derivesNothing(Derives.class, false));
        check("item: derives, inherited", !OwoItems.derivesNothing(DerivesChild.class, false));
        check("item: derives through an interface", !OwoItems.derivesNothing(UsesDefault.class, false));
        check("item: not an owo item keeps its wrapper", !OwoItems.derivesNothing(String.class, false));
        check("item: naming a client class changes nothing on a client", OwoItems.derivesNothing(NamesClientClass.class, false));
        check("server: nothing derived", onServer(Plain.class, true, true));
        check("server: nothing derived, inherited", onServer(PlainChild.class, true, true));
        check("server: derives", onServer(Derives.class, true, false));
        check("server: naming a client class keeps the wrapper and never loads it", onServer(NamesClientClass.class, true, false));
        check("server: a parent naming a client class", onServer(NamesClientChild.class, true, false));
        check("server: only public methods count", onServer(HidesClientClass.class, true, true));
        check("server: unreadable class file keeps the wrapper", onServer(NamesClientClass.class, false, false));

        ClassNode stack = stack(HOOK, HOOK_DESC, 1);
        check("hook: applied", WrapperSkip.apply(stack));
        check("hook: asks after the reuse branch, before the new wrapper",
                shape(stack).equals(List.of("RETURN", "ALOAD 1", "plain", "IFEQ", "RETURN", "ALOAD 0", "NEW", "RETURN")));
        check("hook: second run changes nothing", !WrapperSkip.apply(stack));
        check("refuse: hook missing", !WrapperSkip.apply(stack("other", HOOK_DESC, 1)));
        check("refuse: other arguments", !WrapperSkip.apply(stack(HOOK, "()V", 1)));
        check("refuse: no wrapper made", !WrapperSkip.apply(stack(HOOK, HOOK_DESC, 0)));
        check("refuse: two wrappers made", !WrapperSkip.apply(stack(HOOK, HOOK_DESC, 2)));
        Checks.finish();
    }

    /** The parts of the merged hook that matter: the reuse branch ends, then the wrapper is made. */
    private static ClassNode stack(String name, String desc, int wrappers) {
        ClassNode node = new ClassNode();
        MethodNode method = new MethodNode(Opcodes.ACC_PRIVATE, name, desc, null, null);
        method.instructions.add(new InsnNode(Opcodes.RETURN));
        for (int i = 0; i < wrappers; i++) {
            method.instructions.add(new VarInsnNode(Opcodes.ALOAD, 0));
            method.instructions.add(new TypeInsnNode(Opcodes.NEW, WRAPPER));
        }
        method.instructions.add(new InsnNode(Opcodes.RETURN));
        node.methods.add(method);
        return node;
    }

    private static List<String> shape(ClassNode node) {
        List<String> parts = new ArrayList<>();
        for (AbstractInsnNode insn : node.methods.get(0).instructions) {
            switch (insn.getOpcode()) {
                case Opcodes.RETURN -> parts.add("RETURN");
                case Opcodes.NEW -> parts.add("NEW");
                case Opcodes.IFEQ -> parts.add("IFEQ");
                case Opcodes.ALOAD -> parts.add("ALOAD " + ((VarInsnNode) insn).var);
                case Opcodes.INVOKESTATIC -> parts.add(((MethodInsnNode) insn).name);
                default -> { }
            }
        }
        return parts;
    }
}
