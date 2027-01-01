{ stdenvNoCC, lib, unzip, python3, magic-vr-memory, magic-vr-pack-server }:
let
  modsToml = lib.importTOML ./src/main/resources/META-INF/neoforge.mods.toml;
  inherit (lib.head modsToml.mods) version;
  jdk = magic-vr-pack-server.jre;

  packMod = slug: lib.findSingle (m: m.slug == slug)
    (throw "magic-vr-claims: ${slug} is not in the pack")
    (throw "magic-vr-claims: ${slug} is in the pack twice")
    magic-vr-pack-server.mods;
  modJar = slug: (packMod slug).jar;

  # The claim tests in README.md passed with this version. After an update, run
  # them again before changing it here: the checks below only see the code's shape.
  testedTinkerer = "thaumaturgictinkerer-1.21.1-1.7.0.jar";
  tinkerer = packMod "thaumaturgic-tinkerer";

  compileJars = magic-vr-memory.platformJars ++ map modJar [
    "ftb-chunks-forge"
    "ftb-library-forge"
    "ftb-teams-forge"
    "thaumaturgic-tinkerer"
  ];
in
assert lib.assertMsg (tinkerer.filename == testedTinkerer) ''
  magic-vr-claims: the pack has ${tinkerer.filename}, but the claim checks were tested with ${testedTinkerer}.
  Run the claim tests in pkgs/magic-vr-claims/README.md with the new version, then update testedTinkerer.
'';
stdenvNoCC.mkDerivation {
  pname = "magic-vr-claims";
  inherit version;

  src = ./.;

  nativeBuildInputs = [ jdk unzip python3 ];

  classpath = lib.concatMapStringsSep ":" toString compileJars;

  buildPhase = ''
    runHook preBuild
    unzip -q -j ${magic-vr-memory.neoforgeUniversal} META-INF/jarjar/mixinextras-neoforge-0.5.5.jar
    classpath="$PWD/mixinextras-neoforge-0.5.5.jar:$classpath"
    compile() {
      mkdir -p "build/$1"
      find "$2" -name '*.java' | sort > "build/$1.txt"
      javac --release 21 -proc:none -encoding UTF-8 -d "build/$1" -cp "$3" "@build/$1.txt"
    }
    compile stubs stubs "$classpath"
    compile classes src/main/java "build/stubs:$classpath"
    python3 -I ${../magic-vr-memory/pack.py} magic-vr-claims.jar build/classes src/main/resources
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    compile tests src/test/java "build/classes:build/stubs:$classpath"
    java -cp "build/tests:build/classes:build/stubs:$classpath" magicvrclaims.test.ClaimRuleTest
    java -cp "build/tests:build/classes:build/stubs:$classpath" magicvrclaims.test.TargetShapeTest \
      ${modJar "thaumaturgic-tinkerer"} src/main/resources/magicvrclaims.mixins.json build/classes
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 magic-vr-claims.jar "$out/magic-vr-claims-${version}.jar"
    runHook postInstall
  '';

  dontFixup = true;

  passthru.filename = "magic-vr-claims-${version}.jar";

  meta = {
    description = "NeoForge mod that makes Thaumaturgic Tinkerer items respect FTB Chunks claims";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
