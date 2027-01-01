{ stdenvNoCC, lib, fetchurl, unzip, python3, magic-vr-pack-server }:
let
  modsToml = lib.importTOML ./src/main/resources/META-INF/neoforge.mods.toml;
  inherit (lib.head modsToml.mods) version;
  jdk = magic-vr-pack-server.jre;
  inherit (magic-vr-pack-server) neoforgeVersion;

  neoforgeMaven = path: hash: fetchurl {
    url = "https://maven.neoforged.net/releases/${path}";
    inherit hash;
  };
  minecraftMaven = path: hash: fetchurl {
    url = "https://libraries.minecraft.net/${path}";
    inherit hash;
  };

  neoforgeUniversal = neoforgeMaven
    "net/neoforged/neoforge/${neoforgeVersion}/neoforge-${neoforgeVersion}-universal.jar"
    "sha256-p0FLilDDxokKIXlAEKIVSvFdb4nqspKnnylmzoxBjHU=";

  packMod = slug: lib.findSingle (m: m.slug == slug)
    (throw "magic-vr-memory: ${slug} is not in the pack")
    (throw "magic-vr-memory: ${slug} is in the pack twice")
    magic-vr-pack-server.mods;
  modJar = slug: (packMod slug).jar;

  # Amalgam Lib's licence keeps its jar out of this build, so the build can't
  # check amalgamModels against the real class. README.md says what to check.
  testedAmalgamLib = "amalgam_lib-1.21.1-0.3.0.jar";

  # Minecraft's own classes come from ./stubs: signatures only, because the
  # real jars must not be redistributed through the binary cache.
  platformJars = [
    neoforgeUniversal
    (neoforgeMaven "net/neoforged/fancymodloader/loader/4.0.46/loader-4.0.46.jar"
      "sha256-Gvw3IDSkrgGdHDrRjj3KLDs0Zn/Pac9+TlYrmshv8Tk=")
    (neoforgeMaven "net/neoforged/mergetool/2.0.0/mergetool-2.0.0-api.jar"
      "sha256-AmCIEpTYshiv49Zz8ITTdFpVwos1IF0H1eYtfyIgKgA=")
    (neoforgeMaven "net/fabricmc/sponge-mixin/0.16.4+mixin.0.8.7/sponge-mixin-0.16.4+mixin.0.8.7.jar"
      "sha256-khosoGbYLRXSk579XrInVOMI23Sx5CdxMKdmJcNjjf0=")
    (neoforgeMaven "org/ow2/asm/asm/9.10.1/asm-9.10.1.jar"
      "sha256-7YJdEKsTmcjAy2aeaIzwyMgmKbTIOZtYNSto6SyhD8s=")
    (neoforgeMaven "org/ow2/asm/asm-tree/9.10.1/asm-tree-9.10.1.jar"
      "sha256-PfsNW2oQbNQLWyUOOZNfvy+Sf0R3VGpTaaOsYJzwUGs=")
    (minecraftMaven "com/mojang/authlib/6.0.55/authlib-6.0.55.jar"
      "sha256-x2drF2bgblf4KEo7x/EUl2uN+7RnvVn7uURCA8BFqG8=")
    (minecraftMaven "com/mojang/brigadier/1.3.10/brigadier-1.3.10.jar"
      "sha256-yO5BNuR0rHcjyitDLsjRoryI730exXwxS6njPNyD3XU=")
    (minecraftMaven "com/mojang/datafixerupper/8.0.16/datafixerupper-8.0.16.jar"
      "sha256-/8E4vCWWwpF4Gw1eIRzKxR8PI0Xyf8J0LzNc7ffihw0=")
    (minecraftMaven "it/unimi/dsi/fastutil/8.5.12/fastutil-8.5.12.jar"
      "sha256-tVQ+4I0GLVUc8KXJvA+3BYiwOCB5ApukiUH6nJvopdQ=")
    (minecraftMaven "com/google/code/gson/gson/2.10.1/gson-2.10.1.jar"
      "sha256-QkHBSncnw0/uplB+yAExij1KkPBw5FJWgQefuU7kxZM=")
    (minecraftMaven "com/google/guava/guava/32.1.2-jre/guava-32.1.2-jre.jar"
      "sha256-vGXep8/Z5NrPhBnYrw50FlWFfSeIW7NdlD1xh/w6j84=")
    (minecraftMaven "org/apache/logging/log4j/log4j-api/2.22.1/log4j-api-2.22.1.jar"
      "sha256-XXvq5/8V2FFtZRcSHX8Sp5pqwYDfZLX87FXVviEFblM=")
    (minecraftMaven "org/slf4j/slf4j-api/2.0.9/slf4j-api-2.0.9.jar"
      "sha256-CBiTDcjX3rtAMgRhFpHaWOSdQsULb/z9zgLa23w8K2w=")
  ];

  compileJars = platformJars ++ [
    (modJar "distanthorizons")
    (modJar "geckolib")
    (modJar "moreculling")
    (modJar "jei")
    (modJar "owo-lib")
    (modJar "kubejs")
    (modJar "ftb-chunks-forge")
    (modJar "ftb-library-forge")
    (modJar "occultism")
  ];
in
assert lib.assertMsg ((packMod "amalgam-lib").filename == testedAmalgamLib) ''
  magic-vr-memory: amalgamModels was tested with ${testedAmalgamLib}, and the pack has ${(packMod "amalgam-lib").filename}.
  Check it as pkgs/magic-vr-memory/README.md says, then update testedAmalgamLib and AmalgamModels.TESTED_VERSION.
'';
stdenvNoCC.mkDerivation {
  pname = "magic-vr-memory";
  inherit version;

  src = ./.;

  nativeBuildInputs = [ jdk unzip python3 ];

  classpath = lib.concatMapStringsSep ":" toString compileJars;

  buildPhase = ''
    runHook preBuild
    unzip -q -j ${neoforgeUniversal} META-INF/jarjar/mixinextras-neoforge-0.5.5.jar
    unzip -q -j ${modJar "kubejs"} 'META-INF/jarjar/tiny-java-server-*.jar' -d tiny-java-server
    classpath="$PWD/mixinextras-neoforge-0.5.5.jar:$(echo "$PWD"/tiny-java-server/*.jar):$classpath"
    compile() {
      mkdir -p "build/$1"
      find "$2" -name '*.java' | sort > "build/$1.txt"
      javac --release 21 -proc:none -encoding UTF-8 -d "build/$1" -cp "$3" "@build/$1.txt"
    }
    compile stubs stubs "$classpath"
    compile classes src/main/java "build/stubs:$classpath"
    python3 -I pack.py magic-vr-memory.jar build/classes src/main/resources
    runHook postBuild
  '';

  # MinecraftTest and ShapePoolTest need Minecraft classes, so README.md says how
  # to run them by hand.
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    testDir=src/test/java/magicvrmemory/test
    testClasspath="build/classes:build/stubs:$classpath"
    mkdir -p build/tests build/test-tmp
    javac --release 21 -proc:none -encoding UTF-8 -d build/tests -cp "$testClasspath" \
      "$testDir/LogicTest.java" "$testDir/SoftHeapTest.java" "$testDir/Checks.java" \
      "$testDir/DhQuads.java" "$testDir/DhQuadSortTest.java" "$testDir/DhQuadMergeTest.java" \
      "$testDir/MapGridTest.java" "$testDir/TintPositionTest.java" \
      "$testDir/DensitySumTest.java" "$testDir/FluidHookTest.java" \
      "$testDir/SmallGridTest.java" "$testDir/OwoWrapperTest.java" \
      "$testDir/HorizontalLoopTest.java" "$testDir/FakePlane.java" "$testDir/FakeFaces.java" \
      "$testDir/WalkSample.java" "$testDir/WalkOdd.java" \
      "$testDir/NamespaceRulePredicateTest.java"
    java -Dmagicvrmemory.resources=src/main/resources -cp "build/tests:$testClasspath" \
      magicvrmemory.test.LogicTest build/test-tmp
    java -cp "build/tests:$testClasspath" magicvrmemory.test.DhQuadSortTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.DhQuadMergeTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.MapGridTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.TintPositionTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.DensitySumTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.FluidHookTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.NamespaceRulePredicateTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.SmallGridTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.OwoWrapperTest
    java -cp "build/tests:$testClasspath" magicvrmemory.test.HorizontalLoopTest
    java -XX:+UseZGC -XX:+ZGenerational -Xms64m -Xmx7g -XX:SoftMaxHeapSize=3584m \
      -cp "build/tests:$testClasspath" magicvrmemory.test.SoftHeapTest pack
    java -XX:+UseZGC -XX:+ZGenerational -Xmx3g -XX:SoftMaxHeapSize=1g \
      -cp "build/tests:$testClasspath" magicvrmemory.test.SoftHeapTest byhand
    java -XX:+UseZGC -XX:+ZGenerational -Xmx3g \
      -cp "build/tests:$testClasspath" magicvrmemory.test.SoftHeapTest untouched
    java -XX:+UseG1GC -Xmx3g -XX:SoftMaxHeapSize=1g \
      -cp "build/tests:$testClasspath" magicvrmemory.test.SoftHeapTest untouched
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 magic-vr-memory.jar "$out/magic-vr-memory-${version}.jar"
    runHook postInstall
  '';

  dontFixup = true;

  passthru = {
    filename = "magic-vr-memory-${version}.jar";
    # magic-vr-claims compiles against the same jars.
    inherit neoforgeUniversal platformJars;
  };

  meta = {
    description = "NeoForge mod that lowers the magic-vr-pack client's and server's memory use";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
