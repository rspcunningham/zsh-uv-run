# zsh-uv-run — smart tab completion for `uv run`
#
# Completes:
#   - [project.scripts] entry points from pyproject.toml
#   - .py files (recursively)
#   - executables from .venv/bin (filtered)
#   - directories (for navigating to nested files)
#
# Works from subdirectories — walks up to find pyproject.toml and .venv.
# Delegates to the original _uv completion for all other subcommands.
# Requires uv's generated completions to be loaded first (via the oh-my-zsh
# uv plugin or `eval "$(uv generate-shell-completion zsh)"`).

# Walk up from $PWD to find the nearest directory containing pyproject.toml
_uv_run_find_project_root() {
  emulate -L zsh
  local dir="$PWD" parent=""
  while true; do
    if [[ -f "${dir%/}/pyproject.toml" ]]; then
      print -r -- "$dir"
      return 0
    fi
    parent="${dir:h}"
    [[ -z "$dir" || "$parent" == "$dir" ]] && break
    dir="$parent"
  done
  return 1
}

# Walk up from $PWD to find the nearest .venv/bin directory
_uv_run_find_venv_bin() {
  emulate -L zsh
  local dir="$PWD" parent=""
  while true; do
    if [[ -d "${dir%/}/.venv/bin" ]]; then
      print -r -- "${dir%/}/.venv/bin"
      return 0
    fi
    parent="${dir:h}"
    [[ -z "$dir" || "$parent" == "$dir" ]] && break
    dir="$parent"
  done
  return 1
}

# Parse [project.scripts] entry-point keys from pyproject.toml into `reply`
_uv_run_parse_scripts() {
  emulate -L zsh
  setopt extended_glob
  local file="$1"
  local line="" header="" key="" rest="" after=""
  local in_scripts=0
  reply=()

  # -f follows symlinks to regular files while rejecting FIFOs, devices, and dirs
  [[ -f "$file" && -r "$file" ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"

    [[ -z "$line" || "$line" == \#* ]] && continue

    if [[ "$line" == \[* ]]; then
      header="${line%%\#*}"
      header="${header%"${header##*[![:space:]]}"}"
      if [[ "$header" == \[[[:space:]]#project[[:space:]]#.[[:space:]]#scripts[[:space:]]#\] ]]; then
        in_scripts=1
      else
        in_scripts=0
      fi
      continue
    fi

    (( in_scripts )) || continue

    key=""
    if [[ "$line" == \"* ]]; then
      rest="${line#\"}"
      [[ "$rest" == *\"* ]] || continue
      key="${rest%%\"*}"
      after="${rest#*\"}"
      after="${after#"${after%%[![:space:]]*}"}"
      [[ "$after" == \=* ]] || continue
    elif [[ "$line" == \'* ]]; then
      rest="${line#\'}"
      [[ "$rest" == *\'* ]] || continue
      key="${rest%%\'*}"
      after="${rest#*\'}"
      after="${after#"${after%%[![:space:]]*}"}"
      [[ "$after" == \=* ]] || continue
    elif [[ "$line" == *=* ]]; then
      key="${line%%=*}"
      key="${key%"${key##*[![:space:]]}"}"
      [[ "$key" == *\#* ]] && continue
    else
      continue
    fi

    [[ -n "$key" ]] && reply+=( "$key" )
  done < "$file"
}

# Delegate to _uv when loaded, rewriting `uvr ...` to `uv run ...`
_uv_run_delegate_uv() {
  local delegate_alias="$1"
  shift
  (( ${+functions[_uv]} )) || return 1
  if (( delegate_alias )); then
    local -a words=( uv run "${(@)words[2,-1]}" )
    local CURRENT=$(( CURRENT + 1 ))
    _uv "$@"
  else
    _uv "$@"
  fi
}

_uv_run_completion() {
  emulate -L zsh
  if (( ${+_comp_options} )); then
    setopt local_options "${_comp_options[@]}"
  else
    setopt local_options bare_glob_qual extended_glob null_glob
  fi

  # Detect whether we're completing `uv run ...` or the `uvr` alias
  local is_alias=0 cmd_pos=3 min_current=3
  if [[ "${words[1]}" == "uvr" ]]; then
    is_alias=1
    cmd_pos=2
    min_current=2
  fi

  # For non-run subcommands (only applies to `uv`, not `uvr`), delegate
  if (( ! is_alias )); then
    if [[ "${words[2]}" != "run" ]] || (( CURRENT < 3 )); then
      _uv_run_delegate_uv 0 "$@"
      return
    fi
  elif (( CURRENT < min_current )); then
    return
  fi

  # Scan words before CURRENT to find the positional command index, skipping
  # `uv run` flags and their option arguments (and respecting `--`).
  local pos=0 i=cmd_pos after_dd=0 expecting_val=0
  while (( i < CURRENT )); do
    if (( after_dd )); then
      (( pos++ ))
      (( i++ ))
      continue
    fi
    if [[ "${words[i]}" == "--" ]]; then
      after_dd=1
      (( i++ ))
      continue
    fi
    if (( pos == 0 )) && [[ "${words[i]}" == -* ]]; then
      case "${words[i]}" in
        -p|--python|-w|--with|--with-editable|--with-requirements|\
        --extra|--no-extra|--group|--no-group|--only-group|\
        --package|--directory|--project|--env-file|--config-file|--cache-dir|\
        -C|--config-setting|--config-settings-package|\
        -i|--index|--default-index|--index-url|--extra-index-url|-f|--find-links|\
        -P|--upgrade-package|--upgrade-group|--reinstall-package|--refresh-package|\
        --index-strategy|--keyring-provider|--resolution|--prerelease|--prerelease-package|\
        --fork-strategy|--exclude-newer|--exclude-newer-package|--link-mode|\
        --no-editable-package|--no-build-isolation-package|--no-sources-package|\
        --no-build-package|--no-binary-package|--max-recursion-depth|\
        --python-platform|--python-preference|--python-fetch|--color|\
        --allow-insecure-host|--preview-features)
          if (( i + 1 == CURRENT )); then
            expecting_val=1
            break
          fi
          (( i += 2 ))
          continue
          ;;
      esac
      (( i++ ))
      continue
    fi
    (( pos++ ))
    (( i++ ))
  done

  # Delegate `uv run` flags and their values to _uv (before command and `--`)
  if (( expecting_val )) || { (( pos == 0 && ! after_dd )) && [[ "${words[CURRENT]}" == -* ]]; }; then
    _uv_run_delegate_uv "$is_alias" "$@"
    return
  fi

  if (( pos == 0 )); then
    local project_root="" venv_dir=""
    local -a reply=() entry_points=() venv_cmds=()

    # Parse [project.scripts] from nearest pyproject.toml
    project_root="$(_uv_run_find_project_root)" || true
    if [[ -n "$project_root" ]]; then
      _uv_run_parse_scripts "${project_root%/}/pyproject.toml"
      entry_points=( "${reply[@]}" )
    fi

    # Collect .venv/bin executables (including symlinked executables), filtering out noise
    venv_dir="$(_uv_run_find_venv_bin)" || true
    if [[ -n "$venv_dir" && -d "$venv_dir" ]]; then
      venv_cmds=( "$venv_dir"/*(N-*:t) )
      # Filter out python, pip, activate, and other venv internals
      venv_cmds=( ${venv_cmds:#python*} )
      venv_cmds=( ${venv_cmds:#pip*} )
      venv_cmds=( ${venv_cmds:#activate*} )
      venv_cmds=( ${venv_cmds:#Activate*} )
      venv_cmds=( ${venv_cmds:#deactivate} )
      venv_cmds=( ${venv_cmds:#.*} )
    fi

    _alternative \
      'scripts:pyproject.toml script:compadd -a -- entry_points' \
      'pyfiles:python file:_files -g "**/*.py"' \
      'venv:venv executable:compadd -a -- venv_cmds' \
      'dirs:directory:_files -/'
  else
    # After the command: complete files as arguments to the script
    _files
  fi
}

# Zsh Plugin Standard unload hook
zsh_uv_run_plugin_unload() {
  emulate -L zsh
  if (( ${+functions[compdef]} )); then
    if [[ "${_comps[uv]:-}" == "_uv_run_completion" ]]; then
      if (( ${+functions[_uv]} )); then
        compdef _uv uv
      else
        compdef -d uv
      fi
    fi
    if [[ "${_comps[uvr]:-}" == "_uv_run_completion" ]]; then
      compdef -d uvr
    fi
  fi
  local fn
  for fn in \
    _uv_run_find_project_root \
    _uv_run_find_venv_bin \
    _uv_run_parse_scripts \
    _uv_run_delegate_uv \
    _uv_run_completion \
    zsh_uv_run_plugin_unload
  do
    if (( ${+functions[$fn]} )) && [[ -n "${functions[$fn]}" ]]; then
      unfunction -- "$fn"
    fi
  done
}

if (( ${+functions[compdef]} )); then
  compdef _uv_run_completion uv
  compdef _uv_run_completion uvr
fi
