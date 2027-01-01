package magicvrclaims.test;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipFile;
import magicvrclaims.plugin.TargetShape;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.AnnotationNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/** Checks every mixin's target in the pack's Thaumaturgic Tinkerer jar, and that a changed target is noticed. */
public final class TargetShapeTest {
    public static void main(String[] args) throws IOException {
        Set<String> listed = mixinsIn(Path.of(args[1]));
        if (!listed.equals(TargetShape.EXPECTED.keySet())) {
            throw new AssertionError("mixins.json lists " + listed + ", shapes are for " + TargetShape.EXPECTED.keySet());
        }
        try (ZipFile jar = new ZipFile(args[0])) {
            for (String mixin : listed) {
                String targetName = targetOf(Path.of(args[2], "magicvrclaims/mixin", mixin + ".class"));
                byte[] target = jar.getInputStream(jar.getEntry(targetName + ".class")).readAllBytes();
                String mismatch = TargetShape.mismatch(TargetShape.EXPECTED, mixin, parse(target));
                if (mismatch != null) {
                    throw new AssertionError(mixin + " no longer fits " + targetName + ": " + mismatch);
                }
                for (TargetShape.Call call : TargetShape.EXPECTED.get(mixin)) {
                    expectNoticed(mixin, withoutOneCall(parse(target), call), "a missing call to " + call.name());
                    expectNoticed(mixin, withoutMethod(parse(target), call), "a missing method " + call.method());
                }
            }
        }
    }

    private static void expectNoticed(String mixin, ClassNode changed, String change) {
        if (TargetShape.mismatch(TargetShape.EXPECTED, mixin, changed) == null) {
            throw new AssertionError(mixin + " did not notice " + change);
        }
    }

    private static ClassNode withoutOneCall(ClassNode target, TargetShape.Call call) {
        for (MethodNode method : target.methods) {
            if (!method.name.equals(call.method()) || !method.desc.equals(call.methodDesc())) {
                continue;
            }
            for (AbstractInsnNode insn : method.instructions) {
                if (insn instanceof MethodInsnNode m && m.owner.equals(call.owner()) && m.name.equals(call.name())
                        && m.desc.equals(call.desc())) {
                    method.instructions.remove(insn);
                    return target;
                }
            }
        }
        throw new AssertionError("nothing to remove for " + call);
    }

    private static ClassNode withoutMethod(ClassNode target, TargetShape.Call call) {
        target.methods.removeIf(m -> m.name.equals(call.method()) && m.desc.equals(call.methodDesc()));
        return target;
    }

    private static String targetOf(Path mixinClass) throws IOException {
        for (AnnotationNode annotation : parse(Files.readAllBytes(mixinClass)).invisibleAnnotations) {
            if (annotation.desc.equals("Lorg/spongepowered/asm/mixin/Mixin;")) {
                return ((Type) ((java.util.List<?>) annotation.values.get(1)).get(0)).getInternalName();
            }
        }
        throw new AssertionError("no @Mixin on " + mixinClass);
    }

    private static Set<String> mixinsIn(Path config) throws IOException {
        Set<String> names = new HashSet<>();
        Matcher matcher = Pattern.compile("\"(\\w+Mixin)\"").matcher(Files.readString(config));
        while (matcher.find()) {
            names.add(matcher.group(1));
        }
        return names;
    }

    private static ClassNode parse(byte[] bytes) {
        ClassNode node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        return node;
    }
}
