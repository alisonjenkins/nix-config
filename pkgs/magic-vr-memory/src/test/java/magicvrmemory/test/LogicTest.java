package magicvrmemory.test;

import static magicvrmemory.test.Checks.check;
import static magicvrmemory.test.Checks.checkClass;
import static magicvrmemory.test.Checks.checkField;
import static magicvrmemory.test.Checks.checkMethod;

import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.io.IOException;
import java.net.URISyntaxException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Properties;
import java.util.Set;
import java.util.regex.Pattern;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import magicvrmemory.core.AmalgamModels;
import magicvrmemory.core.ChunkPosHash;
import magicvrmemory.core.LazyMap;
import magicvrmemory.core.MixinTable;
import magicvrmemory.core.MixinTreePlan;
import magicvrmemory.core.MixinTreePlan.Candidate;
import magicvrmemory.core.Names;
import magicvrmemory.core.PathChars;
import magicvrmemory.core.SamplerNames;
import magicvrmemory.core.SpriteMipPlan;
import magicvrmemory.core.Switches;
import magicvrmemory.core.Trusted;
import magicvrmemory.core.WeakPool;
import magicvrmemory.dh.ViewRing;
import magicvrmemory.ftb.ColorCache;
import magicvrmemory.jei.GrindstoneBottoms;
import magicvrmemory.jei.LazyStackList;

/**
 * Plain main runner against compile-only stubs for Minecraft. No game, no JUnit. Exit code 1 when any check fails.
 * Takes the temp dir as args[0] and reads mixins.json from system property magicvrmemory.resources.
 */
public final class LogicTest {
    public static void main(String[] args) throws Exception {
        Path tmp = Path.of(args.length > 0 ? args[0] : "build/test-tmp");
        Files.createDirectories(tmp);

        spriteTests();
        switchTests(tmp);
        pathCharTests();
        colorCacheTests();
        viewRingTests();
        mixinTableTests();
        mixinTreeTests();
        poolTests();
        lazyStackTests();
        lazyMapTests();
        nameTests();
        trustedTests();
        chunkPosHashTests();
        samplerNameTests();
        amalgamModelTests();

        Checks.finish();
    }

    // ---- Amalgam Lib's models ---------------------------------------------

    private static void amalgamModelTests() {
        check("amalgamModels: names the model of a file",
                AmalgamModels.modelPath("models/amalgam/thaumonomicon.json").equals("amalgam/thaumonomicon"));
        check("amalgamModels: names the model of a file in a subfolder",
                AmalgamModels.modelPath("models/amalgam/a/b.json").equals("amalgam/a/b"));

        // ModernFix's map: it lists only block and item models, and loads any model on get.
        List<String> loaded = new ArrayList<>();
        Map<String, String> models = new HashMap<>(Map.of("block", "block model")) {
            @Override
            public String get(Object key) {
                loaded.add((String) key);
                return key.equals("gone") ? null : key + " model";
            }

            @Override
            public Set<Map.Entry<String, String>> entrySet() {
                throw new AssertionError("walks the map");
            }
        };
        Map<String, String> kept = new HashMap<>();
        AmalgamModels.forEachNamed(models, List.of("a", "gone", "b"), kept::put);
        check("amalgamModels: hands over models that the map doesn't list",
                kept.equals(Map.of("a", "a model", "b", "b model")));
        check("amalgamModels: loads nothing else", loaded.equals(List.of("a", "gone", "b")));

        check("amalgamModels: silent when it worked", AmalgamModels.warning("0.3.0", true) == null);
        check("amalgamModels: warns when the call was not found", AmalgamModels.warning("0.3.0", false) != null);
        check("amalgamModels: warns about an untested version, and names it",
                AmalgamModels.warning("0.3.1", false).contains("0.3.1"));
    }

    // ---- chunk position hash ---------------------------------------------

    private static void chunkPosHashTests() {
        int[] samples = {0, 1, -1, 31, -31, 1000, -1000, 1875000, -1875000, Integer.MAX_VALUE, Integer.MIN_VALUE};
        boolean same = true;
        for (int x : samples) {
            for (int z : samples) {
                same &= ChunkPosHash.of(x, z) == Objects.hash(x, z);
            }
        }
        check("hash: equals Objects.hash, also for negative and overflowing positions", same);

        boolean sameOnManyThreads = new java.util.Random(1).longs(200_000).parallel().allMatch(position -> {
            int x = (int) position;
            int z = (int) (position >> 32);
            return ChunkPosHash.of(x, z) == Objects.hash(x, z);
        });
        check("hash: equals Objects.hash for random positions on many threads", sameOnManyThreads);
    }

    // ---- sampler names ---------------------------------------------------

    private static void samplerNameTests() {
        String[] vanilla = SamplerNames.atLeast(12);
        check("sampler: slot 0", vanilla[0].equals("Sampler0"));
        check("sampler: slot 11", vanilla[11].equals("Sampler11"));
        check("sampler: names are built once", SamplerNames.atLeast(12) == vanilla);
        String[] more = SamplerNames.atLeast(32);
        check("sampler: grows when a mod raises the count", more.length == 32 && more[31].equals("Sampler31"));
    }

    // ---- trusted access --------------------------------------------------

    /** java.lang is not opened to this test, like sponge-mixin's transformer package in game. */
    private static void trustedTests() throws Exception {
        boolean refused = false;
        try {
            String.class.getDeclaredField("value").setAccessible(true);
        } catch (RuntimeException expected) {
            refused = true;
        }
        check("trusted: plain reflection is refused here", refused);
        String text = new String("abc".toCharArray());
        check("trusted: reads a private field", ((byte[]) Trusted.read(String.class, "value", text)).length == 3);
        check("trusted: calls a private method", Trusted.invoke(String.class, "isLatin1", text).equals(true));
        check("trusted: calls a static method",
                Trusted.invoke(Thread.class, "currentCarrierThread", null) == Thread.currentThread());
        check("trusted: reads a static field", Trusted.readStatic(String.class, "COMPACT_STRINGS").equals(true));
        Trusted.write(String.class, "value", text, new byte[] {'x', 'y', 'z'});
        check("trusted: writes a final field", text.equals("xyz"));
        boolean wrongType = false;
        try {
            Trusted.write(String.class, "value", text, "not bytes");
        } catch (ReflectiveOperationException expected) {
            wrongType = true;
        }
        check("trusted: refuses a wrong type", wrongType && text.equals("xyz"));
    }

    // ---- sprite mip plan -------------------------------------------------

    private static void spriteTests() {
        Object l0 = new Object();
        Object l1 = new Object();
        Object l2 = new Object();
        Object l3 = new Object();

        check("sprite: plain static sprite closes levels 1..n",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {l0, l1, l2, l3}).equals(List.of(1, 2, 3)));
        check("sprite: animated sprite left alone",
                SpriteMipPlan.levelsToClose(true, true, new Object[] {l0, l1, l2}).isEmpty());
        check("sprite: non-plain class left alone",
                SpriteMipPlan.levelsToClose(false, false, new Object[] {l0, l1}).isEmpty());
        check("sprite: single level nothing to close",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {l0}).isEmpty());
        check("sprite: null array nothing to close",
                SpriteMipPlan.levelsToClose(true, false, null).isEmpty());
        check("sprite: null level 0 nothing to close",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {null, l1}).isEmpty());
        check("sprite: level 0 is never in the result",
                !SpriteMipPlan.levelsToClose(true, false, new Object[] {l0, l0, l1}).contains(0));
        check("sprite: entry identical to level 0 is not closed",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {l0, l1, l0}).equals(List.of(1)));
        check("sprite: duplicate entry closed once",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {l0, l1, l1, l2}).equals(List.of(1, 3)));
        check("sprite: null entries skipped",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {l0, null, l2}).equals(List.of(2)));
        check("sprite: equal but distinct objects are not deduped by equals",
                SpriteMipPlan.levelsToClose(true, false, new Object[] {l0, new String("a"), new String("a")})
                        .equals(List.of(1, 2)));
        check("sprite: bytesOf is w*h*components",
                SpriteMipPlan.bytesOf(16, 8, 4) == 512L);
        check("sprite: bytesOf does not overflow int",
                SpriteMipPlan.bytesOf(65536, 65536, 4) == 17179869184L);
    }

    // ---- switches --------------------------------------------------------

    private static void switchTests(Path tmp) throws IOException {
        Path missing = tmp.resolve("does-not-exist.properties");
        Properties none = Switches.readFile(missing);
        check("switch: missing file reads as empty", none.isEmpty());

        Switches defaults = Switches.resolve(none, Collections.emptyMap());
        check("switch: default spriteMips on", defaults.isOn(Switches.SPRITE_MIPS));
        check("switch: default mixinTrees on", defaults.isOn(Switches.MIXIN_TREES));
        check("switch: default scanData on", defaults.isOn(Switches.SCAN_DATA));
        check("switch: anyOn true by default", defaults.anyOn());
        for (String patch : Switches.PATCHES) {
            check("switch: default " + patch + " on", defaults.isOn(patch));
        }
        check("switch: 39 patches", Switches.PATCHES.length == 39);

        Path file = tmp.resolve("switches.properties");
        Files.writeString(file, "spriteMips=false\nmixinTrees=off\nscanData=yes\n", StandardCharsets.UTF_8);
        Switches fromFile = Switches.resolve(Switches.readFile(file), Collections.emptyMap());
        check("switch: file false disables spriteMips", !fromFile.isOn(Switches.SPRITE_MIPS));
        check("switch: file off disables mixinTrees", !fromFile.isOn(Switches.MIXIN_TREES));
        check("switch: file yes stays on", fromFile.isOn(Switches.SCAN_DATA));

        Map<String, String> sysOff = new HashMap<>();
        sysOff.put("magicvrmemory.spriteMips", "false");
        check("switch: sysprop false overrides default on",
                !Switches.resolve(none, sysOff).isOn(Switches.SPRITE_MIPS));

        Map<String, String> sysOn = new HashMap<>();
        sysOn.put("magicvrmemory.scanData", "true");
        check("switch: sysprop true overrides file false",
                Switches.resolve(Switches.readFile(file), sysOn).isOn(Switches.SCAN_DATA));
        Map<String, String> sysOnOverFile = new HashMap<>();
        sysOnOverFile.put("magicvrmemory.spriteMips", "true");
        check("switch: sysprop true overrides file false for spriteMips",
                Switches.resolve(Switches.readFile(file), sysOnOverFile).isOn(Switches.SPRITE_MIPS));

        check("switch: unknown value means on", Switches.parse("banana"));
        check("switch: parse 0 is off", !Switches.parse("0"));
        check("switch: parse no is off", !Switches.parse(" NO "));
        check("switch: parse null is on", Switches.parse(null));

        Map<String, String> offAll = new HashMap<>();
        for (String patch : Switches.PATCHES) {
            offAll.put("magicvrmemory." + patch, "false");
        }
        Switches allOff = Switches.resolve(none, offAll);
        check("switch: anyOn false when all off", !allOff.anyOn());

        boolean threw = false;
        try {
            defaults.isOn("noSuchPatch");
        } catch (IllegalArgumentException expected) {
            threw = true;
        }
        check("switch: unknown patch name throws", threw);

        Path newFile = tmp.resolve("new-switches.properties");
        Files.writeString(newFile, "dhLight=false\ngeckoDedup=off\njeiFocusLists=no\n", StandardCharsets.UTF_8);
        Switches newOff = Switches.resolve(Switches.readFile(newFile), Collections.emptyMap());
        check("switch: file false disables dhLight", !newOff.isOn(Switches.DH_LIGHT));
        check("switch: file off disables geckoDedup", !newOff.isOn(Switches.GECKO_DEDUP));
        check("switch: file no disables jeiFocusLists", !newOff.isOn(Switches.JEI_FOCUS_LISTS));
        check("switch: unset new switch stays on", newOff.isOn(Switches.OWO_DERIVED_MAPS));
        Switches sysNew = Switches.resolve(none, Map.of("magicvrmemory.owoDerivedMaps", "false"));
        check("switch: sysprop disables owoDerivedMaps", !sysNew.isOn(Switches.OWO_DERIVED_MAPS));
    }

    // ---- mixin tree plan -------------------------------------------------

    private static void mixinTreeTests() {
        Set<String> none = Collections.emptySet();

        // (a) a still-unhandled target keeps the mixin, both name styles.
        Candidate slashTarget = new Candidate("pkg.MixA", "java.lang.Object",
                List.of("net/minecraft/Foo"), false);
        check("tree (a): slash target matches dotted unhandled",
                MixinTreePlan.stubIndices(Set.of("net.minecraft.Foo"), List.of(slashTarget)).isEmpty());
        Candidate dotTarget = new Candidate("pkg.MixB", "java.lang.Object",
                List.of("net.minecraft.Bar"), false);
        check("tree (a): dotted target matches slashed unhandled",
                MixinTreePlan.stubIndices(Set.of("net/minecraft/Bar"), List.of(dotTarget)).isEmpty());

        // Handled target (not in unhandled set) is stubbed.
        check("tree: handled leaf mixin is stubbed",
                MixinTreePlan.stubIndices(none, List.of(dotTarget)).equals(List.of(0)));

        // (b) accessor kept.
        Candidate accessor = new Candidate("pkg.Acc", "java.lang.Object",
                List.of("net.minecraft.Baz"), true);
        check("tree (b): accessor kept", MixinTreePlan.stubIndices(none, List.of(accessor)).isEmpty());

        // (c) parent and child in a hierarchy both kept.
        Candidate parent = new Candidate("pkg.Parent", "java.lang.Object",
                List.of("net.minecraft.P"), false);
        Candidate child = new Candidate("pkg.Child", "pkg.Parent",
                List.of("net.minecraft.C"), false);
        Candidate unrelated = new Candidate("pkg.Other", "java.lang.Object",
                List.of("net.minecraft.O"), false);
        check("tree (c): parent and child kept, unrelated stubbed",
                MixinTreePlan.stubIndices(none, List.of(parent, child, unrelated)).equals(List.of(2)));
        check("tree (c): lone parent with no child present is stubbed",
                MixinTreePlan.stubIndices(none, List.of(parent, unrelated)).equals(List.of(0, 1)));

        // Empty targets are never stubbed.
        Candidate noTargets = new Candidate("pkg.Empty", "java.lang.Object", List.of(), false);
        check("tree: empty targets kept", MixinTreePlan.stubIndices(none, List.of(noTargets)).isEmpty());

        // All conditions clear: stubbed.
        check("tree: all clear stubbed",
                MixinTreePlan.stubIndices(Set.of("net.minecraft.Other"), List.of(dotTarget)).equals(List.of(0)));

        check("tree: dotted() normalises slashes", MixinTreePlan.dotted("a/b/C").equals("a.b.C"));
    }

    // ---- mixin table and mixins.json -------------------------------------

    private static void pathCharTests() {
        int wrong = 0;
        for (int i = Character.MIN_VALUE; i <= Character.MAX_VALUE; i++) {
            char c = (char) i;
            if (PathChars.vanillaAllows(c) != ("_-/.abcdefghijklmnopqrstuvwxyz0123456789".indexOf(c) >= 0)) {
                wrong++;
            }
        }
        check("pathChars: every char agrees with vanilla", wrong == 0);
    }

    private static void colorCacheTests() {
        ColorCache<Integer> cache = new ColorCache<>();
        check("ftbColors: nothing stored for 0", cache.get(0) == null);
        java.util.Random random = new java.util.Random(1);
        int wrong = 0;
        int hits = 0;
        for (int i = 0; i < 1_000_000; i++) {
            int packed = random.nextInt(4) == 0 ? random.nextInt() : random.nextInt(500) * 0x010203;
            Integer known = cache.get(packed);
            if (known == null) {
                cache.put(packed, packed);
            } else {
                hits++;
                wrong += known == packed ? 0 : 1;
            }
        }
        check("ftbColors: a hit is always the same colour", wrong == 0);
        check("ftbColors: repeated colours hit", hits > 500_000);
        check("ftbColors: pack keeps the four parts apart", ColorCache.pack(0x12, 0x34, 0x56, 0xFF) == 0xFF123456);
    }

    private static void viewRingTests() throws InterruptedException {
        java.util.ArrayDeque<Integer> plain = new java.util.ArrayDeque<>();
        java.util.concurrent.ConcurrentLinkedQueue<Integer> shared = new java.util.concurrent.ConcurrentLinkedQueue<>();
        java.util.Random random = new java.util.Random(2);
        int wrong = 0;
        for (int i = 0; i < 100_000; i++) {
            if (plain.size() < 60 && random.nextBoolean()) {
                plain.add(i);
                ViewRing.give(shared, i);
            } else {
                wrong += java.util.Objects.equals(plain.poll(), ViewRing.take(shared)) ? 0 : 1;
            }
        }
        check("dhColumnViews: same order as the plain queue", wrong == 0);
        check("dhColumnViews: the shared queue stays unused", shared.isEmpty());
        while (ViewRing.take(shared) != null) {
            plain.poll();
        }
        for (int i = 0; i < 200; i++) {
            ViewRing.give(shared, i);
        }
        check("dhColumnViews: extra items go to the shared queue", shared.size() == 136);
        Object[] other = new Object[1];
        Thread thread = new Thread(() -> other[0] = ViewRing.take(shared));
        thread.start();
        thread.join();
        check("dhColumnViews: another thread gets those", Integer.valueOf(64).equals(other[0]));
        Set<Object> seen = new java.util.HashSet<>();
        for (Object item = ViewRing.take(shared); item != null; item = ViewRing.take(shared)) {
            seen.add(item);
        }
        check("dhColumnViews: every item comes back once", seen.size() == 199);
    }

    private static void mixinTableTests() throws IOException, URISyntaxException {
        check("table: SpriteMipsMixin is vanilla", MixinTable.entry("SpriteMipsMixin") != null
                && MixinTable.entry("SpriteMipsMixin").modId() == null);
        check("table: unknown name returns null", MixinTable.entry("NoSuchMixin") == null);
        for (String simple : MixinTable.names()) {
            MixinTable.Entry entry = MixinTable.entry(simple);
            for (String patch : entry.switches()) {
                check("table: " + simple + " switch " + patch + " is a known patch",
                        List.of(Switches.PATCHES).contains(patch));
            }
        }
        check("table: 49 mixin classes listed", MixinTable.names().size() == 49);

        Path resources = Path.of(System.getProperty("magicvrmemory.resources"));
        JsonObject json = JsonParser.parseString(Files.readString(
                resources.resolve("magicvrmemory.mixins.json"), StandardCharsets.UTF_8)).getAsJsonObject();
        List<String> listed = new java.util.ArrayList<>();
        for (String list : List.of("client", "mixins")) {
            for (JsonElement element : json.getAsJsonArray(list)) {
                String name = element.getAsString();
                listed.add(name.substring(name.lastIndexOf('.') + 1));
            }
        }
        check("json: no duplicates", Set.copyOf(listed).size() == listed.size());
        check("json: every entry is in MixinTable", MixinTable.names().containsAll(listed));
        check("json: every MixinTable name is listed", Set.copyOf(listed).equals(MixinTable.names()));
        check("json: required is false", !json.get("required").getAsBoolean());
        check("json: injector defaultRequire is 0",
                json.getAsJsonObject("injectors").get("defaultRequire").getAsInt() == 0);

        // The compiled classes directory that holds MixinTable.
        Path classes = Path.of(MixinTable.class.getProtectionDomain().getCodeSource().getLocation().toURI())
                .resolve("magicvrmemory/mixin");
        Set<String> compiled;
        try (Stream<Path> walk = Files.walk(classes)) {
            compiled = walk.filter(p -> p.toString().endsWith(".class") && !p.toString().contains("$"))
                    .map(p -> p.getFileName().toString().replace(".class", ""))
                    .collect(Collectors.toSet());
        }
        check("json: every compiled mixin class is listed", Set.copyOf(listed).containsAll(compiled));

        Path root = classes.getParent().getParent();
        for (JsonElement element : json.getAsJsonArray("mixins")) {
            String name = "magicvrmemory/mixin/" + element.getAsString().replace('.', '/');
            check("json: shared " + element.getAsString() + " uses no client class",
                    clientClassUsers(root, name).isEmpty());
        }
        check("json: the plugin uses no client class",
                clientClassUsers(root, "magicvrmemory/plugin/MagicVrMemoryPlugin").isEmpty());
        check("json: the client class check finds one that does",
                !clientClassUsers(root, "magicvrmemory/mixin/TitleScreenMixin").isEmpty());
    }

    /** Follows this mod's own classes from start and returns those that name a client-only Minecraft class. */
    private static Set<String> clientClassUsers(Path root, String start) throws IOException {
        Pattern own = Pattern.compile("magicvrmemory/[\\w/$]+");
        Pattern clientClass = Pattern.compile("(net/minecraft/client|com/mojang/blaze3d)/\\w");
        Set<String> seen = new java.util.HashSet<>();
        Set<String> users = new java.util.HashSet<>();
        java.util.ArrayDeque<String> todo = new java.util.ArrayDeque<>(List.of(start));
        while (!todo.isEmpty()) {
            String name = todo.pop();
            Path file = root.resolve(name + ".class");
            if (!seen.add(name) || !Files.exists(file)) {
                continue;
            }
            String bytes = Files.readString(file, StandardCharsets.ISO_8859_1);
            if (clientClass.matcher(bytes).find()) {
                users.add(name);
            }
            own.matcher(bytes).results().forEach(match -> todo.add(match.group()));
        }
        return users;
    }

    // ---- pools and JEI helpers -------------------------------------------

    private static void poolTests() {
        WeakPool<String> pool = new WeakPool<>();
        String a = pool.intern(new String("x"));
        String b = pool.intern(new String("x"));
        check("pool: equal values intern to one instance", a == b);
        check("pool: interned value keeps its content", a.equals("x"));
        List<String> bottom = List.of("", "");
        List<String> shared = GrindstoneBottoms.sharedIfEmpty(bottom, "", String::isEmpty);
        check("grindstone: all empty gives equal shared list", shared.equals(List.of("", "")));
        List<String> mixed = List.of("", "x");
        check("grindstone: non-empty bottom returns the original instance",
                GrindstoneBottoms.sharedIfEmpty(mixed, "", String::isEmpty) == mixed);
    }

    /** Stacks are strings: empty is "", item is the string, count 1, patch is the string. */
    private static final LazyStackList.Codec<String, String, String> STRING_CODEC = new LazyStackList.Codec<>() {
        @Override public boolean isEmpty(String stack) { return stack.isEmpty(); }
        @Override public String item(String stack) { return stack; }
        @Override public int count(String stack) { return 1; }
        @Override public String patch(String stack) { return stack; }
        @Override public String build(String item, int count, String patch) { return item; }
        @Override public String empty() { return ""; }
        @Override public boolean same(String rebuilt, String original) { return rebuilt.equals(original); }
    };

    private static void lazyStackTests() {
        List<String> input = List.of("a", "", "b");
        List<String> compacted = LazyStackList.compact(input, STRING_CODEC);
        check("lazy: compacted list keeps size", compacted.size() == 3);
        check("lazy: compacted list keeps order",
                compacted.get(0).equals("a") && compacted.get(1).isEmpty() && compacted.get(2).equals("b"));
        check("lazy: compacted list is not the input", compacted != input);

        LazyStackList.Codec<String, String, String> mismatched = new LazyStackList.Codec<>() {
            @Override public boolean isEmpty(String stack) { return stack.isEmpty(); }
            @Override public String item(String stack) { return stack; }
            @Override public int count(String stack) { return 1; }
            @Override public String patch(String stack) { return stack; }
            @Override public String build(String item, int count, String patch) { return item + "!"; }
            @Override public String empty() { return ""; }
            @Override public boolean same(String rebuilt, String original) { return false; }
        };
        List<String> fallback = LazyStackList.compact(input, mismatched);
        check("lazy: rebuild mismatch returns the original list", fallback == input);
    }

    // ---- map that works values out on demand -----------------------------

    private static void lazyMapTests() {
        List<String> asked = new ArrayList<>();
        List<Throwable> failures = new ArrayList<>();
        Map<String, String> map = new LazyMap<>(key -> {
            asked.add(key);
            if (key.equals("bad")) {
                throw new IllegalStateException(key);
            }
            return key.equals("none") ? null : key + "!";
        }, failures::add);
        check("lazy map: nothing worked out up front", asked.isEmpty() && map.isEmpty());
        check("lazy map: works a value out when asked", "a!".equals(map.get("a")));
        check("lazy map: second read gives the same object", map.get("a") == map.get("a"));
        check("lazy map: a null result reads as missing", map.get("none") == null && map.get("none") == null);
        check("lazy map: a failure reads as missing", map.get("bad") == null && map.get("bad") == null);
        check("lazy map: a failure is reported once", failures.size() == 1);
        check("lazy map: each key worked out once", asked.equals(List.of("a", "none", "bad")));
        check("lazy map: holds only the values found", map.equals(Map.of("a", "a!")));
    }

    // ---- reflection names (non-Minecraft owners) -------------------------

    private static void nameTests() {
        ClassLoader loader = LogicTest.class.getClassLoader();
        List<String> classes = List.of(
                Names.MIXIN_CONFIG, Names.MIXIN_CONFIG_CLASS, Names.MIXIN_INFO, Names.MIXIN_STATE,
                Names.MOD_LIST, Names.MOD_FILE_SCAN_DATA);
        for (String name : classes) {
            checkClass(name, loader);
        }

        checkField(Names.MIXIN_CONFIG, Names.MIXIN_CONFIG_ALL_FIELD, loader);
        checkField(Names.MIXIN_CONFIG_CLASS, Names.MIXIN_CONFIG_MAPPING_FIELD, loader);
        checkField(Names.MIXIN_STATE, Names.MIXIN_STATE_CLASS_NODE_FIELD, loader);

        checkMethod(Names.MIXIN_CONFIG, Names.MIXIN_CONFIG_GET, null, loader);
        checkMethod(Names.MIXIN_CONFIG_CLASS, Names.MIXIN_CONFIG_UNHANDLED, null, loader);
        checkMethod(Names.MIXIN_INFO, Names.MIXIN_INFO_GET_STATE, null, loader);
        checkMethod(Names.MIXIN_INFO, Names.MIXIN_INFO_GET_CLASS_NAME, null, loader);
        checkMethod(Names.MIXIN_INFO, Names.MIXIN_INFO_GET_TARGETS, null, loader);
        checkMethod(Names.MIXIN_INFO, Names.MIXIN_INFO_IS_ACCESSOR, null, loader);
        checkMethod(Names.MIXIN_STATE, Names.MIXIN_STATE_GET_CLASS_NODE, null, loader);
        checkMethod(Names.MOD_LIST, Names.MOD_LIST_GET, null, loader);
        checkMethod(Names.MOD_LIST, Names.MOD_LIST_ALL_SCAN_DATA, null, loader);
        checkMethod(Names.MOD_FILE_SCAN_DATA, Names.MOD_FILE_SCAN_DATA_GET_CLASSES, null, loader);

        checkMethod(Names.DH_BLOCK_RENDER_REGISTRY, Names.DH_REGISTER_BLOCK_STATE, null, loader);
        checkField(Names.DH_TEXTURE_CACHE, Names.DH_TEXTURES_FIELD, loader);
        checkMethod(Names.DH_LIGHT_STACK, "<init>", "()V", loader);
        checkMethod(Names.GECKO_ADAPTER, Names.GECKO_DESERIALIZE, null, loader);
        checkMethod(Names.JEI_ANVIL, Names.JEI_ANVIL_ENCHANTED, null, loader);
        checkMethod(Names.JEI_GRINDSTONE, Names.JEI_GRINDSTONE_DISENCHANT, null, loader);
        checkMethod(Names.JEI_GRINDSTONE_RECIPE, "<init>",
                "(Ljava/util/List;Ljava/util/List;Ljava/util/List;IILnet/minecraft/resources/ResourceLocation;)V", loader);
        checkMethod(Names.JEI_STARTER, Names.JEI_STARTER_START, "()V", loader);
        checkMethod(Names.JEI_NORMALIZED, Names.JEI_NORMALIZED_CREATE, null, loader);
        checkField(Names.JEI_TYPED, Names.JEI_TYPED_CACHE_FIELD, loader);
        checkMethod(Names.JEI_SUPPLIER_BUILDER, Names.JEI_SUPPLIER_BUILD, null, loader);
        checkField(Names.JEI_FOCUS_SLOT, Names.JEI_FOCUS_SLOT_INGREDIENTS_FIELD, loader);
        checkField(Names.OWO_DERIVED_MAP, Names.OWO_DERIVED_BASE_FIELD, loader);
        checkField(Names.OWO_DERIVED_MAP, Names.OWO_DERIVED_DELEGATE_FIELD, loader);
        checkMethod(Names.OWO_DERIVED_MAP, Names.OWO_DERIVED_DERIVE, null, loader);
        checkMethod(Names.OWO_DERIVED_MAP, Names.OWO_DERIVED_KEY_SET, null, loader);
        checkMethod(Names.OWO_DERIVED_MAP, Names.OWO_DERIVED_GET, null, loader);
    }
}
