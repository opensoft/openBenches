# workBenches 1.6.2

This maintenance release improves native Docker setup on Ubuntu in WSL,
adds optional Windows-to-WSL Docker access over SSH, explains blocked choices
in setup, and recovers recognized stopped bench snapshots without modifying
their containers or rollback images. It also repairs missing snapshot records,
keeps linked Git worktrees usable after bench recreation, fixes Grok for
ordinary bench users, and pins OpenSpec and Spec Kit in developer benches.

See [the 1.6.2 release notes](docs/release-1.6.2.md) for the changes, install
command, and qualification requirements. The previous release remains
available in the [1.6.1 release notes](docs/release-1.6.1.md).
