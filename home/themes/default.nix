{ lib
, pkgs
, ...
}: {
  imports = [
    # ./cava
  ];

  gtk = {
    enable = true;
    # Stylix sets the GTK 4 theme where it themes GTK; elsewhere take HM's new
    # default (null) without its migration warning.
    gtk4.theme = lib.mkDefault null;
    # iconTheme = {
    #   name = "Yaru-magenta-dark";
    #   package = pkgs.yaru-theme;
    # };
    #
    # theme = {
    #   name = "Tokyonight-Dark-B-LB";
    #   package = pkgs.tokyo-night-gtk;
    # };
    #
    # cursorTheme = {
    #   name = "Bibata-Modern-Classic";
    #   package = pkgs.bibata-cursors;
    # };
  };
}
