# Changelog

## [2.3.3](https://github.com/aguimbao/omniroute/compare/v2.3.2...v2.3.3) (2027-01-01)


### Bug Fixes

* **router:** upgrade OmniRoute to 3.8.57 and skip banned accounts during ACP quota checks ([#275](https://github.com/aguimbao/omniroute/issues/275)) ([7e7ce8b](https://github.com/aguimbao/omniroute/commit/7e7ce8b1026a296a925f3f1a50706ecd64b64a71))

## [2.3.2](https://github.com/aguimbao/omniroute/compare/v2.3.1...v2.3.2) (2026-12-31)


### Bug Fixes

* **router:** preserve AGY ping enrollment across CLI home replacement ([#272](https://github.com/aguimbao/omniroute/issues/272)) ([84fdf7b](https://github.com/aguimbao/omniroute/commit/84fdf7b72a907d03cb856c0314babfb1674f3724))

## [2.3.1](https://github.com/aguimbao/omniroute/compare/v2.3.0...v2.3.1) (2026-12-31)


### Bug Fixes

* **router:** protect OAuth changes across failed discovery and unclean shutdowns ([#269](https://github.com/aguimbao/omniroute/issues/269)) ([2c201b4](https://github.com/aguimbao/omniroute/commit/2c201b4de7d5263e30ce486ea5eebd0d60b475f7))

## [2.3.0](https://github.com/aguimbao/omniroute/compare/v2.2.0...v2.3.0) (2026-12-28)


### Features

* **router:** reconcile API keys and restore encrypted OAuth snapshots ([#264](https://github.com/aguimbao/omniroute/issues/264)) ([bf18850](https://github.com/aguimbao/omniroute/commit/bf18850a5ee60df5a7f92502f54a476ce4c8430e))

## [2.2.0](https://github.com/aguimbao/omniroute/compare/v2.1.0...v2.2.0) (2026-12-26)


### Features

* **router:** upgrade OmniRoute to 3.8.56 and add opt-in ACP quota checks ([#261](https://github.com/aguimbao/omniroute/issues/261)) ([d1fcf7e](https://github.com/aguimbao/omniroute/commit/d1fcf7e8c4325acefb8a18b03d556a8b65dca0fd))

## [2.1.0](https://github.com/aguimbao/omniroute/compare/v2.0.0...v2.1.0) (2026-12-21)


### Features

* load providers and model selections from a validated runtime catalog ([#249](https://github.com/aguimbao/omniroute/issues/249)) ([308a6d2](https://github.com/aguimbao/omniroute/commit/308a6d26c2b5292739857b09482058acc134a5f4))

## [2.0.0](https://github.com/aguimbao/omniroute/compare/v1.7.2...v2.0.0) (2026-12-21)


### ⚠ BREAKING CHANGES

* Linux AMD64 only. Use mise run setup after updating the release digest.
* **dev-env:** use podman secrets for Proton Pass PAT and derive provider denylist at runtime ([#161](https://github.com/aguimbao/omniroute/issues/161))

### Features

* integrate Antigravity ACP and curate the OmniRoute catalog ([#247](https://github.com/aguimbao/omniroute/issues/247)) ([0de8691](https://github.com/aguimbao/omniroute/commit/0de869121b30e942748a47a45a9142a9d9597194))
* **mise:** add anthropic provider ([#206](https://github.com/aguimbao/omniroute/issues/206)) ([601b47b](https://github.com/aguimbao/omniroute/commit/601b47bea8a49f06745a462972249499858af9e6))
* **mise:** add BLOCK_FREE_PROVIDERS toggle for the provider allowlist ([#210](https://github.com/aguimbao/omniroute/issues/210)) ([13f4fe2](https://github.com/aguimbao/omniroute/commit/13f4fe20b4656cc6a728cd176cff0aa7e75fca7e))
* **mise:** add codex provider ([#191](https://github.com/aguimbao/omniroute/issues/191)) ([5ac6c43](https://github.com/aguimbao/omniroute/commit/5ac6c43456acf1ddbfe96661aeab7a6915a65c80))
* **mise:** back up and restore oauth connections through Proton Pass ([#207](https://github.com/aguimbao/omniroute/issues/207)) ([164d013](https://github.com/aguimbao/omniroute/commit/164d013e4f442e73027b6c1705d416750ea6e387))
* **mise:** provision the curated model catalog through agy ([#218](https://github.com/aguimbao/omniroute/issues/218)) ([e300795](https://github.com/aguimbao/omniroute/commit/e300795b7eb84281764ea51ac41a7629faf12f92))
* **mise:** provision the tokenrouter management key ([#212](https://github.com/aguimbao/omniroute/issues/212)) ([dcd75b8](https://github.com/aguimbao/omniroute/commit/dcd75b8b3e2559909fb1ea5a3186e0bb54bff095))
* **mise:** use the antigravity provider and keep gemini-4 models routable ([#213](https://github.com/aguimbao/omniroute/issues/213)) ([d26f854](https://github.com/aguimbao/omniroute/commit/d26f8549098e204a124e5c93d093783f1c36cc82))


### Bug Fixes

* **dev-env:** gate Proton Pass CLI setup on the credentials feature flag ([#163](https://github.com/aguimbao/omniroute/issues/163)) ([cd967cd](https://github.com/aguimbao/omniroute/commit/cd967cdfef44bb12b301baddee7e3e75d58fbfd7))
* **mise:** block free providers from the rankings list ([#209](https://github.com/aguimbao/omniroute/issues/209)) ([b885aa7](https://github.com/aguimbao/omniroute/commit/b885aa7afd5ed967154158d43551f26e95215978))
* **mise:** error when pitchfork supervisor is not running ([#185](https://github.com/aguimbao/omniroute/issues/185)) ([21910c5](https://github.com/aguimbao/omniroute/commit/21910c56c94b8416d660fc35f0a512a5f0bf9d74))
* **mise:** resolve scope templates directly ([#203](https://github.com/aguimbao/omniroute/issues/203)) ([dd4605a](https://github.com/aguimbao/omniroute/commit/dd4605ae121fffaf8ba405197adc529c5c11daae))
* **mise:** select scopes with MISE_ENV and env_sets ([#204](https://github.com/aguimbao/omniroute/issues/204)) ([0148bf2](https://github.com/aguimbao/omniroute/commit/0148bf2aeedfef00d7023a0be768372c2f0bf400))
* **mise:** use trim_start template filter in proton-pass config ([#180](https://github.com/aguimbao/omniroute/issues/180)) ([f5f58f7](https://github.com/aguimbao/omniroute/commit/f5f58f7ac3f7b54e97b8a79cd2896a24c217fd70))
* **omniroute:** backport Gemini 4 routing and quota fixes ([#220](https://github.com/aguimbao/omniroute/issues/220)) ([815a4a0](https://github.com/aguimbao/omniroute/commit/815a4a094042048f09bf4d1542542d8c2f8af241))


### Miscellaneous Chores

* **dev-env:** use podman secrets for Proton Pass PAT and derive provider denylist at runtime ([#161](https://github.com/aguimbao/omniroute/issues/161)) ([4af4712](https://github.com/aguimbao/omniroute/commit/4af4712de1759d5a3cec549e7345eb58fb48f4ba))

## [1.7.2](https://github.com/aguimbao/omniroute/compare/v1.7.1...v1.7.2) (2026-09-11)


### Bug Fixes

* retry pass-cli login with backoff ([#131](https://github.com/aguimbao/omniroute/issues/131)) ([0b8d2df](https://github.com/aguimbao/omniroute/commit/0b8d2df658b88eeb9f032aa4155b9ab790152754))
* unset EDITOR and VISUAL env vars in renovate task ([#136](https://github.com/aguimbao/omniroute/issues/136)) ([62ed30a](https://github.com/aguimbao/omniroute/commit/62ed30a31efb2f91be94fb72a15a4453647a061d))

## [1.7.1](https://github.com/aguimbao/omniroute/compare/v1.7.0...v1.7.1) (2026-09-11)


### Bug Fixes

* patch orcarouter endpoint and rename muse-spark patch script ([#123](https://github.com/aguimbao/omniroute/issues/123)) ([272b977](https://github.com/aguimbao/omniroute/commit/272b9770f7ce57eb41d13feb9961979b591edabc))

## [1.7.0](https://github.com/aguimbao/omniroute/compare/v1.6.0...v1.7.0) (2026-09-09)


### Features

* add tokenrouter and orcarouter providers, migrate tools to aqua ([#86](https://github.com/aguimbao/omniroute/issues/86)) ([929a441](https://github.com/aguimbao/omniroute/commit/929a44104d9a7e39440853a6ba6c6e8d63bc59fb))
* **models:** add muse-spark-1.3 variants via build-time patch script ([#83](https://github.com/aguimbao/omniroute/issues/83)) ([dd77797](https://github.com/aguimbao/omniroute/commit/dd777973549449494b4963cf1704e02b228d9c3d))


### Bug Fixes

* **container:** copy mise.lock in Containerfile and pass GITHUB_TOKEN in ci ([#78](https://github.com/aguimbao/omniroute/issues/78)) ([9ba6ba7](https://github.com/aguimbao/omniroute/commit/9ba6ba73f117bcf20d98c45235bca2db6038d0f2))
* **container:** set uid and mode for GITHUB_TOKEN secret mount in Containerfile ([#79](https://github.com/aguimbao/omniroute/issues/79)) ([eb999f2](https://github.com/aguimbao/omniroute/commit/eb999f2761df429bf9b50428b50beebeeede7237))

## [1.6.0](https://github.com/aguimbao/omniroute/compare/v1.5.2...v1.6.0) (2026-08-31)


### Features

* **ci:** authenticate via github app and auto-sign release-please commits ([#73](https://github.com/aguimbao/omniroute/issues/73)) ([3e91961](https://github.com/aguimbao/omniroute/commit/3e91961b43a55754d6a30fa142f540fd8bbbb663))

## [1.5.2](https://github.com/aguimbao/omniroute/compare/v1.5.1...v1.5.2) (2026-08-31)


### Bug Fixes

* **ci:** parse inner secrets object from fnox json export ([#71](https://github.com/aguimbao/omniroute/issues/71)) ([7e0c44b](https://github.com/aguimbao/omniroute/commit/7e0c44b1ba4f5038cbe7c751fa667f09713e0b3f))

## [1.5.1](https://github.com/aguimbao/omniroute/compare/v1.5.0...v1.5.1) (2026-08-30)


### Bug Fixes

* **renovate:** use semantic prefix chore preset ([#29](https://github.com/aguimbao/omniroute/issues/29)) ([6e916f4](https://github.com/aguimbao/omniroute/commit/6e916f41bd71630be7042aa6157112962a1958e4))

## [1.5.0](https://github.com/aguimbao/omniroute/compare/v1.4.0...v1.5.0) (2026-08-30)


### Features

* **container:** migrate to chainguard wolfi base and configure renovate managers ([#18](https://github.com/aguimbao/omniroute/issues/18)) ([d26967c](https://github.com/aguimbao/omniroute/commit/d26967c78729725ab76485f52fda5a965c086921))
* **mise:** expose host env and add dry-run flag to renovate task ([#13](https://github.com/aguimbao/omniroute/issues/13)) ([3e8958e](https://github.com/aguimbao/omniroute/commit/3e8958e61c8d373b1efa31ae71a5fc954c2de0ed))

## [1.4.0](https://github.com/aguimbao/omniroute/compare/v1.3.0...v1.4.0) (2026-08-30)


### Features

* support --no-build flag in test task and verify provisioning ([#10](https://github.com/aguimbao/omniroute/issues/10)) ([0495379](https://github.com/aguimbao/omniroute/commit/04953795427bbdf98e1b9fe33021df8014fbd0c2))

## [1.3.0](https://github.com/aguimbao/omniroute/compare/v1.2.0...v1.3.0) (2026-08-30)


### Features

* sync mise-fnox profiles, pin container images, and add package retention ([#7](https://github.com/aguimbao/omniroute/issues/7)) ([b4847a9](https://github.com/aguimbao/omniroute/commit/b4847a96540235066f5a3bfda36e3b771e4874f8))

## [1.2.0](https://github.com/aguimbao/omniroute/compare/v1.1.0...v1.2.0) (2026-08-29)


### Features

* add build provenance attestation for container images ([#5](https://github.com/aguimbao/omniroute/issues/5)) ([1e1026d](https://github.com/aguimbao/omniroute/commit/1e1026d7bc5eae34113d9e9e5f7cb5d080215a06))

## [1.1.0](https://github.com/aguimbao/omniroute/compare/v1.0.0...v1.1.0) (2026-08-29)


### Features

* add act support for local CI ([ca4b1b3](https://github.com/aguimbao/omniroute/commit/ca4b1b3c5682b639be2ab052e545f0e74f598924))
* add mise setup task and lockfile validation ([ba4eda5](https://github.com/aguimbao/omniroute/commit/ba4eda55cbe66af1d57767783e5876c1516807c4))


### Bug Fixes

* exclude changelog from typos check ([d369204](https://github.com/aguimbao/omniroute/commit/d3692043fab93f709100fb049b406e271f0137f5))
* pin renovate action sha and authenticate pass-cli in ci ([b367b66](https://github.com/aguimbao/omniroute/commit/b367b66b0c96bde96278d0de2a62040c8d23b820))

## 1.0.0

- Initial release.
