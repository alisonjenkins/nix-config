{ lib, ... }:
{
  # VR-only games, so the runner treats them as VR before SteamVR is up. For
  # games that also play flat it checks whether SteamVR is running.
  programs.steamCommandRunner.games = lib.genAttrs [
    "348250" # Google Earth VR
    "418650" # Space Pirate Trainer
    "451520" # theBlu: Season 1
    "451980" # The Body VR
    "515020" # The VR Museum of Fine Art
    "517160" # Richie's Plank Experience
    "533970" # Blocks
    "611660" # Fallout 4 VR
    "611670" # Skyrim VR
    "615120" # COMPOUND
    "620980" # Beat Saber
    "1000510" # Marvellous Machine
    "1755100" # The Last Clockwinder
    "2217730" # theBlu
    "2897700" # Arizona Sunshine Remake
    "3391450" # GORN 2
    "3557790" # Vendetta Forever
    "3606610" # Into Black
  ] (_: { game_type = "vr"; });
}
