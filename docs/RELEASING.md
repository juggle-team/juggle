# Releasing Juggle

For maintainers. How a version of Juggle becomes something people download: a signed, notarised app in a disk image, a Homebrew cask, and updates through [Sparkle](https://sparkle-project.org).

Everything works without any of the secrets below: the release workflow still builds the app, the disk image and the zip, but signs them only "ad hoc" and keeps the GitHub Release a **draft**. Nothing unsigned is ever published as the download, and nothing unpublished is ever offered as an update. Each secret you add turns on its part.

## What a release is

| File (on the GitHub Release) | What it is for |
| --- | --- |
| `Juggle-<version>.dmg` | The download: Juggle.app and a link to Applications. Signed and notarised. |
| `Juggle-<version>.zip` | What Sparkle downloads to update an installed copy. |
| `appcast.xml` | Sparkle's list of updates, with the zip's signature. Only when the Sparkle keys are set. |
| `juggle.rb` | The Homebrew cask, with this version and the disk image's checksum filled in. |

The app is built for Apple silicon and Intel Macs in one (a universal app) and runs on macOS 13 or later, like a build from source.

Who builds what:

- `scripts/bundle.sh` puts Juggle.app together (also used by `install.sh`). It writes the version, the build number, and, only when both are given, Sparkle's feed address and public key into the app's `Info.plist`.
- `scripts/release.sh <version>` builds the app with `bundle.sh`, signs it, notarises and staples it, and makes the disk image, the zip, the appcast and the cask in `dist/`. Run it on a Mac to try a release out; without keys it makes an ad-hoc build.
- `.github/workflows/release.yml` runs `release.sh` with the secrets when a tag `v*` is pushed, and makes the GitHub Release.

## The secrets

Add them in the repository's **Settings › Secrets and variables › Actions › New repository secret**, or with `gh secret set NAME` (it reads the value from standard input, so `gh secret set NAME < file` works).

| Secret | What it is |
| --- | --- |
| `DEVELOPER_ID_CERTIFICATE` | The Developer ID Application certificate and its private key, as a `.p12` file, base64-encoded |
| `DEVELOPER_ID_CERTIFICATE_PASSWORD` | The password the `.p12` was exported with |
| `DEVELOPER_ID_APPLICATION` | The signing identity's name: `Developer ID Application: Your Name (TEAMID)` |
| `APP_STORE_CONNECT_KEY` | An App Store Connect API key (the `AuthKey_<id>.p8` file), base64-encoded, for notarising |
| `APP_STORE_CONNECT_KEY_ID` | That key's Key ID |
| `APP_STORE_CONNECT_ISSUER_ID` | Your team's Issuer ID |
| `SPARKLE_PRIVATE_KEY` | The private key updates are signed with (from Sparkle's `generate_keys`) |
| `SPARKLE_PUBLIC_KEY` | Its public key, which goes into the app |

A release is published only with the first six (signed **and** notarised). The Sparkle pair is separate: without it the release is still published, but that version can't update itself.

### The Developer ID certificate

Needs a paid Apple Developer Program membership, and the Account Holder role to create the certificate.

1. On a Mac, open **Keychain Access › Certificate Assistant › Request a Certificate From a Certificate Authority…**, enter your email, choose **Saved to disk**.
2. At [developer.apple.com/account/resources/certificates](https://developer.apple.com/account/resources/certificates), click **+**, choose **Developer ID Application** (G2 Sub-CA), upload the request, download the certificate and double-click it to add it to your keychain.
3. Its name is the identity: `security find-identity -v -p codesigning` lists it as `Developer ID Application: Your Name (TEAMID)`. That whole text is `DEVELOPER_ID_APPLICATION`.
4. In Keychain Access, under **My Certificates**, select the certificate (with its private key under it), **File › Export Items…**, save as `DeveloperID.p12` with a strong password. The password is `DEVELOPER_ID_CERTIFICATE_PASSWORD`.
5. `base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_CERTIFICATE`, then delete `DeveloperID.p12`.

The workflow puts the certificate in a keychain of its own for the run and deletes it after.

### The App Store Connect API key (notarising)

1. At [appstoreconnect.apple.com](https://appstoreconnect.apple.com), **Users and Access › Integrations › App Store Connect API › Team Keys**, click **+**, name it (say "Juggle notarisation") with the **Developer** role.
2. Download the key (`AuthKey_<id>.p8`). Apple lets you download it only once.
3. `base64 -i AuthKey_<id>.p8 | gh secret set APP_STORE_CONNECT_KEY`. The **Key ID** shown beside it is `APP_STORE_CONNECT_KEY_ID`; the **Issuer ID** above the list is `APP_STORE_CONNECT_ISSUER_ID`.

To try notarising on a Mac: `NOTARY_KEY_PATH=AuthKey_<id>.p8 NOTARY_KEY_ID=… NOTARY_ISSUER_ID=… DEVELOPER_ID_APPLICATION="Developer ID Application: …" bash scripts/release.sh 1.2.0`.

### The Sparkle keys (updates)

1. Build Juggle once (`swift build`): Swift Package Manager downloads Sparkle (the version in `Package.swift`) with its tools, in `.build/artifacts/sparkle/Sparkle/bin`. Go there (or use those of [Sparkle's own release](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0)).
2. Run `./generate_keys`. It makes a key pair, keeps the private key in your login keychain, and prints the public key: that is `SPARKLE_PUBLIC_KEY`.
3. `./generate_keys -x sparkle-private-key.txt` writes the private key to a file. `gh secret set SPARKLE_PRIVATE_KEY < sparkle-private-key.txt`, then delete the file.
4. Keep a backup of the private key somewhere safe (a password manager). Lose it and every installed copy can no longer be updated: a new key means a new download by hand. Anyone who has it can sign an update that installed copies accept.

With both set, the app's feed is `https://github.com/juggle-team/juggle/releases/latest/download/appcast.xml`: the appcast of the newest **published** release. A draft is never "latest", so a build that isn't published is never offered as an update.

## Cutting a release

1. Make sure `main` is green in CI and has what you want to ship.
2. Pick the version (`1.2.0`) and tag that commit: `git tag v1.2.0 && git push origin v1.2.0`.
3. The **Release** workflow runs (Actions tab). It takes a few minutes, most of it waiting for Apple's notary service.
4. If every secret was there (the Sparkle keys too: a release without its `appcast.xml` would become "latest" and break every installed copy's update check), the release is published. If not, it is a draft and the run's summary says why; fix the secrets, delete the draft and the tag (`git push --delete origin v1.2.0`), and tag again.
5. Check the download on a Mac that has never run Juggle: open the disk image, drag Juggle to Applications, open it. It must open without a Gatekeeper warning (`spctl -a -vv /Applications/Juggle.app` says `source=Notarized Developer ID`), and the **Set Up Juggle** window must come up.
6. Publish the cask (below).

To build an existing tag again, run the workflow by hand (**Run workflow**, with the tag).

## Homebrew

The cask's template is `packaging/homebrew/juggle.rb`; each release has it filled in as `juggle.rb`.

Once, make the tap: a public repository `juggle-team/homebrew-tap` with the cask at `Casks/juggle.rb`. Then, for each release:

```bash
git clone https://github.com/juggle-team/homebrew-tap && cd homebrew-tap
gh release download v1.2.0 --repo juggle-team/juggle --pattern juggle.rb --output Casks/juggle.rb --clobber
brew style Casks/juggle.rb && brew audit --cask --online juggle-team/tap/juggle
git commit -am "Juggle 1.2.0" && git push
```

People install it with `brew install --cask juggle-team/tap/juggle`. The cask says `auto_updates true`: after that, Sparkle updates it, and `brew upgrade` leaves it alone.

## The day the first signed release exists

The README must not offer a download before there is one. When the first release is published (signed, notarised, with Sparkle on), change in the same pull request:

- **README, Install:** put the download first: "Download [Juggle](https://github.com/juggle-team/juggle/releases/latest) (the `.dmg`), drag it to Applications and open it; or `brew install --cask juggle-team/tap/juggle`." Say that it needs macOS 13 or later and nothing else (no Xcode tools), and that the **Set Up Juggle** window adds the Claude Code hooks and walks through the desktop app and Chrome. Keep "With Claude Code" and "By hand" as the way to build from source.
- **README, "No server of ours" and Privacy:** they say today that the app makes no connections of its own, which is true while only builds from source exist. Change them to what the release does, checked against it (at most once a day; Sparkle's system profile off):
  - "No server of ours": "No account, no analytics: the app listens only on `127.0.0.1`, and its only connection of its own is the downloaded app asking GitHub whether there is an update, when you allow it. The one other thing it sends goes to Claude, through your own `claude` command, to keep session names current."
  - Privacy: "Juggle only listens on `127.0.0.1` and keeps its list in `~/Library/Application Support/Juggle`. A copy built from source makes no network connections of its own. The signed app you download asks GitHub for its update feed (`appcast.xml`) when you choose **Check for Updates…**, and by itself only if you said yes when it asked; that request carries nothing about your sessions." (Keep the sentence about the `claude` command after it.)
  - Install: "Juggle built this way never starts it" (Sparkle, after building from source) becomes "A copy built from source never starts it".
- **README, Update and remove:** the downloaded app updates itself (or **Check for Updates…** in the menu bar icon's menu). To remove it: quit it and drag it to the Trash (or `brew uninstall --cask juggle`); its hook stays in each Claude Code config folder's `settings.json` until you run `uninstall.sh` from this repository. The Accessibility switch now survives updates (same Developer ID); only builds from source need it turned on again.
- **README:** "Juggle is new (first released in …)" if the date changes; a downloads badge if you like.
- **docs/GUIDE.md:** **Check for Updates…** in the menus, and the question Sparkle asks on the second launch.
- **AGENTS.md:** the download as the first way to install, the build from source as the second, and that a downloaded app is updated by itself, not with `git pull`.
- **The Chrome extension:** the downloaded app carries it inside (`Juggle.app/Contents/Resources/chrome-extension`); **Set Up…** in the Set Up Juggle window copies that folder's path for Chrome's **Load unpacked**. Say so wherever the README tells people to load it from `~/juggle/chrome-extension`.
