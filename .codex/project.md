# rtsp2storage

- Preserve the use of Alpine's `ffmpeg` package, the recording script,
  the Asia/Tokyo timezone, and Docker Compose services during template updates.
- Keep the shared `.dockerignore` managed by repo-template. The recording
  script is `src/entrypoint.sh`. Keep the development Dockerfile under `docker/`.
- Release workflows use `DOCKERHUB_TOKEN` for Docker Hub. Do not change
  repository secrets during a template update.
- Before `actionlint`, install the pinned queue-compatible build with
  `bash .github/scripts/install-actionlint.sh`, then run
  `export PATH="$PWD/.tools/bin:$PATH"` and `hash -r` from the repository root.
  Follow [the version, prerequisites, and verification procedure](../docs/actionlint.md).
- Run unfiltered `actionlint` over all workflows,
  `shellcheck src/entrypoint.sh .github/scripts/*.sh`,
  `sh -n src/entrypoint.sh`, `bash -n .github/scripts/*.sh`,
  `docker compose config --quiet`, and `git diff --check`.
- Verify Docker builds with `docker buildx build --check .`, then a local image
  build and an `ffmpeg -version` smoke test with `--network none`. Never push an image as verification.
