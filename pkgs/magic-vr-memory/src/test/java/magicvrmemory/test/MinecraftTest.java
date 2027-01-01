package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;
import static magicvrmemory.test.Checks.checkClass;
import static magicvrmemory.test.Checks.checkField;
import static magicvrmemory.test.Checks.checkMethod;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import magicvrmemory.core.Names;
import magicvrmemory.core.PathChars;
import magicvrmemory.patch.LazyResourcePaths;
import net.minecraft.resources.ResourceLocation;
import net.minecraft.server.packs.PathPackResources;
import net.minecraft.server.packs.resources.IoSupplier;

/**
 * Plain main runner against the real Minecraft and NeoForge classes. No game, no JUnit. Exit code 1 when any check
 * fails. Takes the temp dir as args[0]; the jar under test comes from system property magicvrmemory.testJar.
 */
public final class MinecraftTest {
    public static void main(String[] args) throws Exception {
        Path tmp = Path.of(args.length > 0 ? args[0] : "build/test-tmp");
        Files.createDirectories(tmp);

        lazyPathTests(tmp);
        pathCharTests();
        nameTests();

        Checks.finish();
    }

    private static void pathCharTests() {
        int wrong = 0;
        for (int i = Character.MIN_VALUE; i <= Character.MAX_VALUE; i++) {
            if (PathChars.vanillaAllows((char) i) != ResourceLocation.validPathChar((char) i)) {
                wrong++;
            }
        }
        check("pathChars: every char agrees with Minecraft", wrong == 0);
    }

    // ---- lazy resource paths ---------------------------------------------

    private static void lazyPathTests(Path tmp) throws Exception {
        Path pack = tmp.resolve("pack");
        Path namespace = pack.resolve("assets").resolve("demo");
        Files.createDirectories(namespace.resolve("models/block/deep"));
        Files.writeString(namespace.resolve("models/block/a.json"), "a");
        Files.writeString(namespace.resolve("models/block/deep/b.json"), "bb");
        Files.writeString(namespace.resolve("models/BadName.json"), "x");
        compareListing("lazy: directory", namespace, "demo", List.of("models"), 2);
        compareListing("lazy: missing folder", namespace, "demo", List.of("textures"), 0);

        Path jar = Path.of(System.getProperty("magicvrmemory.testJar"));
        Path root = cpw.mods.jarhandling.SecureJar.from(jar).getRootPath();
        check("lazy: jar root is a union path",
                root.getClass().getName().equals("cpw.mods.niofs.union.UnionPath"));
        try (var namespaces = Files.list(root.resolve("assets"))) {
            for (Path ns : namespaces.toList()) {
                String name = ns.getFileName().toString().replace("/", "");
                try (var types = Files.list(ns)) {
                    for (Path type : types.filter(Files::isDirectory).toList()) {
                        String folder = type.getFileName().toString().replace("/", "");
                        compareListing("lazy: jar " + name + "/" + folder, ns, name, List.of(folder), -1);
                    }
                }
            }
        }
    }

    /** Lists with vanilla PathPackResources.listPath, plain and wrapped, and compares every file's bytes. */
    private static void compareListing(String label, Path namespacePath, String namespace, List<String> folder,
            int expected) throws IOException {
        Map<ResourceLocation, IoSupplier<InputStream>> plain = new HashMap<>();
        Map<ResourceLocation, IoSupplier<InputStream>> lazy = new HashMap<>();
        PathPackResources.listPath(namespace, namespacePath, folder, plain::put);
        PathPackResources.listPath(namespace, namespacePath, folder, LazyResourcePaths.wrap(lazy::put, namespacePath));
        boolean same = plain.keySet().equals(lazy.keySet());
        for (var entry : plain.entrySet()) {
            IoSupplier<InputStream> other = lazy.get(entry.getKey());
            if (other == null) {
                same = false;
                continue;
            }
            try (InputStream a = entry.getValue().get(); InputStream b = other.get()) {
                same &= Arrays.equals(a.readAllBytes(), b.readAllBytes());
            }
        }
        check(label + " (" + plain.size() + " files)", same && (expected < 0 || plain.size() == expected));
    }

    // ---- reflection names (Minecraft owners) -----------------------------

    private static void nameTests() {
        ClassLoader loader = MinecraftTest.class.getClassLoader();
        checkClass(Names.TEXTURE_ATLAS, loader);
        checkClass(Names.SPRITE_CONTENTS, loader);
        checkClass(Names.TITLE_SCREEN, loader);

        checkField(Names.TEXTURE_ATLAS, Names.TEXTURE_ATLAS_SPRITES_FIELD, loader);
        checkField(Names.SPRITE_CONTENTS, Names.SPRITE_CONTENTS_BY_MIP_FIELD, loader);
        checkField(Names.SPRITE_CONTENTS, Names.SPRITE_CONTENTS_ANIMATED_FIELD, loader);

        checkMethod(Names.TEXTURE_ATLAS, Names.TEXTURE_ATLAS_UPLOAD,
                "(Lnet/minecraft/client/renderer/texture/SpriteLoader$Preparations;)V", loader);
        checkMethod(Names.TITLE_SCREEN, Names.TITLE_SCREEN_INIT, "()V", loader);
    }
}
