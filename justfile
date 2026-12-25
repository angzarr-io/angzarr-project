# angzarr-project: docs site (Astro/Starlight) + proto definitions + features

SITE := "site"

# Shared hook recipes (scan-secrets, submodule guards) consumed by every repo.
import 'submodule.just'

# Run dev server for the docs site
dev: vendor proto-docs
    cd {{SITE}} && npm run dev

# Build the docs site to site/dist. Code snippets resolve strictly: a
# missing file or region fails the build.
build: vendor proto-docs
    cd {{SITE}} && npm run build

# Install exact site dependencies, then build (what CI runs)
site-ci: install build

# Preview the built site locally
preview:
    cd {{SITE}} && npm run preview

# Install site dependencies from the lockfile
install:
    cd {{SITE}} && npm ci

# The example repositories the snippets read, each pinned to a full commit so
# the site builds the same everywhere. Bump a pin deliberately: the strict
# build then fails on any snippet region that moved. Only the repositories
# whose files carry `docs:start:`/`docs:end:` markers are read (the python and
# rust repositories carry none).
EXAMPLES_REPO := "https://github.com/angzarr-io/angzarr-examples"
EXAMPLES_PINS := "go=261d78d8c6058bc31fa343035b44a243515d4d09 java=a5900bbb8103a7442b5f30dfa16eb5511b7ab382 csharp=f687f8f32689b48792620ba7df4ad7d2922f886b cpp=c4b5f4c1fb5c329ed4bc2a8fb214705cea1e4eca"

# Fetch the pinned example repositories into vendor/examples/<lang>
vendor:
    #!/usr/bin/env bash
    set -euo pipefail
    for pin in {{EXAMPLES_PINS}}; do
        lang="${pin%%=*}"; sha="${pin#*=}"; dir="vendor/examples/$lang"
        if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" = "$sha" ]; then continue; fi
        rm -rf "$dir"; mkdir -p "$dir"
        git -C "$dir" init -q
        git -C "$dir" fetch -q --depth=1 "{{EXAMPLES_REPO}}-$lang.git" "$sha"
        git -C "$dir" checkout -q --detach FETCH_HEAD
        echo "vendored $lang at $sha"
    done

# Clean build artifacts
clean:
    rm -rf {{SITE}}/dist {{SITE}}/.astro {{PROTO_DOCS_OUT}}

# ---------------------------------------------------------------------------
# Proto API reference: protoc-gen-doc renders the framework protos to a
# Starlight page under Reference. The page is generated, not committed.
# ---------------------------------------------------------------------------

PROTOC_GEN_DOC_IMAGE := "docker.io/pseudomuto/protoc-gen-doc:1.5.1@sha256:779263a6dc01fbe375298c4e556d784640539e7b2bd433a50588285da88b74d5"
PROTO_DOCS_OUT := "site/src/content/docs/reference/proto-api.md"

# Generate the Proto API reference page from proto/ (framework + sererr; examples excluded)
proto-docs:
    #!/usr/bin/env bash
    set -euo pipefail
    root="$(git rev-parse --show-toplevel)"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    protos=$(cd "$root/proto" && find io/angzarr sererr -name '*.proto' ! -path 'io/angzarr/examples/*' | sort)
    docker run --rm -v "$root/proto:/protos:ro" -v "$tmp:/out" {{PROTOC_GEN_DOC_IMAGE}} \
        --doc_opt=markdown,proto-api.md $protos
    {
        printf -- '---\ntitle: Proto API\ndescription: Generated reference for the Angzarr protobuf API.\n---\n\n'
        # protoc-gen-doc emits its own H1; the frontmatter title replaces it.
        sed '0,/^# /{/^# /d}' "$tmp/proto-api.md"
    } > "$root/{{PROTO_DOCS_OUT}}"
    echo "wrote {{PROTO_DOCS_OUT}}"

# Verify every blackjack rule-tier and acceptance scenario cites a catalogued house rule
check-rules:
    python3 features/example/check_rule_citations.py

# ---------------------------------------------------------------------------
# Contract gates (proto + feature specs). buf runs in a pinned container so
# the host needs only docker; CI calls these recipes and nothing else.
# ---------------------------------------------------------------------------

BUF_IMAGE := "bufbuild/buf:1.47.2"

# The spec draft every wire change lands on, and the line `proto-breaking`
# guards: bump it with the draft.
DRAFT_BRANCH := "spec/20261223-draft"

# A ref to compare against instead of the merge base with the draft (a
# manual check against some other line); empty in every gate.
BREAKING_AGAINST := env_var_or_default("BREAKING_AGAINST", "")

# Lint the protos under proto/ with the repo's buf.yaml
proto-lint:
    #!/usr/bin/env bash
    set -euo pipefail
    root="$(git rev-parse --show-toplevel)"
    # buf lints an empty module cleanly, so a mount that comes up empty
    # (e.g. a daemon that cannot see this path) would pass vacuously: fail
    # unless buf sees at least one .proto file, in the same container run.
    docker run --rm -e BUF_CACHE_DIR=/tmp/buf-cache --entrypoint sh \
        -v "$root:$root:ro" -w "$root/proto" {{BUF_IMAGE}} -c \
        'files=$(buf ls-files 2>&1) && [ -n "$files" ] || { echo "proto-lint: buf sees no .proto files under $PWD: $files" >&2; exit 1; }; buf lint'

# Wire and JSON compatibility (decision 14.54; buf.yaml's WIRE_JSON rules):
# the protos at `ref` (a commit; empty means the working tree) against the
# merge base of that commit (HEAD for the working tree) with `base` (the
# draft), so a branch is held only to what it changed, never to what the
# draft gained after it forked, AND against proto/WIRE_BASELINE (decision
# 14.113), the last released protos, so a break committed on the draft
# itself, which has no base of its own to differ from, is refused too. The
# baseline may only move to a commit that is itself clean against the one
# before it, so moving it cannot launder a break. Off before the first
# release; from then on a removed field, value or
# message needs a `reserved` statement; an incompatible change needs a new
# package (a frozen one is `proto-frozen`'s). Run by `contracts`, CI and the
# pre-push hook.
proto-breaking ref="" base=("origin/" + DRAFT_BRANCH):
    #!/usr/bin/env bash
    set -euo pipefail
    root="$(git rev-parse --show-toplevel)"
    # Before the first release nobody depends on the messages, so a removed one
    # disappears and numbers close up. From 1.0.0 on this gate runs by itself:
    # base it on what that release published.
    if grep -qE '^version *= *"0\.' "$root/Cargo.toml"; then
        echo "off  proto-breaking (before the first release; it runs from 1.0.0 on)"
        exit 0
    fi
    # The common git dir is the real repository even from a linked
    # worktree; mount it at the same path so buf's git input resolves.
    gitdir="$(git rev-parse --path-format=absolute --git-common-dir)"
    ref='{{ref}}'
    against='{{BREAKING_AGAINST}}'
    if [ -z "$against" ]; then
        if ! git rev-parse --verify --quiet '{{base}}^{commit}' > /dev/null; then
            echo "proto-breaking: no {{base}} here to compare against (git fetch it)" >&2
            exit 1
        fi
        # A baseline cut as a fresh root (the 2026-11-20 history reset made
        # the draft one) shares no history to fork from: then the branch is
        # held to the baseline itself, the draft's tip.
        against=$(git merge-base "${ref:-HEAD}" '{{base}}') \
            || against=$(git rev-parse --verify '{{base}}^{commit}')
    else
        against=$(git rev-parse --verify "$against^{commit}")
    fi
    if [ -n "$ref" ]; then
        input="$gitdir#ref=$(git rev-parse --verify "$ref^{commit}"),subdir=proto"
    else
        input=proto
    fi
    buf() {
        docker run --rm -e BUF_CACHE_DIR=/tmp/buf-cache \
            -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0="*" \
            -v "$root:$root:ro" -v "$gitdir:$gitdir:ro" -w "$root" {{BUF_IMAGE}} \
            breaking "$1" --against "$gitdir#ref=$2,subdir=proto"
    }
    checked="${ref:-the working tree} against $(git rev-parse --short "$against")"
    buf "$input" "$against"
    # The absolute baseline: the released protos (decision 14.113). Absent
    # from the commit checked (a branch before the file existed), nothing.
    show() { if [ -n "$ref" ]; then git show "$ref:proto/WIRE_BASELINE" 2>/dev/null; else cat proto/WIRE_BASELINE 2>/dev/null; fi; }
    if baseline=$(show | tr -d '[:space:]') && [ -n "$baseline" ]; then
        baseline=$(git rev-parse --verify "$baseline^{commit}") \
            || { echo "proto-breaking: proto/WIRE_BASELINE names no commit here: $baseline (git fetch it)" >&2; exit 1; }
        buf "$input" "$baseline"
        checked="$checked and the released baseline $(git rev-parse --short "$baseline")"
        # Moving the baseline: the new one must be clean against the old.
        was=$(git show "$against:proto/WIRE_BASELINE" 2>/dev/null | tr -d '[:space:]') || was=
        if [ -n "$was" ] && [ "$was" != "$baseline" ]; then
            was=$(git rev-parse --verify "$was^{commit}")
            buf "$gitdir#ref=$baseline,subdir=proto" "$was"
            checked="$checked; baseline moved from $(git rev-parse --short "$was"), clean"
        fi
    fi
    echo "ok   proto-breaking ($checked)"

# No change to a frozen package (decision 14.113): proto/FROZEN lists the
# packages and the SHA-256 of each of their files, and a package never
# leaves the list. buf breaking cannot hold this (an additive edit passes
# it); the digests do. The base manifest is the one at the merge base with
# `base`, so the manifest cannot be edited to agree with an edited file.
proto-frozen ref="" base=("origin/" + DRAFT_BRANCH):
    #!/usr/bin/env bash
    set -euo pipefail
    cd '{{justfile_directory()}}'
    against=$(git merge-base "${ref:-HEAD}" '{{base}}' 2>/dev/null) \
        || against=$(git rev-parse --verify --quiet '{{base}}^{commit}') || against=
    scratch=$(mktemp -d)
    trap 'rm -rf "$scratch"' EXIT
    if [ -n "$against" ]; then
        git show "$against:proto/FROZEN" > "$scratch/FROZEN.base" 2>/dev/null || rm -f "$scratch/FROZEN.base"
    fi
    python3 -I scripts/check_frozen_protos.py --proto-dir proto --base-manifest "$scratch/FROZEN.base"
    if [ -n "$against" ]; then
        echo "ok   proto-frozen (manifest against $(git rev-parse --short "$against"))"
    else
        echo "ok   proto-frozen (no base to compare the manifest to)"
    fi

# Every scenario carries exactly one unique @<TIER>-NNNN tag
check-feature-ids *dirs="features/client features/coordinator-contract features/handler-contract features/codegen parity features/example/blackjack features/example/blackjack-framework features/example/blackjack-acceptance":
    python3 scripts/check_feature_ids.py {{dirs}}

GHERKIN_IMAGE := "docker.io/library/python:3.12-slim@sha256:f77ac9e44ae96ef2c90b8053ea08c31f8be030f824196b0ae4db6d462c84e51f"
GHERKIN_VERSION := "42.0.1"

# Every feature file parses with the official Cucumber Gherkin parser
check-gherkin *dirs="features parity":
    #!/usr/bin/env bash
    set -euo pipefail
    root="$(git rev-parse --show-toplevel)"
    docker run --rm -v "$root:$root:ro" -w "$root" {{GHERKIN_IMAGE}} sh -c \
        "pip install --quiet --disable-pip-version-check --root-user-action=ignore gherkin-official=={{GHERKIN_VERSION}} && python scripts/check_gherkin_parse.py {{dirs}}"

# Required contract gates
contracts: proto-lint proto-breaking proto-frozen test-check-feature-ids test-check-frozen-protos test-push-breaking-base check-feature-ids check-gherkin check-rules check-reason-names test-check-reason-keys check-reason-keys

# The features, the protos and the site docs (the generated Proto API page
# aside) name no live reason key without its enum's prefix (decision 14.44).
# The reasons.proto files (core's and each transport's, decision 14.64;
# prefixed by layer, decision 14.104) are the list of live keys; a removed key leaves nothing in them to check for.
check-reason-names:
    #!/usr/bin/env bash
    set -euo pipefail
    protos=(proto/io/angzarr/v1/reasons.proto proto/io/angzarr/transport/embedded/v1/reasons.proto proto/io/angzarr/transport/distributed/v1/reasons.proto)
    prefixes='(ANGZARR|EMBEDDED|DISTRIBUTED)_REASON_'
    live=$(grep -ohE "^[[:space:]]+${prefixes}[A-Z0-9_]+ = [1-9]" "${protos[@]}" \
        | sed -E "s/^[[:space:]]+${prefixes}//; s/ = .*//" | sort -u | paste -sd'|')
    [ -n "$live" ] || { echo "FAIL check-reason-names: no keys read from ${protos[*]}" >&2; exit 1; }
    rc=0; grep -rnwE "(${live})" features proto site/src/content/docs --exclude=reasons.proto --exclude=proto-api.md || rc=$?
    case "$rc" in 0) echo "FAIL check-reason-names: the lines above name a reason key without its enum's prefix" >&2; exit 1 ;; 1) ;; *) exit "$rc" ;; esac
    echo "ok   check-reason-names ($(tr '|' '\n' <<< "$live" | wc -l) live keys prefixed)"

# Unit tests for the scenario-ID checker
test-check-feature-ids:
    python3 -m unittest scripts/test_check_feature_ids.py

# The reasons.proto files' keys (core's and each transport's, decision
# 14.64; one enum per layer, decision 14.104) keep decision 14.44's rules
# for LIVE keys (every key carries its layer's prefix, numbered densely, in
# one enum only; retired keys are not checked, decision 14.102) and 14.60's
# (every key declares its args and one surface, a google.rpc.Code status or
# readiness; the reasons.en-US.ftl beside each
# file holds one message per key of that file, naming only its args), read
# from the descriptor buf builds in its pinned container. The Rust crates' own
# reason tests (generated code) live with angzarr-proto in angzarr-core.
check-reason-keys:
    #!/usr/bin/env bash
    set -euo pipefail
    root="$(git rev-parse --show-toplevel)"
    docker run --rm -e BUF_CACHE_DIR=/tmp/buf-cache \
        -v "$root:$root:ro" -w "$root/proto" {{BUF_IMAGE}} \
        build -o '-#format=json' --path io/angzarr/v1/reasons.proto \
        --path io/angzarr/transport/embedded/v1/reasons.proto \
        --path io/angzarr/transport/distributed/v1/reasons.proto \
        | python3 "$root/scripts/check_reason_keys.py" - "$root/proto"

# Unit tests for the reason-key checker
test-check-reason-keys:
    python3 -m unittest scripts/test_check_reason_keys.py

# The frozen-package gate's own tests (decision 14.113).
test-check-frozen-protos:
    python3 -m unittest scripts/test_check_frozen_protos.py

# What push-check holds each pushed ref's protos to: the remote's draft, or
# for the push that creates the draft, the baseline its commit names.
test-push-breaking-base:
    python3 -m unittest scripts/test_push_breaking_base.py

# Every test the repository has: the scenario-ID and reason-key checkers'
# unit tests. What `push-check` runs. (The Rust crates moved to
# angzarr-core; their tests run there.)
test: test-check-feature-ids test-check-reason-keys test-check-frozen-protos test-push-breaking-base

# The branches red tests never reach: the remote's default branch, and these
# (bash globs): the dated spec drafts that land on it whole.
PROTECTED_BRANCHES := "spec/*-draft"

# lefthook's pre-commit and pre-merge-commit tests: what `push-check` holds
# each pushed commit to, on the working tree: every test (`just test`), then
# wire compatibility (`proto-breaking`) against the merge base of HEAD with
# the draft. There is nothing to build: a checker that does not load fails as
# a test. Red (either fails) is committed on a branch other than the
# protected ones (origin's default branch and PROTECTED_BRANCHES), with a
# warning that it cannot merge until it passes, and refused on a protected
# branch or a detached HEAD.
test-commit:
    #!/usr/bin/env bash
    set -euo pipefail
    cd '{{justfile_directory()}}'
    # git exports repository-locating variables (GIT_DIR, ...) into a hook;
    # with them, git run by a test would act on this checkout.
    unset $(git rev-parse --local-env-vars)
    red=
    just --justfile '{{justfile_directory()}}/justfile' test || red="the tests fail"
    if [ -z "$red" ]; then
        just --justfile '{{justfile_directory()}}/justfile' proto-breaking || red="buf breaking fails"
    fi
    [ -z "$red" ] && exit 0
    default=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) && default=${default#origin/} || default=main
    read -ra protected <<< "$default {{PROTECTED_BRANCHES}}"
    branch=$(git symbolic-ref --quiet --short HEAD) || branch=
    guarded=
    for pattern in "${protected[@]}"; do
        [[ $branch == $pattern ]] && guarded=1
    done
    if [ -n "$branch" ] && [ -z "$guarded" ]; then
        echo "RED  tests: $red; committed on $branch, which is allowed off ${protected[*]}; $branch cannot merge into them (or be pushed to them) until it passes"
        exit 0
    fi
    echo "FAIL tests: $red; that cannot be committed on ${branch:-a detached HEAD}. Commit it on a branch." >&2
    exit 1

# lefthook's pre-push step, given the remote's name and git's pushed refs on
# stdin: every test (`just test`), in each pushed commit's tree checked out
# alone (target/push-tree), so an unpushed edit cannot pass or fail it. No
# mutation: no git hook runs it. The range reported runs from the merge base
# of the commit pushed and the remote's current tip of that ref (a
# fast-forward's base is that tip); for a new ref, or a tip not fetched here,
# the merge base with the remote's default branch (<remote>/HEAD, else main).
# A deleted ref passes at once. The log is target/logs/push-tests.log. Each
# pushed commit is also held to `proto-breaking` against its merge base with
# the remote's draft (DRAFT_BRANCH), under the same red-on-a-branch rule; its
# log is target/logs/push-breaking.log. The push that creates DRAFT_BRANCH on
# the remote (a ref the remote lacks) is held instead to the WIRE_BASELINE its
# commit names, which it must name (scripts/push_breaking_base.py decides).
#
# Red tests are allowed on a branch and kept out of the protected ones (the
# default branch and PROTECTED_BRANCHES): pushed to another branch, failing
# tests pass with a warning that the branch cannot merge until they pass;
# pushed to a protected branch they are refused. `lefthook` is what
# lefthook.yml passes to stop lefthook skipping it, and is ignored. To check
# a push to main by hand without pushing:
#
#     echo "refs/heads/B $(git rev-parse HEAD) refs/heads/main 0" | just push-check origin
[positional-arguments]
push-check remote *lefthook:
    #!/usr/bin/env bash
    set -euo pipefail
    top='{{justfile_directory()}}'
    remote=$1
    default=$(git -C "$top" symbolic-ref --quiet --short "refs/remotes/$remote/HEAD" 2>/dev/null) && default=${default#"$remote"/} || default=main
    read -ra protected <<< "$default {{PROTECTED_BRANCHES}}"
    tree="$top/target/push-tree"
    mkdir -p "$top/target/logs"
    log="$top/target/logs/push-tests.log"
    blog="$top/target/logs/push-breaking.log"
    exec 9> "$top/target/.push-tree.lock"
    flock 9
    # git exports repository-locating variables (GIT_DIR, ...) into a hook;
    # with them, a git -C the push tree would act on this checkout instead,
    # and so would git run by a test there.
    unset $(git rev-parse --local-env-vars)
    pushed=0
    while read -r local_ref local_sha remote_ref remote_sha; do
        [ -n "${local_sha:-}" ] || continue
        [ "${local_sha//0/}" = "" ] && continue  # a deletion
        pushed=1
        target=${remote_ref#refs/heads/}
        guarded=
        for pattern in "${protected[@]}"; do
            [[ $remote_ref == refs/heads/$pattern ]] && guarded=1
        done
        base=
        if [ -n "${remote_sha//0/}" ] && git -C "$top" cat-file -e "$remote_sha^{commit}" 2>/dev/null; then
            base=$(git -C "$top" merge-base "$remote_sha" "$local_sha") || base=
        fi
        if [ -z "$base" ]; then
            for ref in "refs/remotes/$remote/$default" "refs/heads/$default"; do
                if git -C "$top" rev-parse --verify --quiet "$ref^{commit}" > /dev/null; then
                    base=$(git -C "$top" merge-base "$ref" "$local_sha") && break
                fi
            done
        fi
        if [ -z "$base" ]; then
            echo "FAIL push-check: $local_ref shares no history with $remote's tip or with $default" >&2
            exit 1
        fi
        range="$(git -C "$top" rev-parse --short "$base")..$(git -C "$top" rev-parse --short "$local_sha") to $remote/$target"
        # The pushed commit's tree, alone, no hook run for it.
        if ! git -C "$tree" rev-parse --git-dir > /dev/null 2>&1; then
            rm -rf "$tree"
            git -C "$top" worktree prune
            git -c core.hooksPath=/dev/null -C "$top" worktree add --quiet --detach --no-checkout "$tree" "$local_sha"
        fi
        git -c core.hooksPath=/dev/null -C "$tree" checkout --quiet --detach --force "$local_sha"
        git -C "$tree" clean -fdq
        rc=0
        (cd "$tree" && just --justfile "$tree/justfile" test) > "$log" 2>&1 9>&- || rc=$?
        if [ "$rc" -ne 0 ]; then
            if [ -z "$guarded" ]; then
                echo "RED  push-check: $range: the tests fail (target/logs/push-tests.log); allowed off ${protected[*]}, which $target cannot merge into until they pass"
                continue
            fi
            echo "FAIL push-check: $range: the tests fail, and $target takes no red tests (full log: target/logs/push-tests.log)" >&2
            grep -E '^(test .* FAILED|failures:|FAIL:|ERROR:|error(\[|:))' "$log" | head -20 >&2 || true
            exit 1
        fi
        echo "ok   push-check ($range): tests pass"
        # Wire compatibility (decision 14.54): the pushed commit's protos
        # against its merge base with the remote's draft, held to the same
        # rule as the tests; the push creating the draft, against the
        # WIRE_BASELINE its commit names (scripts/push_breaking_base.py).
        brc=0
        { wire_baseline=$(git -C "$top" show "$local_sha:proto/WIRE_BASELINE" 2>/dev/null) || wire_baseline=
          breaking_base=$(python3 -I "$top/scripts/push_breaking_base.py" --remote "$remote" \
              --draft-branch '{{DRAFT_BRANCH}}' --remote-ref "$remote_ref" --remote-sha "$remote_sha" \
              --local-sha "$local_sha" --baseline "$wire_baseline") \
          && (cd "$top" && just --justfile "$top/justfile" proto-breaking "$local_sha" "$breaking_base"); } > "$blog" 2>&1 9>&- || brc=$?
        if [ "$brc" -ne 0 ]; then
            if [ -z "$guarded" ]; then
                echo "RED  push-check: $range: buf breaking fails (target/logs/push-breaking.log); allowed off ${protected[*]}, which $target cannot merge into until it passes"
                continue
            fi
            echo "FAIL push-check: $range: buf breaking fails, and $target takes no wire break (full log: target/logs/push-breaking.log)" >&2
            tail -20 "$blog" >&2 || true
            exit 1
        fi
        echo "ok   push-check ($range): buf breaking passes"
    done
    [ "$pushed" = 1 ] || echo "ok   push-check (no commit pushed: nothing to test)"
