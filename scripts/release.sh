#!/usr/bin/env bash
set -euo pipefail

# ANSI color codes
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BOLD='\033[1m'
CYAN='\033[0;36m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

# Defaults
DRY_RUN=false
NO_PUSH=false
SKIP_BUILD=false
ALLOW_DIRTY=false
RECONCILE_UNRELEASED=false
BUMP_TYPE="patch"
RELEASE_BRANCH="${RELEASE_BRANCH:-main}"

VERSION_FILE="$PROJECT_ROOT/VERSION"
BUILD_FILE="$PROJECT_ROOT/BUILD_NUMBER"
CHANGELOG_FILE="$PROJECT_ROOT/CHANGELOG.md"

print_help() {
    cat <<EOF
Router Check - Release Cycle & Version Manager

Usage:
  ./scripts/release.sh [patch | minor | major | <version>] [OPTIONS]

Options:
  patch                  : Bump patch version (e.g. 1.0.0 -> 1.0.1) [Default]
  minor                  : Bump minor version (e.g. 1.0.0 -> 1.1.0)
  major                  : Bump major version (e.g. 1.0.0 -> 2.0.0)
  <X.Y.Z>                : Specify exact SemVer version (e.g. 1.2.0)
  --dry-run              : Simulate all steps without writing files, commits, tags, or pushing
  --no-push              : Commit and tag locally, but do not push to remote or GitHub
  --skip-build           : Skip build and packaging step
  --allow-dirty          : Allow running with uncommitted git working tree
  --reconcile-unreleased : Confirm owner-approved CHANGELOG [Unreleased] reconciliation;
                           required for real releases while that section exists
  --help, -h             : Show this help message

Environment:
  RELEASE_BRANCH         : Branch releases must run from (default: main)

Examples:
  ./scripts/release.sh patch --dry-run
  ./scripts/release.sh minor --reconcile-unreleased
  ./scripts/release.sh 1.2.0 --no-push --skip-build
EOF
}

# Parse arguments
for arg in "$@"; do
    case "$arg" in
        patch|minor|major)
            BUMP_TYPE="$arg"
            ;;
        --dry-run)
            DRY_RUN=true
            ;;
        --no-push)
            NO_PUSH=true
            ;;
        --skip-build)
            SKIP_BUILD=true
            ;;
        --allow-dirty)
            ALLOW_DIRTY=true
            ;;
        --reconcile-unreleased)
            RECONCILE_UNRELEASED=true
            ;;
        --help|-h)
            print_help
            exit 0
            ;;
        *)
            if [[ "$arg" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
                BUMP_TYPE="$arg"
            else
                echo -e "${RED}Unknown or invalid parameter: $arg${NC}"
                print_help
                exit 1
            fi
            ;;
    esac
done

echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${CYAN}${BOLD}🚀 ROUTER CHECK — RELEASE CYCLE ORCHESTRATOR${NC}"
echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

if [ "$DRY_RUN" = true ]; then
    echo -e "${YELLOW}⚠️  DRY-RUN MODE ACTIVE: No permanent changes will be applied.${NC}\n"
fi

# ==============================================================================
# STEP 1: PREFLIGHT & ENVIRONMENT CHECKS
# ==============================================================================
echo -e "${BLUE}${BOLD}[1/7] Environment and Preflight Checks...${NC}"

# CLI tools check
for tool in git swift ditto shasum; do
    if ! command -v "$tool" > /dev/null 2>&1; then
        echo -e "${RED}❌ Required CLI tool not found: $tool${NC}"
        exit 1
    fi
done

if ! command -v gh > /dev/null 2>&1; then
    echo -e "${YELLOW}⚠️  'gh' (GitHub CLI) not found. Releases cannot be published to GitHub.${NC}"
    if [ "$NO_PUSH" = false ] && [ "$DRY_RUN" = false ]; then
        echo -e "${YELLOW}Proceeding in local-only mode or run with '--no-push'.${NC}"
    fi
fi

# Git working tree check
if [ "$ALLOW_DIRTY" = false ] && [ "$DRY_RUN" = false ]; then
    if [ -n "$(git status --porcelain)" ]; then
        echo -e "${RED}❌ Git working tree has uncommitted changes!${NC}"
        echo -e "   Please commit or stash your changes before releasing."
        echo -e "   (Use '--allow-dirty' or '--dry-run' for testing)"
        exit 1
    fi
fi

# Active branch check: releases must run from the configured release branch.
CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
if [ "$CURRENT_BRANCH" != "$RELEASE_BRANCH" ]; then
    echo -e "${RED}❌ Releases must run from '${RELEASE_BRANCH}' (current branch: '${CURRENT_BRANCH:-detached}').${NC}"
    echo -e "   Check out '${RELEASE_BRANCH}' or set RELEASE_BRANCH explicitly."
    exit 1
fi

if [ "$NO_PUSH" = false ] && [ "$DRY_RUN" = false ]; then
    if ! git remote get-url origin >/dev/null 2>&1; then
        echo -e "${RED}❌ The 'origin' remote is required for push releases (use --no-push for local-only releases).${NC}"
        exit 1
    fi
fi

if [ "$DRY_RUN" = false ] && [ -f "$CHANGELOG_FILE" ] && grep -q '^## \[Unreleased\]' "$CHANGELOG_FILE"; then
    if [ "$RECONCILE_UNRELEASED" = false ]; then
        echo -e "${RED}❌ CHANGELOG.md still contains a ## [Unreleased] section.${NC}"
        echo -e "   Reconcile it during an owner-approved release, then re-run with --reconcile-unreleased."
        exit 1
    fi
fi

echo -e "${GREEN}✅ Environment checks passed.${NC}"

# ==============================================================================
# STEP 2: VERSION CALCULATION (SEMVER)
# ==============================================================================
echo -e "\n${BLUE}${BOLD}[2/7] Semantic Versioning (SemVer)...${NC}"

CURRENT_VERSION=$(cat "$VERSION_FILE" 2>/dev/null || echo "1.0.0")
CURRENT_BUILD=$(cat "$BUILD_FILE" 2>/dev/null || echo "1")

bump_version() {
    local cur="$1"
    local mode="$2"
    local major minor patch
    IFS="." read -r major minor patch <<< "$cur"
    patch=${patch:-0}
    minor=${minor:-0}
    major=${major:-0}

    case "$mode" in
        patch)
            echo "${major}.${minor}.$((patch + 1))"
            ;;
        minor)
            echo "${major}.$((minor + 1)).0"
            ;;
        major)
            echo "$((major + 1)).0.0"
            ;;
        *)
            echo "$mode"
            ;;
    esac
}

NEW_VERSION=$(bump_version "$CURRENT_VERSION" "$BUMP_TYPE")
NEW_BUILD=$((CURRENT_BUILD + 1))

echo -e "   Current Version : ${BOLD}v${CURRENT_VERSION} (Build ${CURRENT_BUILD})${NC}"
echo -e "   New Version     : ${GREEN}${BOLD}v${NEW_VERSION} (Build ${NEW_BUILD})${NC}"

TAG_NAME="v${NEW_VERSION}"
if git rev-parse -q --verify "refs/tags/${TAG_NAME}" >/dev/null 2>&1; then
    echo -e "${RED}❌ Tag ${TAG_NAME} already exists locally. Refusing to overwrite an existing tag.${NC}"
    exit 1
fi

HAS_REMOTE=$(git remote 2>/dev/null || true)
if [ -n "$HAS_REMOTE" ] && [ "$NO_PUSH" = false ] && [ "$DRY_RUN" = false ]; then
    if ! REMOTE_TAG=$(git ls-remote --tags origin "refs/tags/${TAG_NAME}" 2>&1); then
        echo -e "${RED}❌ Could not reach origin to verify existing tags; refusing to release.${NC}"
        echo -e "   ${REMOTE_TAG}"
        exit 1
    fi
    if [ -n "$REMOTE_TAG" ]; then
        echo -e "${RED}❌ Tag ${TAG_NAME} already exists on origin. Refusing to overwrite an existing tag.${NC}"
        exit 1
    fi
fi

# ==============================================================================
# STEP 3: CONVENTIONAL COMMITS & CHANGELOG GENERATION
# ==============================================================================
echo -e "\n${BLUE}${BOLD}[3/7] Parsing Conventional Commits & Generating Changelog...${NC}"

PREV_TAG=$(git describe --tags --abbrev=0 2>/dev/null || echo "")

LOG_RANGE="HEAD"
if [ -n "$PREV_TAG" ]; then
    LOG_RANGE="${PREV_TAG}..HEAD"
    echo -e "   Previous Tag    : ${BOLD}${PREV_TAG}${NC}"
else
    echo -e "   Previous Tag    : ${YELLOW}(Initial release - parsing full git history)${NC}"
fi

FEATS=()
FIXES=()
PERFS=()
CHORES=()
OTHERS=()

while IFS='|' read -r subject hash; do
    [ -z "$subject" ] && continue
    case "$subject" in
        chore\(release\)*|"chore: release"*)
            # Skip automated release commits
            continue
            ;;
        feat*|Feat*)
            FEATS+=("- ${subject} (\`${hash}\`)")
            ;;
        fix*|Fix*)
            FIXES+=("- ${subject} (\`${hash}\`)")
            ;;
        perf*|refactor*|Perf*|Refactor*)
            PERFS+=("- ${subject} (\`${hash}\`)")
            ;;
        chore*|docs*|build*|ci*|test*|style*|Chore*|Docs*)
            CHORES+=("- ${subject} (\`${hash}\`)")
            ;;
        *)
            OTHERS+=("- ${subject} (\`${hash}\`)")
            ;;
    esac
done < <(git log --pretty=format:"%s|%h" "$LOG_RANGE" 2>/dev/null || true)

TODAY=$(date +%Y-%m-%d)
RELEASE_NOTES="## [v${NEW_VERSION}] - ${TODAY}\n\n"

if [ ${#FEATS[@]} -gt 0 ]; then
    RELEASE_NOTES+="### 🚀 Features\n"
    for item in "${FEATS[@]}"; do
        RELEASE_NOTES+="${item}\n"
    done
    RELEASE_NOTES+="\n"
fi

if [ ${#FIXES[@]} -gt 0 ]; then
    RELEASE_NOTES+="### 🐛 Bug Fixes\n"
    for item in "${FIXES[@]}"; do
        RELEASE_NOTES+="${item}\n"
    done
    RELEASE_NOTES+="\n"
fi

if [ ${#PERFS[@]} -gt 0 ]; then
    RELEASE_NOTES+="### ⚡ Performance & Refactoring\n"
    for item in "${PERFS[@]}"; do
        RELEASE_NOTES+="${item}\n"
    done
    RELEASE_NOTES+="\n"
fi

if [ ${#CHORES[@]} -gt 0 ]; then
    RELEASE_NOTES+="### 🔧 Maintenance & Tooling\n"
    for item in "${CHORES[@]}"; do
        RELEASE_NOTES+="${item}\n"
    done
    RELEASE_NOTES+="\n"
fi

if [ ${#OTHERS[@]} -gt 0 ]; then
    RELEASE_NOTES+="### 📦 Other Changes\n"
    for item in "${OTHERS[@]}"; do
        RELEASE_NOTES+="${item}\n"
    done
    RELEASE_NOTES+="\n"
fi

# Append macOS Gatekeeper guidance for end users
RELEASE_NOTES+="---\n\n"
RELEASE_NOTES+="### 🍏 macOS Installation & Gatekeeper Note\n"
RELEASE_NOTES+="Because this open-source build is distributed outside the Mac App Store without a paid Apple Developer ID, macOS Gatekeeper may show a warning (*\"Apple could not verify...\"*) on first launch.\n\n"
RELEASE_NOTES+="**To open the app, run the command in Terminal that matches where the app is installed.**\n\n"
RELEASE_NOTES+="For \`/Applications\`:\n"
RELEASE_NOTES+="\`\`\`bash\nxattr -cr \"/Applications/Router Check.app\"\n\`\`\`\n\n"
RELEASE_NOTES+="For \`~/Applications\` (use \`\$HOME\`, because \`~\` is not expanded inside quotes):\n"
RELEASE_NOTES+="\`\`\`bash\nxattr -cr \"\$HOME/Applications/Router Check.app\"\n\`\`\`\n"
RELEASE_NOTES+="*Alternatively, open **System Settings ➔ Privacy & Security** and click **Open Anyway**.* \n\n"

if [ ${#FEATS[@]} -eq 0 ] && [ ${#FIXES[@]} -eq 0 ] && [ ${#PERFS[@]} -eq 0 ] && [ ${#CHORES[@]} -eq 0 ] && [ ${#OTHERS[@]} -eq 0 ]; then
    RELEASE_NOTES+="### 📦 Changes\n- Release v${NEW_VERSION} of Router Check.\n\n"
fi

BUILD_DIR="$PROJECT_ROOT/.build"
if [ "$DRY_RUN" = false ]; then
    mkdir -p "$BUILD_DIR"
    RELEASE_NOTES_FILE="$BUILD_DIR/release-notes-v${NEW_VERSION}.md"
    printf "%b" "$RELEASE_NOTES" > "$RELEASE_NOTES_FILE"
    echo -e "   📄 Release Notes Prepared (${RELEASE_NOTES_FILE})"
else
    RELEASE_NOTES_FILE=""
    echo -e "${YELLOW}ℹ️  DRY-RUN: Release notes not written to disk.${NC}"
fi

HEADER="# Changelog\n\nAll notable changes to the Router Check for macOS project will be documented in this file.\nThe format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).\n"

if [ "$DRY_RUN" = false ]; then
    if [ ! -f "$CHANGELOG_FILE" ]; then
        printf "%b\n%b\n" "$HEADER" "$RELEASE_NOTES" > "$CHANGELOG_FILE"
    elif ! grep -q "## \[v${NEW_VERSION}\]" "$CHANGELOG_FILE"; then
        if [ "$RECONCILE_UNRELEASED" = true ] && grep -q '^## \[Unreleased\]' "$CHANGELOG_FILE"; then
            BODY=$(awk '
                NR <= 4 { next }
                /^## \[Unreleased\]/ { skip = 1; next }
                skip && /^## \[/ { skip = 0 }
                skip { next }
                { print }
            ' "$CHANGELOG_FILE" 2>/dev/null || cat "$CHANGELOG_FILE")
        else
            BODY=$(awk 'NR>4' "$CHANGELOG_FILE" 2>/dev/null || cat "$CHANGELOG_FILE")
        fi
        printf "%b\n%b\n%s\n" "$HEADER" "$RELEASE_NOTES" "$BODY" > "$CHANGELOG_FILE"
    fi
    echo -e "${GREEN}✅ CHANGELOG.md updated.${NC}"
else
    echo -e "${YELLOW}ℹ️  DRY-RUN: CHANGELOG.md write skipped.${NC}"
fi

# ==============================================================================
# STEP 4: UPDATE PROJECT METADATA
# ==============================================================================
echo -e "\n${BLUE}${BOLD}[4/7] Updating Project Version Metadata...${NC}"

if [ "$DRY_RUN" = false ]; then
    echo "$NEW_VERSION" > "$VERSION_FILE"
    echo "$NEW_BUILD" > "$BUILD_FILE"
    echo -e "${GREEN}✅ Version files updated (VERSION: $NEW_VERSION, BUILD_NUMBER: $NEW_BUILD).${NC}"
else
    echo -e "${YELLOW}ℹ️  DRY-RUN: Version files update skipped.${NC}"
fi

# ==============================================================================
# STEP 5: COMPILE RELEASE AND PACKAGE ARTIFACTS
# ==============================================================================
echo -e "\n${BLUE}${BOLD}[5/7] Release Build and Packaging Artifacts...${NC}"

DIST_ZIP="$PROJECT_ROOT/dist/Router-Check-v${NEW_VERSION}-macOS.zip"
DIST_SHA="$PROJECT_ROOT/dist/Router-Check-v${NEW_VERSION}-macOS.zip.sha256"

if [ "$SKIP_BUILD" = false ]; then
    if [ "$DRY_RUN" = false ]; then
        "$SCRIPT_DIR/package.sh" --version "$NEW_VERSION"
    else
        echo -e "${YELLOW}ℹ️  DRY-RUN: Packaging step simulated (skipped).${NC}"
    fi
else
    echo -e "${YELLOW}ℹ️  --skip-build: Build and packaging skipped.${NC}"
fi

# ==============================================================================
# STEP 6: GIT COMMIT AND ANNOTATED TAG
# ==============================================================================
echo -e "\n${BLUE}${BOLD}[6/7] Creating Git Commit and Tag...${NC}"

COMMIT_MSG="chore(release): ${TAG_NAME}"

if [ "$DRY_RUN" = false ]; then
    if ! git add "$VERSION_FILE" "$BUILD_FILE" "$CHANGELOG_FILE"; then
        echo -e "${RED}❌ Failed to stage release files.${NC}"
        exit 1
    fi
    if ! git commit -m "$COMMIT_MSG"; then
        echo -e "${RED}❌ Release commit failed. Aborting before tag creation.${NC}"
        exit 1
    fi
    RELEASE_COMMIT=$(git rev-parse HEAD)
    echo -e "   ✅ Commit created: ${BOLD}${COMMIT_MSG}${NC}"

    if git rev-parse -q --verify "refs/tags/${TAG_NAME}" >/dev/null 2>&1; then
        echo -e "${RED}❌ Tag ${TAG_NAME} already exists. Refusing to overwrite an existing tag.${NC}"
        exit 1
    fi
    if ! git tag -a "$TAG_NAME" -m "Release ${TAG_NAME}"; then
        echo -e "${RED}❌ Failed to create tag ${TAG_NAME}.${NC}"
        exit 1
    fi
    TAG_COMMIT=$(git rev-list -n 1 "$TAG_NAME")
    if [ "$TAG_COMMIT" != "$RELEASE_COMMIT" ]; then
        echo -e "${RED}❌ Tag ${TAG_NAME} points to ${TAG_COMMIT}, expected ${RELEASE_COMMIT}.${NC}"
        exit 1
    fi
    echo -e "${GREEN}✅ Git tag created: ${BOLD}${TAG_NAME}${NC}"
else
    echo -e "${YELLOW}ℹ️  DRY-RUN: git commit/tag skipped (no files, commits, or tags created).${NC}"
fi

# ==============================================================================
# STEP 7: PUSH AND GITHUB RELEASE
# ==============================================================================
echo -e "\n${BLUE}${BOLD}[7/7] Git Push and GitHub Release...${NC}"

if [ "$NO_PUSH" = false ] && [ "$DRY_RUN" = false ] && [ -n "$HAS_REMOTE" ]; then
    echo -e "${BLUE}📤 Pushing git branch and tag to origin...${NC}"
    git push origin "$CURRENT_BRANCH"
    git push origin "$TAG_NAME"
    echo -e "${GREEN}✅ Git push completed.${NC}"

    if command -v gh > /dev/null 2>&1; then
        echo -e "${BLUE}🚀 Publishing GitHub Release via gh CLI...${NC}"

        if [ ! -f "$DIST_ZIP" ] && [ ! -f "$DIST_SHA" ]; then
            echo -e "${YELLOW}⚠️  No release assets found; skipping GitHub Release creation/attachment.${NC}"
        else
            if gh release view "$TAG_NAME" > /dev/null 2>&1; then
                echo -e "${YELLOW}ℹ️  Updating existing GitHub release...${NC}"
                gh release edit "$TAG_NAME" --title "Router Check ${TAG_NAME}" --notes-file "$RELEASE_NOTES_FILE"
                if [ -f "$DIST_ZIP" ]; then
                    gh release upload "$TAG_NAME" "$DIST_ZIP" --clobber
                fi
                if [ -f "$DIST_SHA" ]; then
                    gh release upload "$TAG_NAME" "$DIST_SHA" --clobber
                fi
            else
                if [ -f "$DIST_ZIP" ] && [ -f "$DIST_SHA" ]; then
                    gh release create "$TAG_NAME" "$DIST_ZIP" "$DIST_SHA" \
                        --title "Router Check ${TAG_NAME}" \
                        --notes-file "$RELEASE_NOTES_FILE"
                elif [ -f "$DIST_ZIP" ]; then
                    gh release create "$TAG_NAME" "$DIST_ZIP" \
                        --title "Router Check ${TAG_NAME}" \
                        --notes-file "$RELEASE_NOTES_FILE"
                else
                    gh release create "$TAG_NAME" "$DIST_SHA" \
                        --title "Router Check ${TAG_NAME}" \
                        --notes-file "$RELEASE_NOTES_FILE"
                fi
            fi

            echo -e "${GREEN}✅ GitHub Release created successfully!${NC}"
            gh release view "$TAG_NAME" --web 2>/dev/null || true
        fi
    fi
else
    echo -e "${YELLOW}ℹ️  Remote push or GitHub release skipped (${NO_PUSH:+--no-push }${DRY_RUN:+--dry-run }${HAS_REMOTE:-no git remote configured}).${NC}"
    echo -e "   To push manually when a remote is configured:"
    echo -e "   git push origin $CURRENT_BRANCH && git push origin $TAG_NAME"
    if [ -f "$DIST_ZIP" ]; then
        echo -e "   gh release create $TAG_NAME \"$DIST_ZIP\" \"$DIST_SHA\" --title \"Router Check $TAG_NAME\" --notes-file \"$RELEASE_NOTES_FILE\""
    fi
fi

echo -e "\n${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}${BOLD}🎉 RELEASE CYCLE COMPLETED SUCCESSFULLY: ${TAG_NAME}${NC}"
echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "   📦 Distribution Archive : ${DIST_ZIP:-'Not built'}"
echo -e "   🏷️  Git Tag              : ${TAG_NAME}"
echo -e "   📄 Changelog            : ${CHANGELOG_FILE}"
echo ""
