# Releasing PlusOne

Once this is set up, an update is: edit, add a changelog entry, push a tag. GitHub
runs the tests, builds the zip and uploads it to CurseForge, and the CurseForge app
offers the update to the whole guild after moderators approve the file.

## One-time setup

### 1. CurseForge project

1. Go to https://authors.curseforge.com and create a project: World of Warcraft, then Addons.
2. Fill it in from `docs/curseforge-page.md`. Use `docs/plusone-avatar-400.png` as the avatar, and add a screenshot of the PlusOne window (Standings or Loot tab) if you have one.
3. Upload `PlusOne-v2.0.1.zip` as the first file. Set the release type to **Release** and the game version to **WoW Forever 1.60.1**, and paste the 2.0.1 and 2.0.0 parts of `CHANGELOG.md` as the changelog.
4. Wait for approval. Moderators work 8:00–15:00 CET, every day.
5. Note the **Project ID** from the "About Project" box on your project page.

### 2. GitHub repo

The repo is https://github.com/martindrakul/plusone. Don't tag 2.0.1, because it went to
CurseForge by hand. The first tag you push is the next version.

### 3. Secrets

On GitHub, open the repo's **Settings > Secrets and variables > Actions**:

- **Secrets** tab: add `CF_API_TOKEN`. Create the token at https://authors.curseforge.com/#/settings/api-tokens.
- **Variables** tab: add `CURSEFORGE_PROJECT_ID` with the number from step 1.

## Every update after that

1. Change the code.
2. Add a section at the top of `CHANGELOG.md`, for example `## 2.1.0`.
3. Commit, tag and push:

```bash
git commit -am "Something new"
git tag v2.1.0
git push && git push --tags
```

The **Release** workflow runs the tests, builds `PlusOne-v2.1.0.zip`, uploads it to
CurseForge for WoW Forever and attaches it to a GitHub release. Use a tag like
`v2.1.0-beta1` to post a beta instead.

Remember that everyone in the guild needs the same major version to stay in sync
(2.x with 2.x), so say so in the changelog when a release changes that.

## Testing locally

```bash
lua5.1 tests/sim.lua .
```

This runs a simulated guild (officers, members, a pug, Gargul) against a fake server:
sync, catching up after being offline, boss-fight lockdowns, Gargul awards and edits,
rolls, the loot log, Add Item, and the windows.
