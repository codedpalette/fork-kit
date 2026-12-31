# fork-kit

Shared machinery for keeping GitHub forks of open-source projects in sync, and a Claude Code
skill that drives it.

A fork made with this kit has a trunk that holds upstream plus our patches, without
upstream's CI. Changes for upstream branch from upstream's default branch, so
their PRs stay clean. Changes that stay in the fork branch from the trunk. A scheduled workflow
merges each upstream release into the trunk, and a release workflow publishes the fork's own
versioned releases.

| Part | Where | Job |
|---|---|---|
| The `fork` skill | `skills/fork/` | Classifies a fork request, creates and adopts forks, guides daily work |
| Detection hook | `hooks/hooks.json`, `scripts/detect-fork.sh` | Tells a fresh agent session to load the skill inside a fork |
| Reusable workflows | `.github/workflows/sync.yml`, `release.yml` | Sync upstream into the trunk, publish releases |
| Secret distribution | `.github/workflows/distribute-secret.yml` | Copies `SYNC_TOKEN` from this repository into each fork |
| Kit releases | `.github/workflows/kit-release.yml`, `bin/kit-version` | Releases each merge into `main` and moves the major tag |
| Audit skill | `skills/kit-audit/` | Audits plans and diffs for the kit against the security rules |
| Version scripts | `bin/` | Find upstream's release, the base version and the next fork version |

## Set up on a machine

The repository is a Claude Code plugin and its own marketplace. The token and the workflows
live on GitHub, so a machine needs only the plugin.

1. Install `git`, `gh`, `jq` and `yq`, then run `gh auth login`.
2. Install the plugin:

   ```bash
   claude plugin marketplace add codedpalette/fork-kit
   claude plugin install fork-kit@fork-kit
   ```

3. Turn on auto-update for the marketplace: in Claude Code, open `/plugin`, then
   Marketplaces, then `fork-kit`, then "Enable auto-update". Claude Code turns it off by
   default for marketplaces outside Anthropic.
4. Make sure that it works. In a clone of any fork made with the kit, start a new Claude Code
   session and ask "what kind of repository is this?". The answer names the fork's trunk.

The plugin has the skill `fork-kit:fork` and a `SessionStart` hook. In a repository with
`.github/fork.yml` on its default branch, the hook tells a fresh session to load the skill.

### Updates

`plugin.json` has no `version` field, so every commit on `main` is a new plugin version. With
auto-update on, each machine downloads it in the background, up to 10 minutes after the first
message of a session. `/reload-plugins` or a new session loads it. Without auto-update, run
`claude plugin update fork-kit@fork-kit`.

Because every commit on `main` reaches every machine, change the skill on a branch and merge
it when it works.

## Set up from scratch for another GitHub account

1. Copy this repository into your account as a public repository named `fork-kit`. The skill
   looks for `<your login>/fork-kit` by default.
2. Create a fine-grained personal access token at
   <https://github.com/settings/personal-access-tokens/new>:
   - Resource owner: your account
   - Expiration: the longest that the form offers
   - Repository access: Only select repositories, with every fork made with the kit. Not the
     kit itself, and nothing else.
   - Repository permissions: Contents, Workflows, Secrets and Environments set to read and
     write. Nothing else.
3. Store it in your copy of the kit. Paste the token at the prompt, not on the command line,
   so that it stays out of your shell history:

   ```bash
   gh secret set SYNC_TOKEN -R <your login>/fork-kit
   ```

4. Turn on immutable releases, so that no one can move or delete a published `vX.Y.Z`
   tag. Block branches named `v*`, because GitHub can pick such a branch instead of a major tag. Then tag the
   first release by hand. Run this in a clone of your copy:

   ```bash
   repo=<your login>/fork-kit
   gh api -X PUT "repos/$repo/immutable-releases"
   gh api -X POST "repos/$repo/rulesets" --input - <<'JSON'
   {"name": "no v* branches: they could shadow the v* tags", "target": "branch", "enforcement": "active",
    "conditions": {"ref_name": {"include": ["refs/heads/v*"], "exclude": []}},
    "rules": [{"type": "creation"}]}
   JSON
   git tag v1.0.0 && git tag -f v1 && git push origin v1.0.0 && git push -f origin v1
   gh release create v1.0.0 -R "$repo" --title v1.0.0 --notes "First release."
   ```

5. Do the steps of "Set up on a machine", with `<your login>/fork-kit` as the marketplace.
   The skill finds your copy of the kit through your GitHub login.

Use your own copy rather than calling `codedpalette/fork-kit` from your forks. The owner of a
kit can move its `v1` tag and change its `main`. Every fork that calls the kit runs that code
in the job that holds the fork's `SYNC_TOKEN`. Every machine with the plugin and auto-update
runs that code too, in Claude Code sessions. If you call someone else's kit anyway, set
`kit` to a full commit SHA, and install the plugin without auto-update.

The token needs Workflows write because the fork's own `.github/workflows` files change with
each kit update, and the built-in `GITHUB_TOKEN` cannot push those. It needs Secrets and
Environments write only for the distribution workflow.

Keep the token to the forks only. A leaked token then reaches nothing but the forks: not
your other repositories, and not the kit, whose `main` and `v1` reach every machine and
every fork. The cost is one manual step per new fork, because GitHub has no API to change a
token's repositories. The skill tells you at the right moment to add the fork to the token.

## Rotate the token

GitHub emails you 7 days before the token expires. Then regenerate it at
<https://github.com/settings/personal-access-tokens>. Store the new value with
`gh secret set SYNC_TOKEN -R <kit repo>`, then copy it into every fork:

```bash
gh workflow run distribute-secret.yml -R <kit repo> -f repo=all
```

## fork.yml

Each persistent fork holds `.github/fork.yml` on its trunk. Schema 1:

| Key | Meaning |
|---|---|
| `schema` | Version of this contract. For a fork that is behind, the skill proposes an upgrade. |
| `kit` | Version tag of the kit. A major tag such as `v1` follows every `1.x.y` release. A full version such as `v1.4.0`, or a full commit SHA, pins one release. The `uses:` lines of the `fork-*` workflows then need the same ref. Branch names are refused, so a branch cannot stand in for the tag. |
| `kit-repo` | The kit repository, for example `codedpalette/fork-kit` |
| `upstream` | `owner/name` of the upstream repository |
| `mirror` | Upstream's default branch. The fork keeps no copy of it. |
| `trunk` | The fork's default branch: upstream plus the fork's patches |
| `node` | Default Node version for verify and build. If `engines.node` in the `package.json` of the code sets a minimum inside it, such as `>=22.12.0` for `22`, the workflows use the default from that minimum up. If `engines.node` needs a newer Node, they use the lowest newer major version that fits. They never use an older Node than the default. Without `engines.node`, they use the default. An alias such as `lts/*` is never compared with `engines.node`. |
| `sync.source` | How upstream marks a release: `release` or `tag`, or `tip`. With `tip`, sync merges the upstream branch and nothing releases automatically. |
| `sync.tag-prefix` | Text before the version in upstream's release tags, for example `release-` in `release-1.2.3`. The fork's versions leave it out: `1.2.3-patched.1`. Empty for plain tags such as `1.2.3` or `v1.2.3`. |
| `sync.verify` | Command that must pass before a sync pushes, and on every PR into the trunk. The skill copies it from upstream's CI. |
| `release.suffix` | Release version is `<upstream base>-<suffix>.<N>` |
| `release.build` | Command that builds the files to release. It also runs, as its own step, after verify in each sync and on every PR into the trunk, so a failed build stops the sync push. |
| `release.version-file` | File whose `.version` is the base, only for `source: tip`. Without that file or field, the base is the UTC date of the newest upstream commit in the trunk, as `YYYY.M.D` (for example `2026.1.5-patched.1`). |
| `release.stamp` | Map of file to `jq` filter, applied at build time and never committed. `$version` holds the release version. The sync applies it too, before its build, with the version that the release will publish. The PR check applies it with `0.0.0-<suffix>.1`. |
| `release.assets` | Files attached to the GitHub Release, for tools that download release assets |
| `release.commit` | Paths force-added into a commit that is pushed only as the release tag, for git-URL installs |

## Limits

The workflows set up only Node. For a project in another language, `verify` and `build` run
with the toolchains that the GitHub runner image preinstalls, at unpinned versions. The skill
warns about this before it creates or adopts such a fork.

The workflows read a new Node version only from `engines.node`. If upstream needs a newer Node
but does not say so there, verify fails and the sync pushes nothing. Then change `node` in
`fork.yml` by hand.

## How changes reach the forks

Each PR merged into `main` is a release. `kit-release.yml` picks the version from the commit
prefixes since the last release and publishes a GitHub Release for it. Then it moves the major
tag, for example `v1`, to the same commit.

| Commits since the last release | Version | Reaches the forks |
|---|---|---|
| A `!` before the colon (`feat!:`), or a `BREAKING CHANGE:` line | `v2.0.0`, new tag `v2` | A PR from each fork's next sync that moves the fork to `v2` |
| At least one `feat:` | `v1.5.0`, `v1` moves | On the next run of every fork on `v1` |
| Anything else | `v1.4.1`, `v1` moves | The same |
| Skill or hook changes | as above | Through plugin auto-update, on every machine |

A breaking change also needs the templates in `skills/fork/templates` to call the new major
tag, and an entry in `CHANGELOG.md` that says what a fork must change. The release fails
without the templates. A fork that closes the major PR stays on the old major tag, and the
sync asks again only for the next one.

## Security rules for the workflows

- Upstream's own GitHub workflows never run with the fork's secrets. GitHub runs the workflow
  files of the default branch and of every pushed commit, so the trunk holds only the fork's
  `fork-*` workflows: `bin/merge-upstream` removes upstream's whole `.github` from every merge
  and restores only the fork's own files, `bin/strip-upstream-ci` removes it from `sync/<ref>`
  branches, and upstream's default branch is never pushed to the fork.
- `SYNC_TOKEN` lives in each fork's `fork-sync` environment, which only the trunk can use, so
  a workflow on any other branch cannot read it.
- Upstream's workflows still run on the branches pushed for upstream PRs, and a workflow
  can raise its own `GITHUB_TOKEN` to write access. So in each fork, rulesets let only admins
  push to the trunk or create tags, and immutable releases lock each release's assets.
  Releases are published with `SYNC_TOKEN`, whose owner is an admin.
- A second ruleset lets a PR into the trunk merge only after `fork-check.yml` ran the verify
  and build commands. Its job holds no secrets and only read access. The same check fails a PR that
  would leave any `.github` file on the trunk other than `fork.yml` and `fork-*` workflows,
  for example a branch cut from upstream's newer code. Direct pushes by admins skip it. The
  check guards against mistakes, not against a hostile PR author: a PR that edits
  `fork-check.yml` or `kit-repo` can pass its own check. Your merge stays the real gate.
- `SYNC_TOKEN` is present only in jobs that run `git` and `gh`. The sync's `merge` job runs
  upstream's install, tests and build without it, and a separate `push` job holds it. A compromised
  upstream dependency therefore has no token to steal.
- The `actions/checkout` steps in jobs without the token use `persist-credentials: false`.
- Third-party actions are pinned to full commit SHAs, and Dependabot updates the pins.
- Only `kit-release.yml` writes the kit's `v*` tags, on each push to `main`, which takes only
  PRs with green CI. Immutable releases keep each published `vX.Y.Z` tag fixed. The major
  tags move, so the owner is the only one with write access to the kit. The kit has no
  other collaborator, no deploy key and no other workflow with `contents: write`.
- The sync offers a new major version only in a PR that GitHub Actions opened from the fork
  itself. A PR from someone else's fork with the same branch name does not count.
- `test/check-isolation` tests these rules on every push, and the headers of `sync.yml` and
  `release.yml` explain them to anyone who edits them.
- The release's `build` job runs upstream's build with read access only and hands the files
  over as an artifact. A separate `publish` job holds the token and runs no upstream code,
  because a step can plant a fake `gh` or environment variables for later steps of its job.

## Development

```bash
brew install bats-core shellcheck actionlint yq
bats test/
shellcheck bin/* scripts/*.sh test/check-isolation
actionlint
```

Start each commit message with a Conventional Commits prefix such as `fix:` or `feat:`: the
release reads them.
