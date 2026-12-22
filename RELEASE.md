# Releasing Spotifly

GitHub builds the release. A tag `vX.Y.Z` starts `.github/workflows/release.yml`, which tests,
builds, signs and notarizes that version and leaves it as a draft release. Publishing the draft
starts `.github/workflows/cask.yml`, which points the Homebrew cask at it.

## Steps

1. Give the version its section in `CHANGELOG.md`: a new heading `## [X.Y.Z] - YYYY-MM-DD` below
   `## [Unreleased]`, with the entries under it. Set `MARKETING_VERSION` in the Xcode project to
   the same version, for Debug builds; the release takes its version from the tag. Merge both.
2. Tag the merge and push that one tag:

   ```bash
   git tag vX.Y.Z && git push origin vX.Y.Z
   ```

3. Approve the run under **Actions**. It takes about ten minutes.
4. Open the draft under **Releases**. The notes are the lead of each changelog entry; edit them
   there. Download the zip and try the app.
5. Publish the draft. A minute later `brew upgrade spotifly` has it.

The changelog in `ralph/homebrew-spotifly` is not updated by this. It is written by hand.

With the first release made this way, delete the release `latest` and its tag on both
repositories. They were remade by hand for every version, and would stay on 2.0.3:

```bash
gh release delete latest --cleanup-tag --repo ralph/Spotifly
```

```bash
gh release delete latest --cleanup-tag --repo ralph/homebrew-spotifly
```

If a run fails, use **Re-run failed jobs**. If the version itself needs a fix, delete the draft
and the tag, merge the fix, and tag again. Do not do that once the release is published: take
the next version.

## A build without a release

This does all of it but publishes nothing. The zip is on the run's page for a week:

```bash
gh workflow run Release --repo ralph/Spotifly -f version=2.1.0
```

On a Mac, `release/build.sh` is the same build; its first lines say what it needs. A pull request
that touches `release/` or the workflow gets an unsigned build.

## Setting it up

Two environments hold the secrets, under **Settings → Environments** in `ralph/Spotifly`. An
environment keeps them from every other workflow and branch.

| Environment | Restricted to | Approval |
| --- | --- | --- |
| `release` | branch `main`, tags `v*` | required reviewer |
| `homebrew` | tags `v*` | none: publishing the release was the decision |

| Environment | Secret | What it is |
| --- | --- | --- |
| `release` | `CERTIFICATES_P12` | base64 of the **Developer ID Application** certificate with its key, as `.p12` |
| `release` | `CERTIFICATES_PASSWORD` | the password set when exporting it |
| `release` | `NOTARY_KEY` | base64 of an App Store Connect API key (`.p8`) |
| `release` | `NOTARY_KEY_ID` | that key's Key ID |
| `release` | `NOTARY_ISSUER_ID` | the Issuer ID shown above the keys |
| `homebrew` | `TAP_DEPLOY_KEY` | the private half of a deploy key of `ralph/homebrew-spotifly` that may write |

- **The certificate** is exported from Keychain Access → My Certificates. Two of the same name
  are there: take the one that expires in **2031**. Export it alone.
- **The API key** is made at App Store Connect → Users and Access → Integrations, with the
  Developer role. Apple lets you download it once.
- **The deploy key** is made for this and used for nothing else.

`release/Spotifly.provisionprofile` is no secret: every released app contains it. Without it
macOS does not start an app that uses the keychain group. It is good until 2044, but it names
the certificates it accepts. After a new certificate, archive and export once in Xcode and copy
`Contents/embedded.provisionprofile` out of the exported app.

## What is released

- `Spotifly-X.Y.Z.zip` on `ralph/Spotifly`, which the cask and the website link to.
- arm64 only, the standard with the macOS 27 SDK.
- Signed with Developer ID, with the hardened runtime, notarized and stapled.
- Not sandboxed: a sandboxed app cannot start Spotify's Soloist
  (`plans/done/soloist-playback.md`). Soloist itself is not in the zip; the app downloads it.

## When it goes wrong

- **`Unable to find runner` or no such Xcode**: GitHub retires both. Change `runs-on` and
  `DEVELOPER_DIR` in `test.yml` and `release.yml`.
- **`does not name the certificate this was signed with`**: the wrong certificate was exported,
  or it is new. See the profile above.
- **Apple's answer was Invalid**: Apple's reasons are in the log, right above.
- **The cask did not change**: re-run the Cask workflow from **Actions**.
