# Contributing to Vexcalibur Action

This repository contains a composite GitHub Action, its Bash wrapper, canonical
Python release tooling, and a Python test harness. The wrapper should stay thin:
Vexcalibur commands and output formats belong in the [Vexcalibur
repository](https://github.com/vexcalibur-dev/vexcalibur). This repository owns
installation, argument forwarding, and the GitHub Actions boundary.

## Set up the repository

You need Git, Bash, and a version manager that reads
[`.tool-versions`](.tool-versions), such as mise or asdf. The file pins Python,
uv, pre-commit, actionlint, and ShellCheck for this repository.

Clone the repository, enter its root directory, install the pinned tools, and
create a disposable virtual environment:

```bash
git clone https://github.com/vexcalibur-dev/vexcalibur-action.git
cd vexcalibur-action
mise trust
mise install
pre-commit install
python -m venv /tmp/vexcalibur-action-venv
source /tmp/vexcalibur-action-venv/bin/activate
python -m pip install \
  --only-binary=:all: \
  --require-hashes \
  -r requirements-dev.txt
```

To use asdf instead, install the repository-pinned plugins, then install the
versions in `.tool-versions` before creating the virtual environment:

```bash
bash scripts/install-asdf-plugins.sh
asdf install
pre-commit install
```

The development lock installs Hypothesis, PyYAML, the secret scanner, and their
complete transitive dependency closure. `--only-binary` rejects source
distributions, and `--require-hashes` rejects any distribution that isn't
approved in the lock. A successful install ends without a pip error.

## Update development tools

Keep [`.tool-versions`](.tool-versions) and [`mise.toml`](mise.toml) on the
same exact versions. After changing a tool version, refresh the committed Mise
artifact metadata for the supported developer platforms:

```bash
mise trust
mise lock --platform linux-x64 --platform macos-x64 --platform macos-arm64
```

[`scripts/install-asdf-plugins.sh`](scripts/install-asdf-plugins.sh) pins the
asdf plugin commits separately. Update a plugin reference only after reviewing
the intended upstream revision; do not use `asdf plugin update --all`.

## Refresh dependency locks

`requirements-release.in`, `requirements-dev.in`, and
`requirements-fuzz.in` are source-of-truth direct dependencies. Maintainers
and Renovate edit them.
`requirements-build-constraints.txt` requires binary distributions during
resolution. Their corresponding `.txt` files are generated security
boundaries. The smaller release lock supplies PyYAML to the planner and
detect-secrets to the scanner. The development lock adds repository validation
tools. The fuzz lock adds Atheris and the dependency auditor for CPython 3.14
on Linux x86-64.

You need [uv 0.11.28](https://github.com/astral-sh/uv/releases/tag/0.11.28) and network access to the Python Package Index. The refresh script refuses a different uv version. From the repository root, confirm the version and regenerate all three locks:

```bash
uv --version
scripts/refresh-requirements.sh
```

The first command must report `uv 0.11.28`.

The script skips any release published in the last five days, the same wait
Renovate uses, so a manual refresh doesn't pull in a release Renovate would
still hold back. The wait is `exclude-newer` in `pyproject.toml`, which also
applies when Renovate rebuilds a lock. If an urgent security fix is newer than
five days, change the value for one run, then restore it, because the tests
require the five-day value. Say why in the pull request.

Review the complete diff before accepting it:

- Every direct dependency change in an `.in` file is intentional.
- Every package in each `.txt` file has an exact version and at least one SHA-256 hash.
- `requirements-build-constraints.txt` contains only
  `--only-binary :all:`, and every generated command references it.
- `requirements-release.txt` contains only the declared planner and scanner
  dependencies and their transitive dependencies.
- `requirements-dev.txt` contains the same release closure plus the declared development tools.
- `requirements-fuzz.txt` contains the same development closure plus Atheris, the dependency auditor, and their transitive dependencies.
- No editable, local-path, direct-URL, extra-index, or unhashed requirement appears.

Validate all three locks in clean environments rather than reusing the environment that ran the compiler:

```bash
python -m venv /tmp/vexcalibur-action-release-lock
/tmp/vexcalibur-action-release-lock/bin/python -m pip install \
  --only-binary=:all: \
  --require-hashes \
  -r requirements-release.txt
/tmp/vexcalibur-action-release-lock/bin/detect-secrets --version

python -m venv /tmp/vexcalibur-action-dev-lock
/tmp/vexcalibur-action-dev-lock/bin/python -m pip install \
  --only-binary=:all: \
  --require-hashes \
  -r requirements-dev.txt
/tmp/vexcalibur-action-dev-lock/bin/python -c 'import yaml'

python -m venv /tmp/vexcalibur-action-fuzz-lock
/tmp/vexcalibur-action-fuzz-lock/bin/python -m pip install \
  --only-binary=:all: \
  --require-hashes \
  -r requirements-fuzz.txt
/tmp/vexcalibur-action-fuzz-lock/bin/python -c 'import atheris'
/tmp/vexcalibur-action-fuzz-lock/bin/python -m pip_audit \
  --requirement requirements-fuzz.txt \
  --no-deps \
  --disable-pip \
  --cache-dir /tmp/vexcalibur-action-pip-audit-cache
```

Each install must finish without a hash, source-distribution, or resolver error. Remove the three `/tmp/vexcalibur-action-*-lock` environments after review.

## Update Vexcalibur

A new Vexcalibur release becomes a new action release without a maintainer. The
[`follow-vexcalibur.yml`](.github/workflows/follow-vexcalibur.yml) workflow
checks for one every 15 minutes, with no waiting period. When PyPI has the
release, the workflow opens a pull request that merges once the required checks
pass, and the merge publishes the action. The automation App needs write access
to pull requests for this.

GitHub can delay scheduled runs, and it disables them after 60 days without
repository activity. If a release doesn't show up, run the workflow by hand from
the **Actions** tab.

The pull request title follows the size of the Vexcalibur release: `fix:` for a
patch, `feat:` for a minor release, and `feat!:` for a major one. If a check
fails, the pull request stays open. Re-run the failed jobs if the cause was
temporary. Otherwise make the fix on your own branch, because the next run
overwrites anything you push to `automation/vexcalibur-release`.

A Vexcalibur release that drops a Python version listed in
`action-compatibility.json` always needs that manual step. Remove the version
from the file and title the pull request `feat!:`, because dropping it is a
breaking change.

To hold the action on its current release, or before you go back to an older
one, stop the workflow. Otherwise it proposes the latest release again within
minutes:

```bash
gh workflow disable follow-vexcalibur.yml
```

Run `gh workflow enable follow-vexcalibur.yml` when the action should follow
releases again.

To update by hand, authenticate a GitHub CLI version that has
`gh release verify-asset`, then run:

```bash
scripts/runtime-lock.py update
```

Add `--version MAJOR.MINOR.PATCH` for a release other than the latest. The
script changes `requirements-runtime.txt` and `action-compatibility.json`
together and prints `title=` with the pull request title to use. If nothing
changed, it says whether the action is already current or the release isn't on
PyPI yet.

Vexcalibur's `uv.lock` is the only place where the runtime dependency versions
are chosen. Don't edit `requirements-runtime.txt` by hand, and close any
Dependabot or Renovate pull request that changes it. CI rejects a copy that
differs from the published lock. To ship a dependency fix, release Vexcalibur
with it.

## Review Renovate updates

Renovate updates the development, fuzz, and release requirements. It doesn't
touch `requirements-runtime.txt`, which [follows Vexcalibur](#update-vexcalibur). Its `pip-compile` manager
reads the generated command at the top of each lock, changes the matching
`.in` source, and rebuilds the lock with uv 0.11.28. That command and
`requirements-build-constraints.txt` are part of the lock contract. Change
them only with the corresponding tests and a regenerated lock diff.

Renovate groups Python requirements and GitHub Actions updates, but every update
stays open for review. If Renovate cannot rebuild a lock or the pull request
fails a required check, it stays unmerged. Inspect the
generated-command header, run `scripts/refresh-requirements.sh`, and commit
the resulting complete diff before merging.

Renovate titles workflow and internal action updates `ci(deps):`. It titles
Python requirement updates `build(deps-dev):`, because the action doesn't
install those requirements for its users. Neither type
[releases the action](docs/how-to/release-action.md#tag-calculation). An update
to an action that `action.yml` runs does reach users, so Renovate opens it as a
separate `fix(deps):` pull request, which publishes a patch release when it
merges.

Renovate waits five days before it creates a branch for a normal dependency
update. It requires a registry release timestamp and keeps younger releases out
of the branch and pull-request queues. Dependabot security fixes are not
delayed.

Renovate does not update runtime versions in action `with:` inputs. The Python
runtime is repeated in `.tool-versions`, `mise.toml`, `mise.lock`, workflows,
and the lock refresh script, so update those files together through
[Update development tools](#update-development-tools).

Dependabot owns vulnerability-fix pull requests, except for
`requirements-runtime.txt`, where the fix has to come from a
[Vexcalibur release](#update-vexcalibur). Before relying on this
configuration, confirm that the dependency graph, Dependabot alerts, and
Dependabot security updates are enabled in the repository settings. Renovate
vulnerability alerts are disabled here to avoid duplicate security updates.

Use a branch named `renovate/reconfigure` for changes to `renovate.json`.
Push that branch to the repository where Renovate is installed; Renovate does
not validate branches in forks. Fork-based contributors should ask a maintainer
to push the branch to the source repository before relying on the
`renovate/config-validation` check. Merge only after it and the repository's
required checks pass.

## Run the local checks

Run the same checks from the repository root:

```bash
pre-commit run --all-files
ruff format --check scripts tests
ruff check scripts tests
bash -n scripts/*.sh
shellcheck scripts/*.sh
actionlint
git ls-files --cached --others --exclude-standard -z \
  | xargs -0 detect-secrets-hook --baseline .secrets.baseline --
python -m unittest discover -s tests
python -m unittest tests.fuzz.wrapper_properties
python scripts/check-action-contract.py
```

Every command should exit with status `0`. Both test commands end with `OK`.
Run `check-action-contract.py` after creating the candidate commit. It compares
committed Git objects and deliberately ignores staged and unstaged files.

Release tooling has one-way module dependencies. Put shared SemVer and Git
validation in `scripts/release_common.py`, frozen compatibility and note formats
in `scripts/release_metadata.py`, and remote tag operations in
`scripts/release_tags.py`. `scripts/release_state.py` owns planning and exposes
the stable API used by `scripts/release.py` and the contract guard. Don't import
the planner back into a lower layer.

The test suites divide responsibility this way:

- `tests/test_run_vexcalibur.py` covers action inputs, path handling, environment isolation, package installation, and argument forwarding.
- `tests/test_runtime_lock.py` covers copying the lock from a Vexcalibur release.
- `tests/test_run_vexcalibur_execution_report.py` covers wrapper report
  orchestration, help handling, and fail-closed behavior.
- `tests/test_check_execution_report_support.py` covers public schema-marker
  detection and unsupported-package behavior.
- `tests/test_publish_execution_report.py` covers report parsing, validation,
  log-safe diagnostics, and GitHub output publication.
- `tests/test_release_state.py` covers automatic planning, final-footer parsing,
  deterministic notes, graph validation, and recovery metadata.
- `tests/test_release_tags.py` covers append-only remote publication, graph
  races, and release CLI integration.
- `tests/test_github_release.py` covers exact GitHub Release projection
  verification.
- `tests/test_action_compatibility.py` validates the versionless compatibility
  declaration and its CI integration.
- `tests/test_action_contract.py` compares the public metadata in `action.yml`
  with the highest release tag and checks the required version bump.
- `tests/test_documentation.py` prevents concrete action release identities from
  becoming tracked documentation state and checks placeholder guidance.
- `tests/test_fake_osv_server.py` covers the local Open Source Vulnerabilities (OSV) test server.
- `tests/test_release_security.py` protects the hash locks and release runner, token, scanner, and artifact-digest boundaries.
- `tests/test_release_policy.py` verifies the no-bypass tag mutation rules and
  App-only tag creation policy.
- `tests/fuzz/wrapper_properties.py` checks decoded environment inputs against the real wrapper and a literal argument-vector model.

Hosted continuous integration (CI) also builds a wheel from `vexcalibur-dev/vexcalibur@main`. It exercises the action on Python 3.10 and 3.14 with `--help` and the local fake OSV server.

Development artifact jobs compare CycloneDX, OpenVEX, and CSAF output with
package-owned golden fixtures. Separate jobs resolve the pinned PyPI artifact,
reject it if PyPI marks the selected file as yanked, verify its published
SHA-256, and pass the downloaded wheel to the CSAF and SPDX 3 released-package
jobs. The other released-package jobs install from the runtime lock. None of
these checks sends inventory to public OSV.

A separate E2E job resolves the released pre-report wheel pinned by
`tests/fixtures/compatibility/pre-execution-report.json`. It rejects a yanked
or mismatched artifact, verifies the downloaded SHA-256, then checks that
generation succeeds and leaves every report output unset.

The required wrapper fuzz smoke uses deterministic Hypothesis examples. The weekly Atheris job is bounded and offline after dependency setup. See [Fuzz the Action wrapper](docs/how-to/fuzz-action-wrapper.md) for limits, corpus rules, local reproduction, and private triage.

## Make a focused change

Keep the public contract in `action.yml` small. A new Vexcalibur command-line interface (CLI) command normally needs no action input because `args` already passes commands through.

When you change behavior:

- Update `tests/test_run_vexcalibur.py` for installation, input, environment, or argument changes.
- Update `tests/test_run_vexcalibur_execution_report.py` for wrapper report
  orchestration, help, or report failure behavior.
- Update `tests/test_check_execution_report_support.py` when report capability
  detection changes.
- Update `tests/test_publish_execution_report.py` when report validation or
  GitHub output publication changes.
- Update `tests/test_release_state.py` for release classification, planning,
  notes, tag reconciliation, or recovery changes.
- Update `tests/test_action_contract.py` for a public `action.yml` contract
  change. Inputs that remain callable without a new value, and output additions,
  require a minor release. Removals, default changes, inputs newly requiring a
  caller value, output-value changes, and `runs.using` changes require a major
  release.
- Change the Vexcalibur version with `scripts/runtime-lock.py update`, which
  keeps `action-compatibility.json` and `requirements-runtime.txt` in step. Edit
  `python_versions` by hand, and only when CI exercises the full declared
  combination. Either change requires a new action release.
- Update `docs/reference/action.md` when an input, default, path rule, output, or error changes.
- Update `docs/reference/compatibility.md` and `docs/how-to/release-action.md` when package support or release policy changes.
- Explain any new network access, GitHub permission, credential, or package-installation risk in the pull request.
- Preserve a minimized wrapper crash as an ordinary regression test before adding it to the fuzz corpus.

Use fake package data and reserved domains such as `example.com` in tests and docs. Report a vulnerability through the [private security process](SECURITY.md), not in a pull request or public issue.

## Name the pull request

Release automation reads each Conventional Commit-style message after the
latest action tag. In a squash-merge workflow, the pull request title becomes
that message. A commit containing `[skip release]` or `[release skip]` is
permanently excluded from later bump calculations.

Use `feat:` for a new user-facing capability, `fix:` for a correction, and `docs:`, `test:`, or `ci:` when no action release is needed. Breaking changes use `type!:` or a `BREAKING CHANGE:` footer. The [release runbook](docs/how-to/release-action.md) lists every recognized release type.

Release tags are permanent metadata. Never move, delete, or reuse one. Use a
branch for any alias that must advance over time.

## Open the pull request

Include:

- What changed and which user or maintainer task it affects.
- Tests for the changed contract.
- The exact verification commands you ran and their result.
- Documentation changes for any reader-visible behavior.
- Network, permission, secret, and supply-chain effects, or a statement that none changed.
- Any `action-compatibility.json` change and the CI evidence for every declared
  combination.

CI must pass before merge. If CI finds a secret-like value, remove or rotate a real secret before updating `.secrets.baseline`; use a baseline entry only for reviewed false positives.
