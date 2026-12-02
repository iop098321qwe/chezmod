#!/usr/bin/env bash

# chezmoi aliases
alias ch='chezmoi'
alias chap='gum confirm "Run chezmoi apply?" && chezmoi apply'
alias chdiff='chezmoi diff --reverse -x scripts --no-pager | delta'

function chd() {
  local source_dir
  if ! source_dir="$(chezmoi source-path)"; then
    echo "Error: failed to determine chezmoi source path."
    return 1
  fi

  cd "$source_dir" || return 1

  command -v yazi >/dev/null 2>&1 || {
    echo "Error: missing yazi"
    return 1
  }

  yazi
}

function chad() {
  for cmd in chezmoi gum; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Error: missing $cmd"; return 1; }
  done

  if [ "$#" -gt 0 ]; then
    gum confirm "Add file(s) with 'chezmoi add'?" || {
      echo "Canceled. No files added."
      return 0
    }

    if ! gum spin --title "Running: chezmoi add" --show-error -- chezmoi add "$@"; then
      echo "Error: chezmoi add failed."
      return 1
    fi
    return 0
  fi

  local globstar_set
  local nullglob_set
  local dotglob_set

  shopt -q globstar; globstar_set=$?
  shopt -q nullglob; nullglob_set=$?
  shopt -q dotglob; dotglob_set=$?

  shopt -s globstar nullglob dotglob

  local -a options=()
  local entry
  for entry in **/*; do
    if [[ "$entry" == ".git" || "$entry" == ".git/"* || "$entry" == */.git || "$entry" == */.git/* ]]; then
      continue
    fi
    options+=("$entry")
  done

  if [ "$globstar_set" -ne 0 ]; then
    shopt -u globstar
  fi
  if [ "$nullglob_set" -ne 0 ]; then
    shopt -u nullglob
  fi
  if [ "$dotglob_set" -ne 0 ]; then
    shopt -u dotglob
  fi

  if [ "${#options[@]}" -eq 0 ]; then
    echo "No files found."
    return 0
  fi

  local selected
  if ! selected="$(printf '%s\n' "${options[@]}" | gum filter --no-limit \
    --header "Select files or directories" \
    --placeholder "Filter...")"; then
    echo "Canceled. No files added."
    return 0
  fi

  if [ -z "$selected" ]; then
    echo "No files selected."
    return 0
  fi

  local -a selected_items=()
  mapfile -t selected_items <<< "$selected"

  if ! printf '%s\n' "Selected items:" "" "${selected_items[@]}" | gum pager --soft-wrap; then
    echo "Error: preview failed."
    return 1
  fi

  gum confirm "Add selected item(s) with 'chezmoi add'?" || {
    echo "Canceled. No files added."
    return 0
  }

  if ! gum spin --title "Running: chezmoi add" --show-error -- chezmoi add -- "${selected_items[@]}"; then
    echo "Error: chezmoi add failed."
    return 1
  fi
}

function chfo() {
  for cmd in chezmoi gum; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Error: missing $cmd"; return 1; }
  done

  if [ "$#" -gt 0 ]; then
    gum confirm "Forget file(s) with 'chezmoi forget'?" || {
      echo "Canceled. No files forgotten."
      return 0
    }

    if ! gum spin --title "Running: chezmoi forget" --show-error -- chezmoi forget --force -- "$@"; then
      echo "Error: chezmoi forget failed."
      return 1
    fi
    return 0
  fi

  local current_dir
  current_dir="${PWD%/}"
  if [ -z "$current_dir" ]; then
    current_dir="/"
  fi

  local path_prefix
  if [ "$current_dir" = "/" ]; then
    path_prefix="/"
  else
    path_prefix="$current_dir/"
  fi

  local managed_output
  if ! managed_output="$(chezmoi managed --path-style=absolute --include=files "$current_dir")"; then
    echo "Error: failed to list managed files."
    return 1
  fi

  local -a options=()
  local entry
  while IFS= read -r entry; do
    [ -z "$entry" ] && continue
    if [[ "$entry" == "$path_prefix"* ]]; then
      options+=("${entry#"$path_prefix"}")
    fi
  done <<< "$managed_output"

  if [ "${#options[@]}" -eq 0 ]; then
    echo "No managed files found."
    return 0
  fi

  local selected
  if ! selected="$(printf '%s\n' "${options[@]}" | gum filter --no-limit \
    --header "Select managed files to forget" \
    --placeholder "Filter...")"; then
    echo "Canceled. No files forgotten."
    return 0
  fi

  if [ -z "$selected" ]; then
    echo "No files selected."
    return 0
  fi

  local -a selected_items=()
  mapfile -t selected_items <<< "$selected"

  if ! printf '%s\n' "Selected items:" "" "${selected_items[@]}" | gum pager --soft-wrap; then
    echo "Error: preview failed."
    return 1
  fi

  gum confirm "Forget selected item(s) with 'chezmoi forget'?" || {
    echo "Canceled. No files forgotten."
    return 0
  }

  local -a selected_paths=()
  local item
  for item in "${selected_items[@]}"; do
    selected_paths+=("$path_prefix$item")
  done

  if ! gum spin --title "Running: chezmoi forget" --show-error -- chezmoi forget --force -- "${selected_paths[@]}"; then
    echo "Error: chezmoi forget failed."
    return 1
  fi
}

function chra() {
  for cmd in chezmoi gum delta bat; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Error: missing $cmd"; return 1; }
  done

  local source_dir
  local monitor_source
  local monitor_hostname
  local monitor_template_dir
  local monitor_template_path
  local monitor_sync_note=""

  if ! source_dir="$(chezmoi source-path)"; then
    echo "Error: failed to determine chezmoi source path."
    return 1
  fi

  # Fetch only: never pull or apply files before the user reviews the diff.
  local sync_warning=""
  local branch remote upstream counts ahead behind unmerged
  if ! command -v git >/dev/null 2>&1; then
    sync_warning="Git is unavailable; repository freshness cannot be verified."
  elif [ "$(git -C "$source_dir" rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
    sync_warning="The chezmoi source is not a Git worktree; freshness cannot be verified."
  elif ! unmerged="$(git -C "$source_dir" ls-files --unmerged)"; then
    echo "Error: failed to check the chezmoi repository for merge conflicts."
    return 1
  elif [ -n "$unmerged" ]; then
    echo "Error: resolve the chezmoi repository's merge conflicts before running chra."
    return 1
  elif ! branch="$(git -C "$source_dir" symbolic-ref --quiet --short HEAD)"; then
    sync_warning="The chezmoi repository has a detached HEAD; freshness cannot be verified."
  elif ! remote="$(git -C "$source_dir" config --get "branch.$branch.remote")" ||
       ! git -C "$source_dir" config --get "branch.$branch.merge" >/dev/null; then
    sync_warning="The current branch has no configured upstream; freshness cannot be verified."
  elif ! gum spin --title "Checking chezmoi upstream" --show-error -- \
       git -C "$source_dir" fetch --no-tags -- "$remote"; then
    sync_warning="Fetching the chezmoi upstream failed; freshness cannot be verified."
  elif ! upstream="$(git -C "$source_dir" rev-parse --verify '@{upstream}' 2>/dev/null)" ||
       ! counts="$(git -C "$source_dir" rev-list --left-right --count "HEAD...$upstream")"; then
    sync_warning="The chezmoi upstream could not be compared; freshness cannot be verified."
  else
    read -r ahead behind <<< "$counts"
    if [ "$behind" -gt 0 ]; then
      if [ "$ahead" -gt 0 ]; then
        sync_warning="The chezmoi branch has diverged: $ahead local and $behind incoming commit(s)."
      else
        sync_warning="The chezmoi branch is behind its upstream by $behind commit(s)."
      fi
    fi
  fi

  if [ -n "$sync_warning" ]; then
    printf 'Warning: %s\n' "$sync_warning"
    echo "Re-add copies this machine's files into the source and may reintroduce stale settings."
    echo "Review and reconcile source and machine changes before retrying; nothing is applied automatically."
    gum confirm --default=false "Remote changes may not be reflected on this machine. Continue anyway?" || {
      echo "Canceled. No source files changed."
      return 0
    }
  fi

  monitor_source="$HOME/.config/hypr/monitors.conf"

  local changelog_source
  changelog_source="$source_dir/CHANGELOG.md"

  local managed_output
  if ! managed_output="$(chezmoi managed --path-style=source-absolute --exclude=scripts)"; then
    echo "Error: failed to list managed files."
    return 1
  fi

  local -a diff_targets=()
  local managed_entry
  while IFS= read -r managed_entry; do
    [ -z "$managed_entry" ] && continue
    [ "$managed_entry" = "$changelog_source" ] && continue
    # Re-add skips modify scripts; their diffs may contain local app state.
    [[ "${managed_entry##*/}" = modify_* ]] && continue
    diff_targets+=("$managed_entry")
  done <<< "$managed_output"

  echo "Previewing changes (reverse diff; scripts excluded):"
  echo "---------------------------------------------------"

  local has_changes=false

  if [ "${#diff_targets[@]}" -eq 0 ]; then
    echo "No file changes detected (with current diff filters)."
  else
    local diff_output
    # Managed entries are already listed individually, including directories.
    if ! diff_output="$(chezmoi diff --reverse -x scripts --recursive=false --source-path --no-pager -- "${diff_targets[@]}")"; then
      echo "Error: diff preview command failed."
      return 1
    fi

    if [ -z "$diff_output" ]; then
      echo "No file changes detected (with current diff filters)."
    else
      # chezmoi diff --reverse -x scripts --no-pager | delta | bat || {
      printf '%s\n' "$diff_output" | delta || {
        echo "Error: diff preview command failed."
        return 1
      }
      has_changes=true
    fi
  fi

  echo "---------------------------------------------------"

  if [ "$has_changes" = true ]; then
    echo "Warning: Git freshness does not prove source changes have been applied locally."
    echo "Review this diff: it cannot distinguish intentional edits from stale machine state."
    gum confirm --default=false "Apply these changes with 'chezmoi re-add'?" || {
      echo "Canceled. No changes applied."
      return 0
    }
  else
    gum confirm --default=false "No changes detected. Run 'chezmoi re-add' anyway?" || {
      echo "Canceled. No changes applied."
      return 0
    }
  fi

  if [ -f "$monitor_source" ]; then
    if ! monitor_hostname="$(chezmoi execute-template '{{ .chezmoi.hostname }}')" || [ -z "$monitor_hostname" ]; then
      monitor_sync_note="Note: failed to resolve the chezmoi hostname for $monitor_source, so it was not included in this update."
    else
      monitor_template_dir="$source_dir/.chezmoitemplates/hypr/monitors"
      monitor_template_path="$monitor_template_dir/$monitor_hostname.conf"

      if ! mkdir -p "$monitor_template_dir"; then
        monitor_sync_note="Note: failed to prepare $monitor_template_dir for $monitor_source, so it was not included in this update."
      elif ! command cp -- "$monitor_source" "$monitor_template_path"; then
        monitor_sync_note="Note: failed to copy $monitor_source to $monitor_template_path, so it was not included in this update."
      fi
    fi
  fi

  local readd_failed=false
  if ! gum spin --title "Running: chezmoi re-add" --show-error -- chezmoi re-add; then
    readd_failed=true
  fi

  if [ -n "$monitor_sync_note" ]; then
    echo "$monitor_sync_note"
  fi

  if [ "$readd_failed" = true ]; then
    echo "Error: chezmoi re-add failed."
    return 1
  fi
}

function chup() {
  # --- Dependency checks ---
  for cmd in chezmoi gum delta bat; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "Error: required command not found in PATH: $cmd"
      return 1
    fi
  done

  local source_dir
  if ! source_dir="$(chezmoi source-path)"; then
    echo "Error: failed to determine chezmoi source path."
    return 1
  fi

  local changelog_source
  changelog_source="$source_dir/CHANGELOG.md"

  local managed_output
  if ! managed_output="$(chezmoi managed --path-style=source-absolute --exclude=scripts)"; then
    echo "Error: failed to list managed files."
    return 1
  fi

  local -a diff_targets=()
  local managed_entry
  while IFS= read -r managed_entry; do
    [ -z "$managed_entry" ] && continue
    [ "$managed_entry" = "$changelog_source" ] && continue
    diff_targets+=("$managed_entry")
  done <<< "$managed_output"

  echo "Previewing pending chezmoi changes before update:"
  echo "---------------------------------------------------"

  # --- Skip preview if nothing is pending ---
  if [ "${#diff_targets[@]}" -eq 0 ]; then
    echo "No local changes currently pending."
    return 0
  fi

  local diff_output
  if ! diff_output="$(chezmoi diff -x scripts --source-path --no-pager -- "${diff_targets[@]}")"; then
    echo "Error: diff preview pipeline failed."
    return 1
  fi

  if [ -z "$diff_output" ]; then
    echo "No local changes currently pending."
  else
    if ! printf '%s\n' "$diff_output" | delta; then
      echo "Error: diff preview pipeline failed."
      return 1
    fi
  fi

  echo "---------------------------------------------------"

  # --- Confirm update ---
  if gum confirm "Run 'chezmoi update'? This may pull new changes and apply them."; then
    echo "Running: chezmoi update"
    chezmoi update
  else
    echo "Canceled. No changes applied."
  fi
}

function dotfiles() {
  OPTIND=1

  usage() {
    cbc_style_box "$CATPPUCCIN_MAUVE" "Description:" \
      "  Open the dotfiles repository in your default browser."

    cbc_style_box "$CATPPUCCIN_BLUE" "Usage:" \
      "  dotfiles [-h]"

    cbc_style_box "$CATPPUCCIN_TEAL" "Options:" \
      "  -h    Display this help message"

    cbc_style_box "$CATPPUCCIN_PEACH" "Example:" \
      "  dotfiles"
  }

  if [ "${1:-}" != "-h" ] && [ "${1:-}" != "--help" ]; then
    cbc_gum_guard || return 1
  fi

  while getopts ":h" opt; do
    case $opt in
    h)
      usage
      return 0
      ;;
    \?)
      cbc_style_message "$CATPPUCCIN_RED" "Invalid option: -$OPTARG"
      return 1
      ;;
    esac
  done

  shift $((OPTIND - 1))

  # Define the dotfiles repository URL
  local arch_dotfiles_url="https://github.com/iop098321qwe/dotfiles-arch"

  # Open the dotfiles repository in the default browser
  setsid -f xdg-open "$arch_dotfiles_url" >/dev/null 2>&1
}
