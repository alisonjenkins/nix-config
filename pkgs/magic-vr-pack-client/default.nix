{ stdenvNoCC, lib, zip, jq, python3, magic-vr-pack-server, magic-vr-memory, thaumation
, # Prism imports a pack under another name as a separate instance, so a test
  # build can sit beside the one in use.
  packName ? "magic-vr-pack"
}:
let
  server = magic-vr-pack-server;
  inherit (server) version neoforgeVersion minecraftVersion;
  extras = import ../magic-vr-pack-server/extras.nix;

  serverName = "Magic VR Pack";
  serverAddress = "magic.alison-jenkins.com";

  # The server's group selection and disabled list apply here too, so a mod
  # disabled for crashing the server never reaches players either.
  clientEntries = lib.filter (m: m.side != "server") server.mods;

  # The CurseForge launcher fetches CurseForge files itself and refuses
  # foreign URLs, so Modrinth jars ride in overrides/ instead.
  cfMods = lib.filter (m: m.kind == "mod" && m.source == "curseforge") clientEntries;
  modrinthMods = lib.filter (m: m.kind == "mod" && m.source == "modrinth") clientEntries;
  shaderpacks = lib.filter (m: m.kind == "shaderpack") clientEntries;
  defaultShaderpack = lib.findFirst (m: m.slug == "complementary-reimagined")
    (throw "magic-vr-pack-client: complementary-reimagined shaderpack missing") shaderpacks;
  nobleShaderpack = lib.findFirst (m: m.slug == "noble")
    (throw "magic-vr-pack-client: noble shaderpack missing") shaderpacks;

  # MiB. JVM-ARGS.md has the same figure and arguments for other launchers.
  # The soft limit is sized for an 8 GB PC. magic-vr-memory raises it at start
  # on PCs with 16 GB or more, and to 6 GiB for singleplayer on every PC. It
  # treats any other value as set by hand: keep PACK_LIMIT_BYTES in its
  # SoftHeap.java the same.
  heapMiB = 7168;
  jvmArgs = [
    "-XX:+UseZGC"
    "-XX:+ZGenerational"
    "-XX:SoftMaxHeapSize=3584m"
    "-XX:ZUncommitDelay=30"
    "-XX:-UseBASE64Intrinsics"
  ];

  # Prism applies this on import and on every update. On a fresh import the
  # manifest's recommendedRam wins, so both must carry heapMiB.
  instanceCfg = lib.generators.toINI { } {
    General = {
      ConfigVersion = "1.3";
      InstanceType = "OneSix";
      OverrideJavaArgs = true;
      JvmArgs = lib.concatStringsSep " " jvmArgs;
      OverrideMemory = true;
      MinMemAlloc = 512;
      MaxMemAlloc = heapMiB;
    };
  };

  manifest = builtins.toJSON {
    manifestType = "minecraftModpack";
    manifestVersion = 1;
    name = packName;
    inherit version;
    author = "alisonjenkins";
    overrides = "overrides";
    minecraft = {
      version = minecraftVersion;
      modLoaders = [ { id = "neoforge-${neoforgeVersion}"; primary = true; } ];
      recommendedRam = heapMiB;
    };
    files = map (m: { projectID = m.projectID; fileID = m.fileID; required = true; }) cfMods;
  };

  modlistHtml = ''
    <ul>
    ${lib.concatMapStrings (m: "<li>${lib.escapeXML m.title} (${lib.escapeXML m.version})</li>\n")
      (lib.sort (a: b: a.title < b.title) (lib.filter (m: m.kind == "mod") clientEntries))}</ul>
  '';
in
stdenvNoCC.mkDerivation {
  pname = "magic-vr-pack-client";
  inherit version;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;

  nativeBuildInputs = [ zip jq python3 ];

  passAsFile = [ "manifest" "modlistHtml" "instanceCfg" ];
  inherit manifest modlistHtml instanceCfg;

  installPhase = ''
    runHook preInstall

    mkdir -p pack/overrides/mods pack/overrides/shaderpacks pack/overrides/config/defaultoptions
    cd pack

    jq . "$manifestPath" > manifest.json
    cp "$modlistHtmlPath" modlist.html
    cp "$instanceCfgPath" instance.cfg

    ${lib.concatMapStrings (m: ''
      install -m644 "${m.jar}" "overrides/mods/${m.filename}"
    '') modrinthMods}
    ${lib.concatMapStrings (m: ''
      install -m644 "${m.jar}" "overrides/shaderpacks/${m.filename}"
    '') shaderpacks}

    install -m644 ${magic-vr-memory}/${magic-vr-memory.filename} overrides/mods/${magic-vr-memory.filename}
    install -m644 ${thaumation}/${thaumation.filename} overrides/mods/${thaumation.filename}
    # ModernFix loads block and item models on demand instead of keeping them all.
    install -m644 ${./modernfix-mixins.properties} overrides/config/modernfix-mixins.properties

    # Same book as the server, so single-player worlds get it too.
    cp -r ${server}/config/ftbquests overrides/config/
    chmod -R u+w overrides/config/ftbquests
    # Drawings for the Building School quests. KubeJS loads kubejs/assets as a
    # resource pack; gen.py's PICTURE_PATH must match this path.
    python3 -I ${../magic-vr-pack-server/quests/pictures.py} overrides/kubejs/assets/magic_vr_pack/textures/school
    # Same data fixes as the server, for single-player worlds.
    cp -r --no-preserve=mode ${server}/kubejs/data overrides/kubejs/
    # Same L2 Hostility settings as the server, for single-player worlds.
    install -Dm644 ${server}/config/l2configs/l2hostility-server.toml overrides/config/l2configs/l2hostility-server.toml
    # Same Crimson Cult settings as the server, for single-player worlds.
    install -Dm644 ${server}/config/thaumaturge-common.toml overrides/config/thaumaturge-common.toml
    # Must match the server: the KAMI switch decides which items exist.
    install -Dm644 ${server}/config/thaumaturgictinkerer-common.toml overrides/config/thaumaturgictinkerer-common.toml
    # Same sleep settings as the server, for single-player worlds.
    install -Dm644 ${server}/config/betterdays-common.toml overrides/config/betterdays-common.toml

    # Default Options copies config/defaultoptions/* into place only where
    # the player has no file yet, so these survive pack updates.
    python3 -I ${./servers-dat.py} ${lib.escapeShellArg serverName} ${lib.escapeShellArg serverAddress} \
      overrides/config/defaultoptions/servers.dat
    # Vanilla render distance 8 because Distant Horizons draws beyond it;
    # VR needs the frame time. Default Options ignores key lines
    # here and reads them from keybindings.txt.
    install -m644 ${./options.txt} overrides/config/defaultoptions/options.txt
    install -m644 ${./keybindings.txt} overrides/config/defaultoptions/keybindings.txt
    # extra/ mirrors the game directory. Shaders cost too much frame time in
    # VR to start on, so the pack is selected but disabled.
    mkdir -p overrides/config/defaultoptions/extra/config
    # Player-tunable client configs ride in extra/ too, so pack updates keep
    # the player's changes. Keeps LODs behind cave ceilings.
    install -m644 ${./DistantHorizons.toml} overrides/config/defaultoptions/extra/config/DistantHorizons.toml
    # Faster seated-mode mouse-edge turning; partial config, GSON fills the rest.
    install -m644 ${./vivecraft-client-config.json} overrides/config/defaultoptions/extra/config/vivecraft-client-config.json
    # File name matches the mod's own typo ("colered").
    install -m644 ${./colered-crosshair.json} overrides/config/defaultoptions/extra/config/colered-crosshair.json
    # Hides the Auto Refill arrows; refill itself stays on.
    install -Dm644 ${./inventoryprofiles.json} overrides/config/defaultoptions/extra/config/inventoryprofilesnext/inventoryprofiles.json
    # ImmersiveMC only while in VR. Keep both config versions: without them the
    # mod runs its upgrade, fails on the missing colours and resets to defaults.
    install -m644 ${./immersive_mc-client.json} overrides/config/defaultoptions/extra/config/immersive_mc-client.json
    printf 'shaderPack=%s\nenableShaders=false\n' ${lib.escapeShellArg defaultShaderpack.filename} \
      > overrides/config/defaultoptions/extra/config/iris.properties
    # No Iris for 1.21.1 has the dh_hasTexture() that Noble's LOD textures call,
    # so Noble fails to compile with them on.
    mkdir -p overrides/config/defaultoptions/extra/shaderpacks
    printf 'DH_TEXTURES=0\n' \
      > overrides/config/defaultoptions/extra/shaderpacks/${lib.escapeShellArg "${nobleShaderpack.filename}.txt"}

    install -m644 ${./JVM-ARGS.md} JVM-ARGS.md
    install -m644 ${./README.md} README.md

    mkdir -p $out
    # No version in the name: Prism finds the instance to update by zip name,
    # so a versioned one makes a new instance without the player's maps.
    zip -qr "$out/${packName}-client.zip" \
      manifest.json modlist.html instance.cfg JVM-ARGS.md README.md overrides

    runHook postInstall
  '';

  passthru = {
    inherit cfMods modrinthMods shaderpacks;
    omitted = extras.omitted;
  };

  meta = with lib; {
    description = "magic-vr-pack client zip (CurseForge-style manifest.json + overrides/), importable in Prism and the CurseForge launcher";
    license = licenses.unfreeRedistributable;
  };
}
