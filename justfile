set positional-arguments
set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

default:
    @just --list

# Fetch pinned packages. Blood installs a missing pinned compiler.
setup:
    BLOOD_TOOLCHAIN_AUTO=1 blood pkg fetch
    just doctor

doctor:
    blood version
    git --version
    python3 --version
    clang --version

check:
    blood check
    blood lint

test *args:
    blood test --timeout 30 "$@"

dev:
    blood run --dev browse_cli.main

bench *args:
    blood bench --samples 3 "$@"

examples:
    mkdir -p build
    blood build --dev browse_cli.main -o build/browse-cli
    python3 tests/readme.py

test-all: test
    blood test --release --timeout 30

ci: versions check test examples

release-check: ci
    blood test --release --timeout 30

version := `sed -n 's/^ *version: "\([^"]*\)"/\1/p' package.blood`

versions:
    @grep -Fq "setup-blood@v$(sed -n 's/.*toolchain: "\([^"]*\)".*/\1/p' workspace.blood)" .github/workflows/ci.yml
    @grep -Fq 'tag: "v{{version}}"' README.md
    @if [[ "${GITHUB_REF_TYPE:-}" == tag ]]; then test "$GITHUB_REF_NAME" = "v{{version}}"; fi

# Update the package version and the installation example for review.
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

# Publish the committed package version after the full local checks.
[confirm]
release: release-check
    #!/usr/bin/env bash
    set -euo pipefail
    [[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] || {
        echo "Release requires a clean main branch" >&2
        exit 1
    }
    gh auth status
    tag='v{{version}}'
    if git show-ref --verify --quiet "refs/tags/$tag" || [[ -n "$(git ls-remote origin "refs/tags/$tag")" ]]; then
        echo "Tag $tag already exists" >&2
        exit 1
    fi
    git push --atomic origin HEAD:refs/heads/main "HEAD:refs/tags/$tag"
    git fetch origin "refs/tags/$tag:refs/tags/$tag"
    gh release create "$tag" --verify-tag --generate-notes --title "$tag"
