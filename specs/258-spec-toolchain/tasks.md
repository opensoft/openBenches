# Tasks

- [x] T001 Verify exact versions and failure behavior during the developer base build.
- [x] T002 Complete the full no-cache cascade from the developer base through the installed Python and .NET images and personalized layers.
  - [x] Rebuild the full developer base, both language images and both personalized layers with Docker layer caching disabled.
  - [x] Verify package connectivity and CLI versions, preserve local settings and check each bench is idle before recreation.
  - [x] Check project mounts, Wave startup and the installed versions as the bench user after recreation.
- [x] T003 Refresh global skill content and verify that local rules survive.
- [x] T004 Compare the factory validation runs and document the disposition separately.
