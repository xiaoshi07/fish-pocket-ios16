# Sourced by the local build scripts: loads this machine's private settings from
# `.env.local` at the repository root (git-ignored; `.env.local.example` lists what
# goes in it). Claude Code copies it into the worktrees it creates (.worktreeinclude).
# A variable already set in the environment wins over the file.
local_env_load() {
  local file="$1/.env.local" line key value
  if [ -f "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in ''|'#'*) continue ;; esac
      key="${line%%=*}"; value="${line#*=}"
      [[ "$key" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
      [ -n "${!key:-}" ] || export "$key=$value"
    done < "$file"
    echo "local settings: $file"
  else
    echo "local settings: none ($file not found)"
  fi
  # Optional: without it the app runs as a source build does, with no Fish Pocket account.
  if [ -n "${FISH_POCKET_API_URL:-}" ]; then
    echo "Fish Pocket account: on"
  else
    echo "Fish Pocket account: off (optional; set FISH_POCKET_API_URL to turn it on)"
  fi
  local_build_cache
}

# Lets this checkout's Debug builds reuse what other checkouts on this Mac already compiled
# (CLAUDE.md, 本地编译缓存). The shared cache is in app/project.yml; a hit needs the same paths,
# so this maps the checkout's paths to fixed prefixes. Environment variables rather than
# project settings: they reach the SwiftPM packages too, and builds from Xcode, which have
# neither, keep real paths for Xcode's debugger. In lldb, `command source app/lldb/lldbinit`
# maps them back. A value already in the environment (NO) wins.
local_build_cache() {
  local key
  for key in SWIFT_ENABLE_PREFIX_MAPPING SWIFT_ENABLE_PROJECT_PREFIX_MAPPING \
             CLANG_ENABLE_PREFIX_MAPPING CLANG_ENABLE_PROJECT_PREFIX_MAPPING; do
    [ -n "${!key:-}" ] || export "$key=YES"
  done
}
