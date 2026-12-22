#!/usr/bin/env bash
set -euo pipefail

# Purpose:    Manage issue-scoped git worktrees outside the repository root.
# SideEffect: Creates/removes sibling dirs (<repo>-worktrees/issue-<N>),
#             manages local branches, copies .env/.env.local, and runs lockfile install.
# Runtime:    Bash 3.2+ (macOS), git 2.x; optional: gh, pnpm, npm.
# Exit codes: 0 ok | 1 usage/validation error | 2 repo/state conflict

DEFAULT_BASE_BRANCH="${WORKTREE_BASE_BRANCH:-main}"
DEFAULT_REMOTE="${WORKTREE_REMOTE:-origin}"
DEFAULT_TYPE="feat"

EXIT_OK=0
EXIT_USAGE=1
EXIT_STATE=2

die() {
  local code="${2:-$EXIT_USAGE}"
  echo "ERROR: $1" >&2
  exit "$code"
}

die_usage() {
  die "$1" "$EXIT_USAGE"
}

die_state() {
  die "$1" "$EXIT_STATE"
}

info() {
  echo "INFO: $*"
}

warn() {
  echo "WARN: $*" >&2
}

usage() {
  cat <<'EOF'
Usage:
  scripts/worktree.sh create <issue> [slug] [--type <type>] [--base <branch>] [--no-fetch] [--no-gh] [--no-install]
  scripts/worktree.sh list
  scripts/worktree.sh remove <issue> [--force]
  scripts/worktree.sh sync [--base <branch>]

Commands:
  create   Create worktree (<repo>-worktrees/issue-<N>) and branch (<type>/issue-<N>[-<slug>]).
           If [slug] is omitted and gh + origin are available, generates slug from issue title.
           Auto-copies .env/.env.local (root and apps/*) and runs lockfile install if present.
  list     List all worktrees with role, branch, clean/dirty status, and path.
  remove   Remove issue worktree, prune metadata, and delete local branch if merged.
  sync     Fetch/prune remote (if configured), prune stale worktrees, and show behind/ahead counts.

Options:
  --type <type>    Branch prefix: feat|fix|docs|chore|refactor|test (default: feat)
  --base <branch>  Base branch name (default: main; env: WORKTREE_BASE_BRANCH)
  --no-fetch       Skip `git fetch` and use local base branch (create only)
  --no-gh          Skip `gh issue view` slug generation (create only)
  --no-install     Skip dependency install (create only)
  --force          Remove even if dirty or unmerged; unmerged branch is still preserved (remove only)

Examples:
  scripts/worktree.sh create 12 consent-api
  scripts/worktree.sh create 15 --type fix --no-install
  scripts/worktree.sh sync
  scripts/worktree.sh remove 12

Exit codes:
  0  Success
  1  Usage or input validation error
  2  Repository state, conflict, or missing resource error
EOF
}

resolve_repo_paths() {
  local common_dir
  common_dir="$(git rev-parse --git-common-dir 2>/dev/null)" || die_state "Not inside a Git repository."

  if [ "$common_dir" = ".git" ]; then
    MAIN_ROOT="$(pwd -P)"
  else
    common_dir="$(cd "$common_dir" && pwd -P)"
    MAIN_ROOT="$(dirname "$common_dir")"
  fi

  REPO_NAME="$(basename "$MAIN_ROOT")"
  WORKTREES_ROOT="$(dirname "$MAIN_ROOT")/${REPO_NAME}-worktrees"
}

has_remote() {
  local remote="$1"
  git -C "$MAIN_ROOT" remote get-url "$remote" >/dev/null 2>&1
}

validate_issue() {
  local issue="$1"
  if ! printf '%s' "$issue" | grep -Eq '^[1-9][0-9]*$'; then
    die "Invalid issue number '$issue'. Must be a positive integer."
  fi
}

validate_type() {
  local type="$1"
  case "$type" in
    feat|fix|docs|chore|refactor|test) ;;
    *)
      die "Invalid type '$type'. Allowed values: feat, fix, docs, chore, refactor, test."
      ;;
  esac
}

slugify() {
  local input="$1"
  local result
  result="$(printf '%s' "$input" \
    | tr '[:upper:]' '[:lower:]' \
    | LC_ALL=C sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
  # Limit length to 40 chars without trailing hyphen
  result="$(printf '%s' "$result" | cut -c1-40 | sed -E 's/-+$//')"
  printf '%s' "$result"
}

generate_slug_from_issue() {
  local issue="$1"
  local title slug

  if ! command -v gh >/dev/null 2>&1; then
    return 0
  fi
  if ! has_remote "$DEFAULT_REMOTE"; then
    return 0
  fi

  if ! title="$(git -C "$MAIN_ROOT" -c core.pager=cat config --get "remote.${DEFAULT_REMOTE}.url" >/dev/null 2>&1 && (cd "$MAIN_ROOT" && gh issue view "$issue" --json title --jq '.title' 2>/dev/null))"; then
    warn "Could not fetch title for Issue #${issue} via 'gh issue view'. Proceeding without slug."
    return 0
  fi

  slug="$(slugify "$title")"
  if [ -z "$slug" ]; then
    warn "Issue #${issue} title could not produce an ASCII slug. Proceeding without slug."
    return 0
  fi

  printf '%s' "$slug"
}

resolve_base_ref() {
  local base="$1"
  local do_fetch="$2"

  if has_remote "$DEFAULT_REMOTE"; then
    if [ "$do_fetch" -eq 1 ]; then
      info "Fetching ${DEFAULT_REMOTE}/${base}..."
      git -C "$MAIN_ROOT" fetch "$DEFAULT_REMOTE" "$base"
    fi
    if git -C "$MAIN_ROOT" show-ref --verify --quiet "refs/remotes/${DEFAULT_REMOTE}/${base}"; then
      printf 'refs/remotes/%s/%s' "$DEFAULT_REMOTE" "$base"
      return 0
    fi
    die_state "Remote branch '${DEFAULT_REMOTE}/${base}' not found. Refusing to silently fall back to local '${base}'."
  fi

  warn "Remote '${DEFAULT_REMOTE}' is not configured. Using local branch '${base}'."
  if git -C "$MAIN_ROOT" show-ref --verify --quiet "refs/heads/${base}"; then
    printf 'refs/heads/%s' "$base"
    return 0
  fi
  die_state "Local base branch '${base}' not found."
}

find_existing_branch_for_issue() {
  local issue="$1"
  git -C "$MAIN_ROOT" for-each-ref --format='%(refname:short)' 'refs/heads/' \
    | grep -E "^[^/]+/issue-${issue}($|-)" || true
}

copy_env_file_if_exists() {
  local src="$1"
  local rel="$2"
  local target_root="$3"
  local dst="${target_root}/${rel}"

  if [ -f "$src" ] && [ ! -e "$dst" ]; then
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    info "Copied env file: ${rel}"
  fi
}

copy_env_files() {
  local target_root="$1"
  local name app_dir

  for name in .env .env.local; do
    copy_env_file_if_exists "${MAIN_ROOT}/${name}" "$name" "$target_root"
  done

  if [ -d "${MAIN_ROOT}/apps" ]; then
    for app_dir in "${MAIN_ROOT}"/apps/*; do
      [ -d "$app_dir" ] || continue
      for name in .env .env.local; do
        copy_env_file_if_exists "${app_dir}/${name}" "apps/$(basename "$app_dir")/${name}" "$target_root"
      done
    done
  fi
}

install_deps() {
  local target_root="$1"

  if [ -f "${target_root}/pnpm-lock.yaml" ]; then
    if command -v pnpm >/dev/null 2>&1; then
      info "Running 'pnpm install --frozen-lockfile'..."
      (cd "$target_root" && pnpm install --frozen-lockfile)
    else
      warn "pnpm-lock.yaml found, but 'pnpm' is not installed. Skipping dependency install."
    fi
  elif [ -f "${target_root}/package-lock.json" ]; then
    if command -v npm >/dev/null 2>&1; then
      info "Running 'npm ci'..."
      (cd "$target_root" && npm ci)
    else
      warn "package-lock.json found, but 'npm' is not installed. Skipping dependency install."
    fi
  else
    info "No lockfile found. Skipping dependency install."
  fi
}

cmd_create() {
  local issue=""
  local raw_slug=""
  local slug=""
  local type="$DEFAULT_TYPE"
  local base="$DEFAULT_BASE_BRANCH"
  local do_fetch=1
  local use_gh=1
  local do_install=1

  while [ $# -gt 0 ]; do
    case "$1" in
      --type)
        [ $# -ge 2 ] || die "--type requires a value."
        type="$2"
        shift 2
        ;;
      --base)
        [ $# -ge 2 ] || die "--base requires a value."
        base="$2"
        shift 2
        ;;
      --no-fetch)
        do_fetch=0
        shift
        ;;
      --no-gh)
        use_gh=0
        shift
        ;;
      --no-install)
        do_install=0
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -*)
        die "Unknown option for create: $1"
        ;;
      *)
        if [ -z "$issue" ]; then
          issue="$1"
        elif [ -z "$raw_slug" ]; then
          raw_slug="$1"
        else
          die "Unexpected argument: $1"
        fi
        shift
        ;;
    esac
  done

  [ -n "$issue" ] || die "Issue number is required. Usage: scripts/worktree.sh create <issue> [slug] [--type <type>]"
  validate_issue "$issue"
  validate_type "$type"

  if [ -n "$raw_slug" ]; then
    slug="$(slugify "$raw_slug")"
    [ -n "$slug" ] || die "Provided slug '$raw_slug' becomes empty after sanitization."
  elif [ "$use_gh" -eq 1 ]; then
    slug="$(generate_slug_from_issue "$issue")"
  fi

  local branch worktree_path existing_branch start_point
  if [ -n "$slug" ]; then
    branch="${type}/issue-${issue}-${slug}"
  else
    branch="${type}/issue-${issue}"
  fi
  worktree_path="${WORKTREES_ROOT}/issue-${issue}"

  if [ -e "$worktree_path" ]; then
    die_state "Worktree path already exists: ${worktree_path}"
  fi

  existing_branch="$(find_existing_branch_for_issue "$issue")"
  if [ -n "$existing_branch" ]; then
    die_state "A local branch for Issue #${issue} already exists: ${existing_branch}"
  fi

  start_point="$(resolve_base_ref "$base" "$do_fetch")"

  mkdir -p "$WORKTREES_ROOT"
  info "Creating worktree '${worktree_path}' on branch '${branch}' from '${start_point}'..."
  git -C "$MAIN_ROOT" worktree add -b "$branch" "$worktree_path" "$start_point"

  copy_env_files "$worktree_path"

  if [ "$do_install" -eq 1 ]; then
    install_deps "$worktree_path"
  else
    info "Skipping dependency install (--no-install)."
  fi

  echo ""
  echo "Created worktree:"
  echo "  Branch: ${branch}"
  echo "  Path:   ${worktree_path}"
  echo ""
  echo "Next steps:"
  echo "  cd ${worktree_path}"
}

cmd_list() {
  local wt_path="" wt_branch="" line dirty label

  printf '%-10s %-35s %-8s %s\n' "ROLE" "BRANCH" "STATUS" "PATH"
  printf '%-10s %-35s %-8s %s\n' "----" "------" "------" "----"

  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      worktree\ *)
        wt_path="${line#worktree }"
        wt_branch="(detached)"
        ;;
      branch\ *)
        wt_branch="${line#branch refs/heads/}"
        ;;
      "")
        if [ -n "$wt_path" ]; then
          if [ "$wt_path" = "$MAIN_ROOT" ]; then
            label="main"
          else
            label="worktree"
          fi
          if [ -d "$wt_path" ] && [ -n "$(git -C "$wt_path" status --porcelain 2>/dev/null)" ]; then
            dirty="dirty"
          else
            dirty="clean"
          fi
          printf '%-10s %-35s %-8s %s\n' "$label" "$wt_branch" "$dirty" "$wt_path"
          wt_path=""
          wt_branch=""
        fi
        ;;
    esac
  done < <(git -C "$MAIN_ROOT" worktree list --porcelain; printf '\n')
}

cmd_remove() {
  local issue=""
  local force=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --force)
        force=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -*)
        die "Unknown option for remove: $1"
        ;;
      *)
        [ -z "$issue" ] || die "Unexpected argument: $1"
        issue="$1"
        shift
        ;;
    esac
  done

  [ -n "$issue" ] || die "Issue number is required. Usage: scripts/worktree.sh remove <issue> [--force]"
  validate_issue "$issue"

  local worktree_path="${WORKTREES_ROOT}/issue-${issue}"
  if [ "$worktree_path" = "$MAIN_ROOT" ]; then
    die_state "Refusing to remove the main worktree."
  fi

  local registered=0 branch="" line wt_path="" wt_branch=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      worktree\ *)
        wt_path="${line#worktree }"
        wt_branch=""
        ;;
      branch\ *)
        wt_branch="${line#branch refs/heads/}"
        ;;
      "")
        if [ "$wt_path" = "$worktree_path" ]; then
          registered=1
          branch="$wt_branch"
        fi
        wt_path=""
        wt_branch=""
        ;;
    esac
  done < <(git -C "$MAIN_ROOT" worktree list --porcelain; printf '\n')

  if [ "$registered" -eq 0 ] && [ ! -e "$worktree_path" ]; then
    die_state "Worktree for Issue #${issue} not found at ${worktree_path}"
  fi

  if [ -d "$worktree_path" ]; then
    if [ -n "$(git -C "$worktree_path" status --porcelain 2>/dev/null)" ]; then
      if [ "$force" -eq 0 ]; then
        die_state "Worktree '${worktree_path}' has uncommitted changes. Commit/stash them or re-run with --force."
      fi
      warn "Removing worktree with uncommitted changes (--force)."
    fi
  fi

  local base_ref="" merged=0
  if has_remote "$DEFAULT_REMOTE" && git -C "$MAIN_ROOT" show-ref --verify --quiet "refs/remotes/${DEFAULT_REMOTE}/${DEFAULT_BASE_BRANCH}"; then
    base_ref="refs/remotes/${DEFAULT_REMOTE}/${DEFAULT_BASE_BRANCH}"
  elif git -C "$MAIN_ROOT" show-ref --verify --quiet "refs/heads/${DEFAULT_BASE_BRANCH}"; then
    base_ref="refs/heads/${DEFAULT_BASE_BRANCH}"
  fi

  if [ -n "$branch" ] && [ -n "$base_ref" ]; then
    if git -C "$MAIN_ROOT" merge-base --is-ancestor "refs/heads/${branch}" "$base_ref"; then
      merged=1
    elif [ "$force" -eq 0 ]; then
      die_state "Branch '${branch}' is not merged into '${base_ref#refs/}'. Merge it first or re-run with --force (branch itself will be preserved)."
    fi
  fi

  if [ "$registered" -eq 1 ]; then
    if [ "$force" -eq 1 ]; then
      git -C "$MAIN_ROOT" worktree remove --force "$worktree_path"
    else
      git -C "$MAIN_ROOT" worktree remove "$worktree_path"
    fi
  fi

  git -C "$MAIN_ROOT" worktree prune
  info "Removed worktree: ${worktree_path}"

  if [ -n "$branch" ]; then
    if [ "$merged" -eq 1 ]; then
      git -C "$MAIN_ROOT" branch -d "$branch"
      info "Deleted merged local branch: ${branch}"
    else
      warn "Local branch '${branch}' is NOT merged and was preserved. Delete manually if intended: git branch -D ${branch}"
    fi
  fi
}

cmd_sync() {
  local base="$DEFAULT_BASE_BRANCH"

  while [ $# -gt 0 ]; do
    case "$1" in
      --base)
        [ $# -ge 2 ] || die "--base requires a value."
        base="$2"
        shift 2
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -*)
        die "Unknown option for sync: $1"
        ;;
      *)
        die "Unexpected argument: $1"
        ;;
    esac
  done

  local base_ref=""
  if has_remote "$DEFAULT_REMOTE"; then
    info "Fetching and pruning from '${DEFAULT_REMOTE}'..."
    git -C "$MAIN_ROOT" fetch --prune "$DEFAULT_REMOTE"
    if git -C "$MAIN_ROOT" show-ref --verify --quiet "refs/remotes/${DEFAULT_REMOTE}/${base}"; then
      base_ref="refs/remotes/${DEFAULT_REMOTE}/${base}"
    fi
  else
    warn "Remote '${DEFAULT_REMOTE}' is not configured. Skipping fetch."
    if git -C "$MAIN_ROOT" show-ref --verify --quiet "refs/heads/${base}"; then
      base_ref="refs/heads/${base}"
    fi
  fi

  git -C "$MAIN_ROOT" worktree prune

  if [ -z "$base_ref" ]; then
    warn "Base ref for '${base}' not found. Cannot compute ahead/behind counts."
    return 0
  fi

  echo "Base ref: ${base_ref#refs/}"
  printf '%-35s %-12s %-12s %s\n' "BRANCH" "BEHIND" "AHEAD" "PATH"
  printf '%-35s %-12s %-12s %s\n' "------" "------" "-----" "----"

  local wt_path="" wt_branch="" line counts behind ahead
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      worktree\ *)
        wt_path="${line#worktree }"
        wt_branch="(detached)"
        ;;
      branch\ *)
        wt_branch="${line#branch refs/heads/}"
        ;;
      "")
        if [ -n "$wt_path" ]; then
          counts="$(git -C "$wt_path" rev-list --left-right --count "${base_ref}...HEAD" 2>/dev/null || echo "? ?")"
          behind="$(printf '%s' "$counts" | awk '{print $1}')"
          ahead="$(printf '%s' "$counts" | awk '{print $2}')"
          printf '%-35s %-12s %-12s %s\n' "$wt_branch" "$behind" "$ahead" "$wt_path"
          wt_path=""
          wt_branch=""
        fi
        ;;
    esac
  done < <(git -C "$MAIN_ROOT" worktree list --porcelain; printf '\n')
}

main() {
  if [ $# -lt 1 ]; then
    usage
    exit 1
  fi

  local subcommand="$1"
  shift

  case "$subcommand" in
    -h|--help|help)
      usage
      exit 0
      ;;
  esac

  resolve_repo_paths

  case "$subcommand" in
    create)
      cmd_create "$@"
      ;;
    list)
      cmd_list "$@"
      ;;
    remove)
      cmd_remove "$@"
      ;;
    sync)
      cmd_sync "$@"
      ;;
    *)
      die "Unknown subcommand '${subcommand}'. Run with --help for usage."
      ;;
  esac
}

main "$@"
