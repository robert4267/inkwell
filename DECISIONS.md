# Decisions and lessons

## Slice 0
- CI uses `macos-15` with Xcode 16.4 (iOS 18.5 SDK). Apps built with it keep the classic control look, which matches the reference videos better than the newer glass style. Move to a newer image when GitHub retires this one.
- Tests and the device build are separate parallel jobs, so each run finishes sooner.
- There is no Swift compiler on the Windows host. CI is the only proof that code compiles.
- Commits use a GitHub no-reply address because the repository is public. `docs/reference/` stays untracked.
- Persisted raw values and page-file tags are frozen by a test.
