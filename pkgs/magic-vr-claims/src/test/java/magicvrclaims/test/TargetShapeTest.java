package magicvrclaims.test;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipFile;
import magicvrclaims.plugin.DecorationShapes;
import magicvrclaims.plugin.TargetShape;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.AnnotationNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;

/**
 * Arguments: name of the shapes, mixin config, classes directory, and the mod's jar.
 * Checks every mixin's target in the jar, and that a changed target is noticed.
 * Without a jar, only checks that the config, the mixin classes and the shapes name the same mixins.
 */
public final class TargetShapeTest {
    private static final Map<String, Map<String, List<TargetShape.Call>>> SHAPES = Map.of(
            "tinkerer", TargetShape.EXPECTED,
            "amalgam", DecorationShapes.AMALGAM_LIB,
            "decoration", DecorationShapes.THAUMIC_DECORATION);

    public static void main(String[] args) throws IOException {
        Map<String, List<TargetShape.Call>> expected = SHAPES.get(args[0]);
        Path config = Path.of(args[1]);
        Set<String> listed = mixinsIn(config);
        if (!listed.equals(expected.keySet())) {
            throw new AssertionError(config + " lists " + listed + ", shapes are for " + expected.keySet());
        }
        Path mixins = Path.of(args[2], packageIn(config).replace('.', '/'));
        for (String mixin : listed) {
            targetOf(mixins.resolve(mixin + ".class"));
        }
        if (args.length == 3) {
            return;
        }
        try (ZipFile jar = new ZipFile(args[3])) {
            for (String mixin : listed) {
                String targetName = targetOf(mixins.resolve(mixin + ".class"));
                byte[] target = jar.getInputStream(jar.getEntry(targetName + ".class")).readAllBytes();
                String mismatch = TargetShape.mismatch(expected, mixin, parse(target));
                if (mismatch != null) {
                    throw new AssertionError(mixin + " no longer fits " + targetName + ": " + mismatch);
                }
                for (TargetShape.Call call : expected.get(mixin)) {
                    expectNoticed(expected, mixin, withoutOneCall(parse(target), call), "a missing call to " + call.name());
                    expectNoticed(expected, mixin, withoutMethod(parse(target), call), "a missing method " + call.method());
                }
            }
        }
    }

    private static void expectNoticed(Map<String, List<TargetShape.Call>> expected, String mixin, ClassNode changed,
            String change) {
        if (TargetShape.mismatch(expected, mixin, changed) == null) {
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
                // One pair: the class as "value", or its name as "targets" when it can't be on the classpath.
                return switch (((List<?>) annotation.values.get(1)).get(0)) {
                    case Type type -> type.getInternalName();
                    case Object name -> name.toString().replace('.', '/');
                };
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

    private static String packageIn(Path config) throws IOException {
        Matcher matcher = Pattern.compile("\"package\": \"([\\w.]+)\"").matcher(Files.readString(config));
        if (!matcher.find()) {
            throw new AssertionError("no package in " + config);
        }
        return matcher.group(1);
    }

    private static ClassNode parse(byte[] bytes) {
        ClassNode node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        return node;
    }
}
