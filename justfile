set positional-arguments
set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

[private]
default:
    @just --list

# Fetch pinned packages. Blood installs a missing pinned compiler.
[group('tools')]
setup:
    BLOOD_TOOLCHAIN_AUTO=1 blood pkg fetch
    just doctor

[group('tools')]
doctor:
    blood version
    git --version
    python3 --version
    clang --version

# Check types, ownership and lint.
[group('verify')]
check:
    blood check
    blood lint

# Run Blood tests and forward filters.
[group('verify')]
test *args:
    blood test --timeout 30 "$@"

# Start the development build.
[group('run')]
dev:
    blood run --dev browse_cli.main

# Measure performance.
[group('verify')]
bench *args:
    blood bench --samples 3 "$@"

# Build the example CLI.
[group('run')]
build:
    mkdir -p build
    blood build --dev browse_cli.main -o build/browse-cli

[group('verify')]
examples: build
    python3 tests/readme.py

[group('verify')]
test-all: test
    blood test --release --timeout 30

# Run the main CI checks locally.
[group('verify')]
ci: versions check test examples

# Verify a release locally without pushing.
[group('release')]
release-check: ci
    blood test --release --timeout 30

version := `sed -n 's/^ *version: "\([^"]*\)"/\1/p' package.blood`

# Install a compiler and preview migration edits without applying them.
[group('tools')]
upgrade-blood target:
    #!/usr/bin/env bash
    set -euo pipefail
    [[ "$1" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]]
    current=$(sed -n 's/.*toolchain: "\([^"]*\)".*/\1/p' workspace.blood)
    test -n "$current"
    blood toolchain install "$1"
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    cp -R *.blood package.lock examples "$tmp/"
    cd "$tmp"
    export BLOOD_TOOLCHAIN="$1"
    blood pkg update
    blood rewrite --from "$current" --to "$1"

[private]
versions:
    @grep -Fq "setup-blood@v$(sed -n 's/.*toolchain: "\([^"]*\)".*/\1/p' workspace.blood)" .github/workflows/ci.yml
    @grep -Fq 'tag: "v{{version}}"' README.md
    @if [[ "${GITHUB_REF_TYPE:-}" == tag ]]; then test "$GITHUB_REF_NAME" = "v{{version}}"; fi

# Update the package version and the installation example for review.
[group('release')]
bump next:
    #!/usr/bin/env bash
    set -euo pipefail
    [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
    python3 - "$1" '{{version}}' <<'PY'
    from pathlib import Path
    import sys
    new, old = sys.argv[1:]
    changes = {}
    for file, pattern in [('package.blood', 'version: "{}"'), ('README.md', 'tag: "v{}"')]:
        path = Path(file)
        text = path.read_text()
        if text.count(pattern.format(old)) != 1:
            sys.exit(f"Expected exactly one version marker in {file}")
        changes[path] = text.replace(pattern.format(old), pattern.format(new))
    for path, text in changes.items():
        path.write_text(text)
    PY
    just versions

# Push the checked tag. GitHub Actions creates a draft after both platforms pass.
[confirm]
[group('release')]
release: versions check test
    #!/usr/bin/env bash
    set -euo pipefail
    [[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] || {
        echo "Release requires a clean main branch" >&2
        exit 1
    }
    tag='v{{version}}'
    if git show-ref --verify --quiet "refs/tags/$tag" || [[ -n "$(git ls-remote origin "refs/tags/$tag")" ]]; then
        echo "Tag $tag already exists" >&2
        exit 1
    fi
    git push --atomic origin HEAD:refs/heads/main "HEAD:refs/tags/$tag"
    git fetch origin "refs/tags/$tag:refs/tags/$tag"
