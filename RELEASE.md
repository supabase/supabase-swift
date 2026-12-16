# Release-Please Setup

This project uses [release-please](https://github.com/googleapis/release-please) to automate version management and package publishing.

## How it works

1. **Commit messages** follow the [Conventional Commits](https://www.conventionalcommits.org/) specification
2. **Release-please** analyzes commits and determines the next version number
3. **GitHub Actions** automatically creates release PRs and publishes releases

## Commit Message Format

```
<type>[optional scope]: <description>

[optional body]

[optional footer(s)]
```

### Types

- `feat`: A new feature (triggers minor version bump)
- `fix`: A bug fix (triggers patch version bump)
- `docs`: Documentation only changes
- `style`: Changes that do not affect the meaning of the code
- `refactor`: A code change that neither fixes a bug nor adds a feature
- `perf`: A code change that improves performance
- `test`: Adding missing tests or correcting existing tests
- `chore`: Changes to the build process or auxiliary tools

### Breaking Changes

Add `BREAKING CHANGE:` in the footer or use `!` after the type to trigger a major version bump:

```
feat!: remove deprecated API
```

or

```
feat: add new feature

BREAKING CHANGE: This removes the old API
```

## Release Process

### Automated Release Flow

1. **Push commits** to `main` branch with conventional commit messages
2. **Release-please** analyzes commits and creates a release PR when needed
3. **Review and merge** the release PR to trigger the actual release:
   - Version is updated in every file listed in `extra-files` in `release-please-config.json`:
     both `Version.swift` files, and the copyable install snippets in `README.md`, `RELEASE.md`,
     and `V3_MIGRATION.md` (inside the HTML comment blocks that mark the version). Do not write
     the marker text in prose in these files: release-please would rewrite the versions after it
   - `CHANGELOG.md` is updated
   - Git tag is created (e.g., `v2.33.0`)
   - GitHub release is created as a draft. `typegen-binaries.yml` attaches the typegen binaries to
     it and then publishes it (see "Releasing the typegen binary")

### Release Branches

Release-please also supports `release/*` branches for managing releases from feature branches if needed.

`release/v2` ships v2 patch releases while `main` moves toward v3. Release-please finds the
last release of a branch from that branch's Git history: the newest release PR or release tag it
can reach. It reads `.release-please-manifest.json` only when the history has no release. Tags
from `release/v2` are not in the history of `main`, so a `release/v2` release does not change
what release-please on `main` treats as the last release. Copying the manifest version from
`release/v2` to `main` does not change it either.

To set the next version of `main`, set `release-as` in `release-please-config.json`. Remove it
after that release ships, or each later release PR keeps that version. The first v3 alpha used
`release-as`; later alphas continue from the `v3.0.0-alpha.1` tag on `main`. To start the betas,
set `prerelease-type` to `beta` and `release-as` to `3.0.0-beta.1`.

## Retrying a Release

`release.yml` runs only after a successful `CI` run on a push to `main`, `release/*`, or `v3`.
There is no manual trigger: a manual run would skip the CI gate. If a Release run fails, open that
run in the Actions tab and click "Re-run jobs". The rerun keeps the CI result that started it.

For a release from `main`, if a typegen job fails, the release stays a draft. Its tag exists, so
Swift Package Manager already resolves the version, but the release page and the binary downloads
appear only when the release is published. Click "Re-run failed jobs", not "Re-run all jobs": the
rerun attaches the binaries and publishes the release. A full rerun starts release-please again,
which does not create the release a second time, so the typegen jobs are skipped and the release
stays a draft. Do not run `typegen-binaries.yml` by hand with the tag unless the tag's commit is the
head of `main`, and then select `main` as the ref. A run dispatched from another branch fails the
signer check. A dispatched run signs the head of `main`: when that is the tag's commit, CLIs with
`@supabase/typegen` 0.7.0 or later use its binaries, and otherwise they build the release from
source. A published asset cannot be replaced. A release from `release/v2` is published at once; its
typegen jobs fail because v2 has no `tools/supabase-typegen`, and a rerun does not help.

## Configuration Files

- `release-please-config.json`: Release-please configuration
- `.release-please-manifest.json`: Current version tracking
- `.github/workflows/release.yml`: GitHub Actions workflow

## Releasing the typegen binary

`supabase gen types --lang swift` runs `supabase-typegen`. Supabase CLI versions that bundle
`@supabase/typegen` 0.7.0 or later download the release binaries and verify them before they run
them (supabase/sdk SDK-3042 and SDK-3304). Supabase CLI 3.3.0 and later with `@supabase/typegen`
0.4.0 to 0.6.x build it from supabase-swift's source and do not use the release binaries.
Supabase CLI 3.2.0 and earlier download them without a check. Each release carries prebuilt
binaries: `supabase-typegen-macos-universal.tar.gz` (arm64 and x86_64) and
`supabase-typegen-linux-x86_64.tar.gz` (Swift runtime linked statically). Each archive holds only
the `supabase-typegen` executable. Next to them, each release carries `SHA256SUMS`, and each
archive has a GitHub build provenance attestation. Releases after `v3.0.0-alpha.4` also carry that
attestation as a Sigstore bundle for each archive, `<archive>.sigstore.json`, so a client can fetch
it from the release download URL instead of the attestations API. Before the upload, the workflow
checks each bundle against the signer
`https://github.com/supabase/supabase-swift/.github/workflows/typegen-binaries.yml@refs/heads/main`.
To check an archive by hand with the same signer:

```bash
gh attestation verify supabase-typegen-linux-x86_64.tar.gz --repo supabase/supabase-swift \
  --bundle supabase-typegen-linux-x86_64.tar.gz.sigstore.json \
  --cert-identity https://github.com/supabase/supabase-swift/.github/workflows/typegen-binaries.yml@refs/heads/main \
  --cert-oidc-issuer https://token.actions.githubusercontent.com
```

`v3.0.0-alpha.4` has no bundle assets. For that release, leave out the `--bundle` line, and `gh`
fetches the attestation from the attestations API.

`.github/workflows/typegen-binaries.yml` builds
them, and `release.yml` calls it with the tag each time release-please creates a release. The
macOS binary is built on a GitHub-hosted runner, so each build starts in a fresh VM. A pull request
that touches `tools/supabase-typegen` or that workflow runs the same build without a tag: it checks
the binaries and keeps them as workflow artifacts, and changes no release.

With immutable releases on, GitHub does not let a published release get new assets.
release-please therefore creates each release from `main` as a draft, and the workflow publishes it
as its last step, after the upload. `release-please-config.json` sets `draft` and
`force-tag-creation` together: GitHub creates no tag for a draft until it is published, and
release-please ignores a release without a tag when it looks for the last release. Without the
tag, the next release PR would hold every commit since the release before. Until the release is
published, its download URLs return 404. release-please's comment on the release PR links to the
draft's temporary `untagged-…` URL, which also returns 404 after that; open the release from its
tag instead. `release/v2` has its own config without `draft`, so v2 releases are published at once
and carry no typegen binaries.

The workflow uploads only to a draft. It stops with an error when the release is already
published, so a published binary is never replaced, even with immutable releases off. On a draft it
replaces assets of the same name, so a rerun after an upload that stopped halfway works. Runs for
the same tag wait for each other, so a second run finds the release published and stops. To attach
the binaries to a draft by hand, run the workflow with the tag (only a tag that contains
`tools/supabase-typegen` builds). A published release cannot change; ship a new release instead.

`supabase-typegen --version` prints the release. The value lives in
`tools/supabase-typegen/Sources/SupabaseTypegen/Version.swift`, which release-please bumps with
`Sources/Helpers/Version.swift`. The workflow fails if the binary's version does not match the tag.
The generated file has no version in it, so the goldens do not change on each release.

Supabase CLI versions with `@supabase/typegen` 0.7.0 or later read the version from the project's
`Package.resolved`, or take a version passed to `--swift-typegen-source`, and download the same URL.
A branch, a commit or a local checkout passed to that option is built from source. They compute the
archive's SHA-256 and fetch `<archive>.sigstore.json` from the release download URL, or, when that
returns 404, every attestation that
`https://api.github.com/repos/supabase/supabase-swift/attestations/sha256:<digest>` holds. The
bundle must verify against the Sigstore public-good trust root, and its certificate must name the
issuer `https://token.actions.githubusercontent.com`, the signer
`https://github.com/supabase/supabase-swift/.github/workflows/typegen-binaries.yml@refs/heads/main`
and the source repository `https://github.com/supabase/supabase-swift`. Its build provenance
statement must list the asset name with the archive's digest. The certificate's source commit
(Source Repository Digest) must be the commit the project pins, or the commit the `v<version>` tag
points at, and the extracted binary's `--version` must print the version. A release without the
archive, without an attestation, or with an attestation of another commit is built from source
instead. Any other failed check stops the run. On Linux, these CLI versions use the archive only
with glibc 2.35 or newer (the `v3.0.0-alpha.4` binary needs `GLIBC_2.35`). So for these CLI versions
the contract also covers the bundle asset name, the workflow file name, the `main` ref it signs
from, the attestation covering each archive by name, the commit it runs on, the glibc the Linux
binary needs, and the `--version` output. Renaming `typegen-binaries.yml`, or calling it from
another ref, makes every released CLI refuse the new binaries. A run of `typegen-binaries.yml`
dispatched by hand runs on the head of `main`, not on the tag's commit. When the two commits differ,
released CLIs build that release from source instead of using its binaries; when the tag's commit is
the head of `main`, they use the binaries. To recover a failed run, click "Re-run failed jobs",
which keeps the tag's commit. Dispatch the workflow by hand only when the tag's commit is the head
of `main`, and select `main` as the ref. Building the Linux binary on a newer glibc makes released
CLIs fail on systems with glibc 2.35 to that version, so raise it only together with the driver's
minimum.

Supabase CLI 3.2.0 and earlier (supabase/sdk#264) read the supabase-swift version from the
project's `Package.resolved` and download
`https://github.com/supabase/supabase-swift/releases/download/v<version>/<asset>` themselves,
without a checksum check. They take the macOS archive on darwin arm64 and x64, and the Linux one on
linux x64. They extract the entry named `supabase-typegen`. So the asset names, the `v<version>`
tag, and one `supabase-typegen` file at the archive root are a contract with those released CLI
versions. Change none of them: a released CLI cannot follow the change.

When the download is not possible, those CLI versions fall back to `supabase-typegen` on the
`PATH`. Users install it like this (the README has the same steps):

<!-- x-release-please-start-version -->
```bash
VERSION=3.0.0-alpha.4 # the supabase-swift version the project uses
ASSET=supabase-typegen-macos-universal.tar.gz # or supabase-typegen-linux-x86_64.tar.gz
URL="https://github.com/supabase/supabase-swift/releases/download/v$VERSION"
TMP=$(mktemp -d)
curl -fsSL -o "$TMP/$ASSET" "$URL/$ASSET" -o "$TMP/SHA256SUMS" "$URL/SHA256SUMS"
mkdir -p ~/.local/bin
# Optional, with the GitHub CLI: uncomment to also check the build provenance before tar runs.
# gh attestation verify "$TMP/$ASSET" --repo supabase/supabase-swift \
#   --signer-workflow supabase/supabase-swift/.github/workflows/typegen-binaries.yml &&
(cd "$TMP" && if command -v sha256sum >/dev/null; then sha256sum --ignore-missing -c SHA256SUMS
  else shasum -a 256 --ignore-missing -c SHA256SUMS; fi) &&
  tar -xzf "$TMP/$ASSET" -C ~/.local/bin &&
  ~/.local/bin/supabase-typegen --version
```
<!-- x-release-please-end -->

The checksum tool (`sha256sum`, or `shasum` on macOS) checks the archive against the release's
`SHA256SUMS` before `tar` extracts it. That catches a damaged download, but `SHA256SUMS` comes from
the same release, so it cannot catch someone who replaces both files. The build provenance can:
uncomment the two `gh attestation verify` lines to check that this repository's typegen release
workflow built the archive. The attestation does not name the release version, so check that the
last line prints the version you asked for. Releases up to 3.0.0-alpha.3 have checksums but no
attestation.

