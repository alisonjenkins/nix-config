# home-storage-server-1 ("hss1") NFS facts shared by the server and its
# clients. Exposed as `outputs.lib.homeStorage` (flake-modules/lib.nix).
#
# One place for the values a client must agree with the server on, so the
# export and the mount cannot drift apart:
#   poolFsid           fsid of the /media/storage (mergerfs pool root) export
#   aliGroups          gids of the groups Alison is in on hss1. NFS AUTH_SYS
#                      sends the CLIENT's gid list, so a desktop that mounts
#                      the pool needs the same gids to get the same access.
#   poolClientOptions  NFS mount options a pool client must use
{ }:
{
  # Random per-export fsid. The pool is a fuse.mergerfs union and FUSE shares
  # st_dev across branches, so each export needs its own random fsid or
  # clients get ESTALE (mergerfs docs: remote_filesystems.md). Every client
  # line of the same export path must carry the same fsid.
  poolFsid = "e3fdacb1-c2cf-472d-b686-b53f12e8639f";

  aliGroups = {
    games = 5014;
    movies = 5011;
    music = 5012;
    tv = 5013;
  };

  # lookupcache=none and nordirplus are mandatory on every pool client: the
  # mergerfs + knfsd readdir paging bug otherwise truncates directory listings
  # (see download-server-1/default.nix systemd.mounts and the mergerfs mount
  # options in home-storage-server-1/hardware-configuration.nix).
  poolClientOptions = [
    "nfsvers=4.2"
    "proto=tcp"
    "hard"
    "noatime"
    "lookupcache=none"
    "nordirplus"
    "rsize=1048576"
    "wsize=1048576"
  ];
}
