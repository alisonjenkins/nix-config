{
  lib,
  pkgs,
  ...
}: {
  gtk = {
    enable = true;

    gtk4.theme = lib.mkDefault null;

    iconTheme = {
      name = "Adwaita";
      package = pkgs.adwaita-icon-theme;
    };
  };
}
