# OmniRoute

[OmniRoute](https://github.com/cheaper-inference/OmniRoute) service, uses [mise](https://mise.jdx.dev) for dependencies, [fnox](https://github.com/jdx/fnox) for secret handling and [podman](https://github.com/podman-container-tools/podman) + [pitchfork](https://github.com/jdx/pitchfork) for container / daemon management.

## Docs

[DeepWiki](https://deepwiki.com/aguimbao/omniroute)

## Prerequisites

- [mise](https://mise.jdx.dev) / [devcontainers](https://containers.dev/)
- [podman](https://github.com/containers/podman) (+ podman socket active)

Use Nushell for repository scripts, mise tasks and scripted CI steps. Both stacks publish their API, WebSocket and Redis ports only on `127.0.0.1`.

## Usage

### Setup

Use your own `.fnox*local.toml` if needed

> If using Proton Pass pass-cli, you need an authenticated pass-cli session with access to the project vault items. Run `mise run setup-pass-cli` to authenticate.

```nu
# devcontainer
devcontainer up

# no devcontainer
mise trust
mise install

# both
mise run setup-pass-cli  # optional, for Proton Pass authentication
```

### Commands

```nu
# All accept --help

# lint
mise run lint
# fmt
mise run fmt
# test
mise run test
# test ci locally
mise run ci
# bump versions
mise run renovate

# prepare the reviewed image and CLI cache before first startup or upgrade
mise run setup
# up
mise run up
# down
mise run down
```

### Temporary Antigravity integration

Linux x86-64 only. The GHCR image contains the patched router and MCP shim, not Google's binary.
`mise run setup` pulls the pinned release and runs its installer as UID 1000 in a disposable
container. It checks the archive and executable against `agy/launch.nu`. Only setup may write the
CLI cache. Startup verifies it offline before loading secrets. Account homes live in
`/app/data/agy-homes` on the existing application volume. They contain sensitive sign-in state,
not a replacement for the CLI cache. The router and CLI share a UID and filesystem; separate
homes and filtered environment variables do not provide OS isolation.

#### Cutover and rollback

1. Wait for a reviewed release. Verify its GHCR digest and provenance, then update
   `OMNIROUTE_IMAGE` in `.mise/config.orchestration.toml`. The old 1.7.1 image cannot run setup.
   Do not run these commands against an unapproved image. `setup --build` is an optional heavy
   source build requiring Git and Nushell, not a prerequisite for deployment.
2. Before switching, record the previous image digest and configuration. Check for legacy `agy`
   or `antigravity` connections. Stop if any active row is not explicitly ACP: a per-row transport
   overrides the ACP default, including explicit HTTP. Do not silently convert, revive or delete
   old rows. Both stacks restore missing Codex accounts from the same Proton Pass backup, never saved Google refresh tokens. Only production writes the backup.
3. Operator: run `mise run down` without pruning. Preserve a verified, consistent stopped copy of
   both application and Redis volumes, including account homes and the corresponding encryption
   key reference. Confirm recovery is possible before proceeding. Never rely on OAuth export alone.
4. Operator: run `mise run setup`, then `mise run up`. Check health, provisioning, existing
   providers and Redis before routing requests. Setup does not sign in. Only with separate account
   approval use the dashboard's Antigravity ACP sign-in, not token import. Confirm the connection
   has `transport: acp` and its own account home. Offline checks do not establish Google policy
   compliance, subscription access or incremental streaming.
5. On failure, stop without pruning. Preserve failed state. Restore the matched stopped pair to
   fresh volumes, verify integrity, point the previous configuration at them and start the previous
   digest with legacy Google restore disabled. Check health, settings, provider selection and Redis
   before reopening traffic. Never start the old image on migrated state.

#### ACP recovery (offline qualification only)

The disconnected fixture tests a versioned `agyAcp` array alongside Codex and legacy `agy`.
Each entry stores the email, name and Base64-encoded CLI sign-in file, not the home or its history.
Base64 is not encryption. The fixture creates fresh homes and uses the PR's registration helper;
it never replaces an existing home. Live ACP export and restore are not enabled. The current
Proton Pass CLI update uses process arguments, so the writer refuses changes to a backup containing
`agyAcp`. Do not populate that field until secure delivery and a recovery drill are verified.
Only the operator removes legacy `agy` after production cutover.

#### Updating and retiring the backport

[PR #20315](https://github.com/cheaper-inference/OmniRoute/pull/20315) is reconstructed from
immutable commits in `agy/check.nu`. CI verifies the raw diff, scoped tree and reverse application.
`agy/build.nu` packages the patched `runner-base`; do not build `Containerfile` directly. CI runs
`agy/hosted.nu` with synthetic credentials and disconnected runtime fixtures. On publishing refs,
the separate GHCR job checks the saved image ID, pushes it without rebuilding and attests the digest.

- Review Renovate changes. For an OmniRoute release, verify the stock digest's source attestation
  against the peeled release commit; update the rollback reference, source pin and scoped tree
  together. Review dispatch, account handling, OAuth checks, tools and session isolation before
  accepting a new tree. Never track a moving PR head. Review upstream Dockerfile pins with the tree.
- Match the Node builder to upstream. For CLI updates independently verify both SHA-256 values,
  archive size limit and version checks. Never publish the downloaded executable in an image.
- Reassess at PR merge, the first equivalent official release and v4 publication. Do not assume v4
  contains the fix. Check account custody, environment and filesystem access, session separation,
  tool updates, literal prompts, quota behavior, no HTTP fallback and rollback. Once an official
  image passes equivalent checks, switch to its verified digest and remove the temporary source
  build, patches and corresponding Renovate exceptions. Keep CLI verification until replaced.

### Runtime catalog

Edit [runtime/catalog.toml](runtime/catalog.toml) for providers, models, capability overrides
and explicit combos. Use credential names only; keep references in `runtime/fnox.omniroute.toml`.
Both files are mounted read-only. Catalog-only and provider credential-reference changes
run disconnected validation without triggering an image build or release. The next
image build packages the catalog as its standalone default, not the credential references.

After adopting a catalog-aware image, apply changes without rebuilding or running setup:

```nu
mise run validate-catalog
mise run down
mise run up
```

There is no hot reload. The entrypoint validates before fnox and passes that snapshot to
provisioning. Check the logged SHA-256 and provisioning result, not just server health.
Standalone images use the build-time snapshot at `/opt/catalog.toml`. To override it,
mount a file read-only and set `OMNIROUTE_CATALOG` to its container path. Missing or
invalid explicit files fail startup. Revert the file and restart to roll back selections;
this does not reactivate accounts or undo stored overrides.

Each provider has an `id` and optional connection `name` (default `auto`). Use distinct
names for multiple keys. Native API-key providers use `PROVIDER_ID_API_KEY` with optional
numeric suffix, replacing hyphens with underscores. Nonstandard bindings and compatible
endpoint trust changes require review in `catalog.nu` and a new image. Set `manualModels`
only for providers requiring manual registration. Discovery does not select new models.
Use quoted IDs under `[models.<provider>]` with `{}` for native capabilities or set only
`context`, `output`, `efforts`, `vision` and optional `custom.supportsVision` as needed.

### Model publication

`runtime/catalog.toml` feeds OmniRoute’s native visibility allowlist. It is not access control
or a guarantee of current availability: aliases and specialty rows can still appear.
Keep lean mode off to preserve genuine agy effort suffixes. The image disables emergency
fallback and generated thinking tiers. Only the agy ACP backport changes upstream source.

### Optional providers

The OmniRoute fnox profile references the `API_KEY` field of individually shared
Proton Pass items for Kilo, Zylo, Septor, NaraRouter,
Token Harbor and Gonka Broker. Gonka Broker uses a native OpenAI-compatible chat node.
Provisioning only creates nodes when the corresponding key is supplied. Conflicting node IDs, prefixes
or endpoints stop provisioning before that key is sent. Declare compatible models once
under their public prefix in `runtime/catalog.toml`; provisioning derives the internal IDs too.
Zylo's nonstandard catalog is not parsed by this release. Its mapped connections use
manual models instead of discovery. Provisioning only adds missing `custom` rows on
active connections. NaraRouter uses native discovery; existing custom rows are retained.
Only explicitly declared capability fields are reconciled. Removing a declaration
does not delete a persisted override; review retired overrides in the dashboard.
Recheck those selections manually when free plans change. Use Gonka only on a free-only
account: paid deposits can take over when free funds run out. Verify eligibility and
privacy before supplying keys or selecting models.
Run `nu --no-config-file scripts/providers.test.nu` for disconnected provisioning checks.

### Provider allowlist

`providers` is the sole provider allowlist. Before writes, provisioning refuses unexpected active provider removals. To retire a provider, remove its declarations and explicitly include its ID in the top-level `deactivate` array for that restart. Clear the confirmation after verifying deactivation. Unlisted upstream No Auth providers remain automatically blocked and deactivated. The build extracts No Auth IDs from the upstream registry, so missing CLIs and empty rankings cannot hide them from provisioning. These IDs, catalog providers, saved connections and free rankings are combined before excluding the allowed providers from `blockedProviders`. Set `BLOCK_FREE_PROVIDERS = { default = 'false' }` in `runtime/fnox.omniroute.toml` and run `mise run down` then `mise run up` to turn this off: nothing is deactivated or blocked any more and `blockedProviders` is cleared, so every free provider becomes available. Set it back to `'true'` to enforce the allowlist again.
