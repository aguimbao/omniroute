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
2. Before switching, record the previous Git revision, image digest and configuration. Check for legacy `agy`
   or `antigravity` connections. Stop if any active row is not explicitly ACP: a per-row transport
   overrides the ACP default, including explicit HTTP. Do not silently convert, revive or delete
   old rows. Verify separately that ACP rows have no stored Google tokens or API keys;
   the provider list masks credentials. Review inactive rows before reactivation. The candidate
   blocks generic Antigravity OAuth sign-in, token imports and direct image requests in ACP mode.
   These guards do not remove previously stored credentials.
   The 2.2.0 backup format is historical. See the connection snapshot migration below before upgrading.
3. Before any new setup or cutover, copy the exact 2.1.0 CLI executable,
   `agy-e869e05af550c882eae13572921ede9384eb605f48c91e2ff8921cec91991237`, from the CLI cache to
   private storage outside that volume and the checkout. Check that the copy's SHA-256 equals the
   digest in its name. A matching version number is not enough. A fresh 2.1.0 setup can no longer
   obtain this binary, so stop if you cannot retain it. Do not prune or remove the CLI cache. This
   release uses a different content-addressed name, so both executables can coexist there.
4. Operator: run `mise run down` without pruning. Preserve a verified, consistent stopped copy of
   both application and Redis volumes, including account homes and the corresponding encryption
   key reference. Confirm recovery is possible before proceeding. Never rely on OAuth export alone.
5. Operator: run `mise run setup`, then `mise run up`. Check health, provisioning, existing
   providers and Redis before routing requests. Setup does not sign in. Only with separate account
   approval use the dashboard's Antigravity ACP sign-in, not token import. Confirm the connection
   has `transport: acp` and its own account home. Offline checks do not establish Google policy
   compliance, subscription access or incremental streaming.
6. On failure, use `pitchfork stop omniroute-app omniroute-redis`, **not** `mise run down`:
   production `down` exports credentials from the fixed application volume. Verify both writers
   stopped. Preserve the failed pair separately and verify those copies before freeing any names.
   Restore the matched pre-upgrade pair into fresh `omniroute-app-data` and `omniroute-redis-data`
   volumes. Never redirect only the daemon mounts: backup must read the same restored volume.
   Verify integrity, restore the previous checkout, catalog, encryption reference and image digest,
   and confirm the CLI cache holds the old executable with the SHA-256 above. If it is missing,
   put the retained copy back under its original name, owned by UID 1000 with mode `0500`, and
   check it again. Then use the previous setup and startup steps: setup only accepts the existing
   file and cannot download it again. Never start the old image on migrated state. Check Redis,
   settings and Codex authentication before reopening traffic or resuming backups; rotated
   credentials may require operator reauthentication.

#### Connection snapshots (requires the matching new image and checkout)

Production `down` stops the writer, exports all Codex and AGY ACP logins (including inactive
accounts) and **replaces** Proton Pass `CONNECTIONS`, even for zero accounts. It verifies
read-back. `down --test` never writes the vault. On `up` both stacks restore that exact
membership before background work. Keep the test stack isolated: sharing renewable logins
can rotate credentials out from under production. Never use real logins in CI.

Sign in or remove accounts in OmniRoute, then use a clean production `down` before `up`.
Production `down` records the SHA-256 of the encrypted snapshot on the stopped volume
only after vault read-back. On an existing production volume `up` consumes that receipt
before restoring; a missing or mismatched receipt stops startup. Production force-restart
is refused. Only an empty volume or an explicitly disposable test stack starts without one.
After a crash preserve the stopped volume pair and vault value, compare membership and
token freshness, and run `down` only if the local state is authoritative. Otherwise recover
the verified pair. Never delete markers or fabricate receipts to bypass recovery.
`CONNECTIONS` is an authenticated AES-256-GCM envelope, not editable JSON. Only ciphertext
is passed to `pass-cli --field`; its size and the item identifiers remain visible in argv.
Protect `STORAGE_ENCRYPTION_KEY` independently. Neither the vault nor a snapshot protects
against rollback to an older valid value. The local argument limit is 120,000 characters;
Proton may impose a smaller field limit. On save or verification failure stay stopped,
preserve the stopped volumes and fix the error before restarting. No live field-size test yet.

Only Codex and AGY CLI/ACP OAuth are supported. Membership is unique by provider and
case-insensitive email. Unsupported OAuth, duplicates, malformed snapshots and incomplete
exports fail closed. Existing ACP sign-ins are verified; changed sign-ins use fresh private
homes, not overwritten files. Each ACP snapshot retains the original connection UUID as
`accountId`, even when recovery creates a different database row. Older snapshots have no
such binding: on a fresh volume, review the new account ID before opting in again.
Removing a connection does not erase its CLI home. Reconciliation is not transactional:
an interrupted OAuth restore leaves `.provision-pending` blocking both export and restart.
Only verified OAuth reconciliation clears it. Later provisioning failures still block
readiness but do not by themselves invalidate the OAuth inventory. A pending marker from
2.3.0 cannot distinguish these cases: treat it as incomplete and review it separately.
Upgrade with a matched checkout and image; the new `down` must verify the stopped state
and write the first receipt before `up` on an existing volume.

First migration: preserve the old vault value, encryption key, image, checkout and stopped
app/Redis pair independently. With the new checkout's exporter and the old app stopped,
produce and verify the first encrypted snapshot before starting the matching new image.
Never start 2.2.0 with the encrypted field; restore the previous field and matched rollback
artifacts together. Do not mix the new `down` with an old `up`.

#### Updating and retiring the backport

[PR #20315](https://github.com/cheaper-inference/OmniRoute/pull/20315) is reconstructed from
immutable commits in `agy/check.nu`. CI verifies the raw diff, scoped tree and reverse application.
`agy/build.nu` packages the patched `runner-base`; do not build `Containerfile` directly. CI runs
`agy/hosted.nu` with synthetic credentials and disconnected runtime fixtures. The migration
fixture seeds the pinned owned 2.1.0 image, restores its stopped app/Redis pair to fresh volumes
and starts that same old digest through standalone Node. This checks data recovery only, not the
old entrypoint, CLI verification or provisioning. On publishing refs, the separate GHCR job checks
the saved image ID, pushes it without rebuilding and attests the digest.

Before every release while 2.1.0 is the rollback target, a separate local recovery gate is
mandatory. Using isolated disposable resources, synthetic data and credentials and no external
network, restore a 2.1.0 app/Redis pair to fresh volumes. Start the owned 2.1.0 digest through its
real entrypoint with the retained old CLI and its pre-upgrade catalog. CLI verification,
provisioning and Redis enforcement must pass. Hosted CI does not cover this gate. A failure or a
missing executable blocks the release.

- Review Renovate changes. For an OmniRoute release, verify the stock digest's source attestation
  against the peeled release commit; update the stock fixture reference, source pin and scoped tree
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

The mounted policy requires 2.2.0. Stop the old stack and run setup before starting either
stack with this checkout. The 2.1.0 validator rejects these tables. Removing them later does
not undo persisted settings. The tagged 2.2.0 image predates the mounted policy; subsequent
builds include it by default, including Codex auto-ping. Obtain traffic approval before startup.

- Sidebar `all` matches the dashboard preset: reset hidden items, sections, labels and ordering.
  Independently disabled features such as Radar remain hidden. Browser pins are untouched.
- Codex CLI matching adds `codex` to the existing list and enables the HTTP runtime profile at startup.
  This is not a PII or per-connection fingerprint-mode change.
- `codexAutoPing = 'all-oauth'` opts in every configured Codex OAuth ID at provisioning,
  after restore. New IDs need another provisioning pass. Only active accounts are polled.
  This enables real quota-consuming requests, including on test stacks with real accounts;
  use only with separate traffic approval. No scheduled wakeups are configured.
  Omitting this declaration later does not turn off already saved account toggles.
- agy auto-ping is off by default. After separate approval, copy the public catalog to
  `runtime/private/catalog.toml` (ignored directory mode 0700, file 0644 for container UID 1000).
  Add only `agyPingAccounts` under `[settings]` using the [synthetic example](agy/policy.toml)
  with reviewed personal trial accounts and billing off. Never put real IDs in tracked files.
  Replace the old `agyPingHomes` setting before upgrading. For each previously approved
  sign-in, verify the CLI identity and use `providerSpecificData.agyAccountId` if present,
  otherwise the connection UUID. Never substitute a home ID or match by email alone.
  The scheduler verifies the current home against the account before quota checks and
  again before sending. Deleting and signing in again creates a new, unenrolled UUID.
  Production validates and mounts this file read-only; tests and image builds use the public
  catalog. An existing private directory requires a matching file. Refresh it after catalog
  changes and recheck eligibility after sign-in or plan changes. Move the directory outside
  the checkout to disable enrollment. Validate and restart to apply changes.
  After provisioning, the native timer checks opted-in active ACP homes every five minutes,
  including idle accounts, subject to CLI backoff. Both Gemini windows must be usable and
  either exactly full. Each check can send one isolated short turn on the first selected
  model discovered for that home, even after an earlier success (up to 288/day per home
  at steady state). No tools, HTTP fallback or immediate retry. Only the ping process
  requests `useG1Credits=false`; this is not a hard output or billing guarantee.
- Global `fill-first` uses native account priority and 24 hours of sliding idle affinity
  (SQLite by default). Check priority ties, provider overrides, key preferences and leases
  before activation. Concurrent OAuth requests and retries can override or evict pins.
- Feature flags enter the server environment before startup. Context and Radar flags
  correct conflicting DB values individually.
- `up` waits for verified provisioning and application health. Keep clients stopped until it
  succeeds: this check does not block the listener or the server's own background services.
  Obtain traffic approval before starting: previously enabled Codex accounts can refresh
  usage immediately, even if provisioning later fails.
  The settings and override pass skips equal writes. Provider secrets are write-only or
  masked, so provisioning still reapplies configured keys and imports enabled catalogs.
  HTTP 429/502/503/504 from per-connection model discovery defer only that import with
  a provider warning. This is not a credential health check. Management errors, malformed
  success responses and unconfirmed settings still fail provisioning.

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

API-key rows are reconciled exactly by provider and name (default: `auto`). Remove both the catalog mapping and its fnox reference to retire a key. An unresolved configured key fails provisioning. Unlisted API-key rows, including manual and inactive rows, are deleted regardless of `BLOCK_FREE_PROVIDERS`.

For other rows, `providers` is the provider allowlist. Provisioning refuses unexpected active provider removals. To retire a provider, remove its declarations and explicitly include its ID in the top-level `deactivate` array for that restart. Clear the confirmation after verifying deactivation. Unlisted upstream No Auth providers remain automatically blocked and deactivated. The build extracts No Auth IDs from the upstream registry, so missing CLIs and empty rankings cannot hide them from provisioning. These IDs, catalog providers, saved connections and free rankings are combined before excluding the allowed providers from `blockedProviders`. Set `BLOCK_FREE_PROVIDERS = { default = 'false' }` in `runtime/fnox.omniroute.toml` and run `mise run down` then `mise run up` to turn this off: provider-level blocking and deactivation stop, but exact key and OAuth reconciliation still run and `blockedProviders` is cleared, so every free provider becomes available. Set it back to `'true'` to enforce the allowlist again.
