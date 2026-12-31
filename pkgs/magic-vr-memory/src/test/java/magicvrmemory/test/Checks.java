package magicvrmemory.test;

import java.io.IOException;
import java.io.InputStream;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.tree.ClassNode;

/** Shared pass/fail counter and reflection-name checks for the plain runners. */
final class Checks {
    private static int passed;
    private static int failed;

    private Checks() {
    }

    static void check(String label, boolean ok) {
        if (ok) {
            passed++;
            System.out.println("PASS " + label);
        } else {
            failed++;
            System.out.println("FAIL " + label);
        }
    }

    /** Prints the totals and exits 1 when any check failed. */
    static void finish() {
        System.out.println("passed=" + passed + " failed=" + failed);
        if (failed > 0) {
            System.exit(1);
        }
    }

    static void checkClass(String name, ClassLoader loader) {
        boolean ok;
        try {
            Class.forName(name, false, loader);
            ok = true;
        } catch (ClassNotFoundException | LinkageError e) {
            ok = false;
            System.out.println("  class not found: " + name + " " + e);
        }
        check("name: class resolves " + name, ok);
    }

    /** Reads class bytes with ASM and checks names and descriptors without linking the class. */
    static ClassNode load(String cls, ClassLoader loader) throws IOException {
        String resource = cls.replace('.', '/') + ".class";
        try (InputStream in = loader.getResourceAsStream(resource)) {
            if (in == null) {
                throw new IOException("no class bytes for " + cls);
            }
            ClassNode node = new ClassNode();
            new ClassReader(in.readAllBytes()).accept(node, ClassReader.SKIP_CODE | ClassReader.SKIP_DEBUG);
            return node;
        }
    }

    static void checkField(String cls, String field, ClassLoader loader) {
        boolean ok = false;
        try {
            ok = load(cls, loader).fields.stream().anyMatch(f -> f.name.equals(field));
        } catch (IOException e) {
            System.out.println("  " + e.getMessage());
        }
        if (!ok) {
            System.out.println("  field not found: " + cls + "." + field);
        }
        check("name: field " + cls + "." + field, ok);
    }

    /** descriptor null means any descriptor with that name. */
    static void checkMethod(String cls, String method, String descriptor, ClassLoader loader) {
        boolean ok = false;
        try {
            ok = load(cls, loader).methods.stream().anyMatch(m -> m.name.equals(method)
                    && (descriptor == null || m.desc.equals(descriptor)));
        } catch (IOException e) {
            System.out.println("  " + e.getMessage());
        }
        if (!ok) {
            System.out.println("  method not found: " + cls + "." + method + (descriptor == null ? "" : descriptor));
        }
        check("name: method " + cls + "." + method + (descriptor == null ? "" : descriptor), ok);
    }
}
