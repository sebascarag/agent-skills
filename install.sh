#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SOURCE_SKILLS="$SCRIPT_DIR/skills"

MODE="menu"
PROJECT_PATH=""
INCLUDE_TOOLS=0
TOOLS_RAW=""
PRUNE=0
FORCE=0
DRY_RUN=0

show_help() {
  cat <<EOF
Usage:
  ./install.sh [options]

Modes:
  (no arguments)       Opens the interactive menu
  --global             Links each skill into ~/.agents/skills/<skill>
  --project [PATH]     Links each skill into <PATH>/.agents/skills/<skill> (defaults to PWD if omitted)
  --status [PATH]      Shows link status for your skills and counts preserved external skills
  --uninstall [PATH]   Removes only symlinks pointing to skills in this repository

Options:
  --include-tools      Detects existing tool folders (.gemini/antigravity, .claude, .cursor, .codex) and links into them
  --tools <list>       Explicit list of tools (antigravity,claude,cursor,codex, or all); creates folders if missing
  --prune              Removes broken symlinks at target that pointed to skills deleted from this repo
  --force              Backs up an existing real skill folder (.backup.TIMESTAMP) and replaces previous links
  --dry-run            Prints planned actions without making changes
  -h, --help           Shows this help message

Examples:
  ./install.sh --global
  ./install.sh --global --include-tools
  ./install.sh --global --tools antigravity,claude
  ./install.sh --project ~/projects/my-app --tools claude,cursor
  ./install.sh --status
  ./install.sh --uninstall --include-tools
EOF
}

resolve_path() {
  local p="$1"
  if [[ -d "$p" ]]; then
    (cd -P "$p" 2>/dev/null && pwd -P)
  elif [[ -e "$p" ]]; then
    local dir
    dir="$(cd -P "$(dirname "$p")" 2>/dev/null && pwd -P)"
    printf '%s/%s\n' "$dir" "$(basename "$p")"
  else
    printf '%s\n' "$p"
  fi
}

resolve_link_target() {
  local link_path="$1"
  local raw
  raw="$(readlink "$link_path")"
  if [[ "$raw" != /* ]]; then
    local parent
    parent="$(cd -P "$(dirname "$link_path")" 2>/dev/null && pwd -P)"
    raw="$parent/$raw"
  fi
  resolve_path "$raw"
}

target_belongs_to_repo() {
  local norm_target="$1"
  local norm_skills
  norm_skills="$(resolve_path "$SOURCE_SKILLS")"
  [[ "$norm_target" == "$norm_skills" || "$norm_target" == "$norm_skills/"* ]]
}

list_repo_skills() {
  local item
  shopt -s nullglob
  for item in "$SOURCE_SKILLS"/*; do
    [[ -d "$item" ]] || continue
    local base
    base="$(basename "$item")"
    [[ "$base" == .* ]] && continue
    printf '%s\n' "$item"
  done
  shopt -u nullglob
}

ensure_real_directory() {
  local dir_path="$1"
  local norm_skills
  norm_skills="$(resolve_path "$SOURCE_SKILLS")"

  if [[ -d "$dir_path" && ! -L "$dir_path" ]]; then
    local resolved_dir
    resolved_dir="$(resolve_path "$dir_path")"
    if [[ "$resolved_dir" == "$norm_skills" ]]; then
      echo "[ERROR] Target directory matches repository source: $dir_path"
      return 1
    fi
    return 0
  fi

  if [[ -L "$dir_path" ]]; then
    local t
    t="$(resolve_link_target "$dir_path")"
    echo "[WARN] $dir_path is a whole-folder link (-> $t), not a real directory."
    echo "       To preserve skills from other sources, it must be a real directory."
    return 1
  fi

  if [[ -e "$dir_path" ]]; then
    echo "[ERROR] A file (not a directory) exists at $dir_path"
    return 1
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Would create target directory: $dir_path"
    return 0
  fi

  mkdir -p "$dir_path"
  return 0
}

create_skill_symlink() {
  local link_path="$1"
  local target_path="$2"

  local resolved_target
  resolved_target="$(resolve_path "$target_path")"

  local link_parent link_name resolved_parent norm_link
  link_parent="$(dirname "$link_path")"
  link_name="$(basename "$link_path")"
  if [[ -d "$link_parent" ]]; then
    resolved_parent="$(resolve_path "$link_parent")"
    norm_link="$resolved_parent/$link_name"
  else
    norm_link="$link_path"
  fi

  if [[ "$norm_link" == "$resolved_target" ]]; then
    echo "[ERROR] Cannot link a skill onto itself: $link_path"
    return 1
  fi

  if [[ ! -d "$resolved_target" ]]; then
    echo "[ERROR] Source skill does not exist: $target_path"
    return 1
  fi

  if [[ -L "$link_path" ]]; then
    local current_target
    current_target="$(resolve_link_target "$link_path")"
    if [[ "$current_target" == "$resolved_target" ]]; then
      echo "[OK] Already linked: $link_path -> $resolved_target"
      return 0
    fi
    if [[ "$FORCE" -ne 1 ]]; then
      echo "[WARN] A different symlink already exists at $link_path (points to '$current_target'). Use --force to replace."
      return 1
    fi
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[DRY-RUN] Would remove previous symlink: $link_path"
    else
      rm "$link_path"
    fi
  elif [[ -e "$link_path" ]]; then
    if [[ "$FORCE" -ne 1 ]]; then
      echo "[WARN] A real folder with the same name already exists at $link_path. Preserved; use --force to back up and link."
      return 1
    fi
    local stamp backup_path
    stamp="$(date +%Y%m%d-%H%M%S)"
    backup_path="${link_path}.backup.${stamp}"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[DRY-RUN] Would back up existing $link_path -> $backup_path"
    else
      mv "$link_path" "$backup_path"
      echo "[BACKUP] Moved existing folder to: $backup_path"
    fi
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Would link skill: $link_path -> $resolved_target"
    return 0
  fi

  ln -s "$resolved_target" "$link_path"
  echo "[OK] Symlink created: $link_path -> $resolved_target"
}

prune_in_directory() {
  local dest_dir="$1"
  [[ -d "$dest_dir" && ! -L "$dest_dir" ]] || return 0

  local item
  shopt -s nullglob
  for item in "$dest_dir"/*; do
    [[ -L "$item" ]] || continue
    local t
    t="$(resolve_link_target "$item")"
    if target_belongs_to_repo "$t" && [[ ! -d "$t" ]]; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "[DRY-RUN] Would remove broken symlink: $item"
      else
        rm "$item"
        echo "[PRUNE] Removed broken symlink: $item"
      fi
    fi
  done
  shopt -u nullglob
}

resolve_requested_tools() {
  local raw="$1"
  local valid="antigravity claude cursor codex"
  local out=""
  local OLD_IFS="$IFS"
  IFS=','
  for token in $raw; do
    IFS="$OLD_IFS"
    local name
    name="$(printf '%s' "$token" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
    [[ -z "$name" ]] && continue
    if [[ "$name" == "all" ]]; then
      for v in $valid; do
        case " $out " in
          *" $v "*) ;;
          *) out="$out $v" ;;
        esac
      done
      continue
    fi
    case " $valid " in
      *" $name "*)
        case " $out " in
          *" $name "*) ;;
          *) out="$out $name" ;;
        esac
        ;;
      *)
        echo "[ERROR] Unknown tool '$name'. Valid options: antigravity, claude, cursor, codex, all" >&2
        return 1
        ;;
    esac
  done
  IFS="$OLD_IFS"
  printf '%s\n' "${out# }"
}

tool_catalog() {
  local scope="$1"
  local proj="${2:-}"
  if [[ "$scope" == "global" ]]; then
    printf '%s\n' "antigravity|Antigravity skills|$HOME/.gemini/antigravity|$HOME/.gemini/antigravity/skills"
    printf '%s\n' "claude|Claude Code skills|$HOME/.claude|$HOME/.claude/skills"
    printf '%s\n' "cursor|Cursor skills|$HOME/.cursor|$HOME/.cursor/skills"
    printf '%s\n' "codex|Codex skills|$HOME/.codex|$HOME/.codex/skills"
  else
    proj="$(resolve_path "$proj")"
    printf '%s\n' "claude|Project Claude skills|$proj/.claude|$proj/.claude/skills"
    printf '%s\n' "cursor|Project Cursor skills|$proj/.cursor|$proj/.cursor/skills"
    printf '%s\n' "codex|Project Codex skills|$proj/.codex|$proj/.codex/skills"
  fi
}

collect_targets() {
  local scope="$1"
  local proj="${2:-}"
  local with_tools="$3"
  local selected_tools="${4:-}"
  local include_all_for_check="${5:-0}"

  if [[ "$scope" == "global" ]]; then
    printf '%s\n' "agents|Global .agents/skills|$HOME/.agents|$HOME/.agents/skills"
  else
    proj="$(resolve_path "$proj")"
    printf '%s\n' "agents|Project .agents/skills|$proj/.agents|$proj/.agents/skills"
  fi

  if [[ -n "$selected_tools" ]]; then
    if [[ "$scope" == "project" ]]; then
      case " $selected_tools " in
        *" antigravity "*)
          echo "[INFO] Antigravity already reads <project>/.agents/skills directly." >&2
          ;;
      esac
    fi
    local line tid
    while IFS= read -r line; do
      tid="${line%%|*}"
      case " $selected_tools " in
        *" $tid "*) printf '%s\n' "$line" ;;
      esac
    done < <(tool_catalog "$scope" "$proj")
  elif [[ "$include_all_for_check" -eq 1 ]]; then
    tool_catalog "$scope" "$proj"
  elif [[ "$with_tools" -eq 1 ]]; then
    local detected=0
    local line tid rest label base_dir
    while IFS= read -r line; do
      tid="${line%%|*}"
      rest="${line#*|}"
      label="${rest%%|*}"
      rest="${rest#*|}"
      base_dir="${rest%%|*}"
      if [[ -d "$base_dir" ]]; then
        echo "[DETECTED] $tid ($base_dir)" >&2
        printf '%s\n' "$line"
        detected=$((detected + 1))
      fi
    done < <(tool_catalog "$scope" "$proj")
    if [[ "$detected" -eq 0 ]]; then
      echo "[INFO] No existing tool folders detected (.gemini/antigravity, .claude, .cursor, .codex)." >&2
      echo "       Use --tools <list> (e.g. --tools antigravity,claude) to create them explicitly." >&2
    fi
  fi
}

sync_target_directories() {
  local ok=0
  local skills=()
  while IFS= read -r s; do
    [[ -n "$s" ]] && skills+=("$s")
  done < <(list_repo_skills)

  if [[ ${#skills[@]} -eq 0 ]]; then
    echo "[INFO] No skill folders found in $SOURCE_SKILLS yet."
    echo "       Create folders like skills/my-skill/SKILL.md and re-run."
  fi

  local entry rest label dest_dir
  for entry in "$@"; do
    rest="${entry#*|}"
    label="${rest%%|*}"
    dest_dir="${rest##*|}"
    echo ""
    echo "--- $label: $dest_dir ---"

    if ! ensure_real_directory "$dest_dir"; then
      ok=1
      continue
    fi

    if [[ "$PRUNE" -eq 1 ]]; then
      prune_in_directory "$dest_dir"
    fi

    local skill skill_name
    for skill in "${skills[@]+"${skills[@]}"}"; do
      skill_name="$(basename "$skill")"
      create_skill_symlink "$dest_dir/$skill_name" "$skill" || ok=1
    done
  done

  return "$ok"
}

run_global() {
  local targets=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && targets+=("$line")
  done < <(collect_targets "global" "" "$INCLUDE_TOOLS" "$TOOLS_RESOLVED" 0)
  sync_target_directories "${targets[@]}"
}

run_project() {
  local proj="$1"
  if [[ -z "$proj" ]]; then
    proj="$(pwd -P)"
  fi
  if [[ ! -d "$proj" ]]; then
    echo "[ERROR] Project directory does not exist: $proj"
    return 1
  fi
  local targets=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && targets+=("$line")
  done < <(collect_targets "project" "$proj" "$INCLUDE_TOOLS" "$TOOLS_RESOLVED" 0)
  sync_target_directories "${targets[@]}"
}

run_status() {
  local proj="${1:-}"
  local scope="global"
  if [[ -n "$proj" ]]; then
    if [[ ! -d "$proj" ]]; then
      echo "[ERROR] Project directory does not exist: $proj"
      return 1
    fi
    scope="project"
  fi

  local skills=()
  while IFS= read -r s; do
    [[ -n "$s" ]] && skills+=("$s")
  done < <(list_repo_skills)

  local check_all=1
  [[ -n "$TOOLS_RESOLVED" ]] && check_all=0

  local targets=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && targets+=("$line")
  done < <(collect_targets "$scope" "$proj" 0 "$TOOLS_RESOLVED" "$check_all")

  echo ""
  echo "=== Skill Link Status for $SOURCE_SKILLS ==="
  echo "Skills in repository: ${#skills[@]}"

  local entry tid rest label base_dir dest_dir
  for entry in "${targets[@]}"; do
    tid="${entry%%|*}"
    rest="${entry#*|}"
    label="${rest%%|*}"
    rest="${rest#*|}"
    base_dir="${rest%%|*}"
    dest_dir="${rest#*|}"
    echo ""
    echo "[$label] $dest_dir"

    if [[ -L "$dest_dir" ]]; then
      echo "  [WARN] Entire folder is a link (-> $(resolve_link_target "$dest_dir")), not a merged directory."
      continue
    fi
    if [[ ! -d "$dest_dir" ]]; then
      if [[ "$tid" != "agents" && ! -d "$base_dir" ]]; then
        echo "  [NOT DETECTED] Base folder does not exist ($base_dir)."
      else
        echo "  [NOT CREATED] Folder does not exist yet."
      fi
      continue
    fi

    local external_count=0
    local item
    shopt -s nullglob
    for item in "$dest_dir"/*; do
      local is_ours=0
      if [[ -L "$item" ]]; then
        local t
        t="$(resolve_link_target "$item")"
        if target_belongs_to_repo "$t"; then
          is_ours=1
        fi
      fi
      [[ "$is_ours" -eq 0 ]] && external_count=$((external_count + 1))
    done
    shopt -u nullglob
    echo "  Preserved skills from other sources: $external_count"

    local skill skill_name link_path resolved_expected
    for skill in "${skills[@]+"${skills[@]}"}"; do
      skill_name="$(basename "$skill")"
      link_path="$dest_dir/$skill_name"
      resolved_expected="$(resolve_path "$skill")"
      if [[ -L "$link_path" ]]; then
        local current
        current="$(resolve_link_target "$link_path")"
        if [[ "$current" == "$resolved_expected" ]]; then
          echo "  [LINKED]    $skill_name"
        else
          echo "  [OTHER TGT] $skill_name -> $current"
        fi
      elif [[ -e "$link_path" ]]; then
        echo "  [REAL DIR]  $skill_name (existing local skill, preserved)"
      else
        echo "  [MISSING]   $skill_name"
      fi
    done
  done
  echo ""
}

run_uninstall() {
  local proj="${1:-}"
  local scope="global"
  local check_all=0
  if [[ -n "$proj" ]]; then
    if [[ ! -d "$proj" ]]; then
      echo "[ERROR] Project directory does not exist: $proj"
      return 1
    fi
    scope="project"
    if [[ "$INCLUDE_TOOLS" -eq 1 && -z "$TOOLS_RESOLVED" ]]; then
      check_all=1
    fi
  else
    [[ -z "$TOOLS_RESOLVED" ]] && check_all=1
  fi

  local targets=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && targets+=("$line")
  done < <(collect_targets "$scope" "$proj" "$INCLUDE_TOOLS" "$TOOLS_RESOLVED" "$check_all")

  local entry dest_dir
  for entry in "${targets[@]}"; do
    dest_dir="${entry##*|}"
    if [[ -L "$dest_dir" ]]; then
      local t
      t="$(resolve_link_target "$dest_dir")"
      if target_belongs_to_repo "$t"; then
        if [[ "$DRY_RUN" -eq 1 ]]; then
          echo "[DRY-RUN] Would remove whole-folder link: $dest_dir"
        else
          rm "$dest_dir"
          echo "[REMOVED] Whole-folder link removed: $dest_dir"
        fi
      fi
      continue
    fi
    [[ -d "$dest_dir" ]] || continue

    local item
    shopt -s nullglob
    for item in "$dest_dir"/*; do
      [[ -L "$item" ]] || continue
      local current
      current="$(resolve_link_target "$item")"
      if target_belongs_to_repo "$current"; then
        if [[ "$DRY_RUN" -eq 1 ]]; then
          echo "[DRY-RUN] Would remove skill link: $item"
        else
          rm "$item"
          echo "[REMOVED] Skill link removed: $item"
        fi
      fi
    done
    shopt -u nullglob
  done
}

run_menu() {
  while true; do
    local skills=()
    while IFS= read -r s; do
      [[ -n "$s" ]] && skills+=("$s")
    done < <(list_repo_skills)

    echo ""
    echo "=========================================================="
    echo "  agent-skills | Per-skill links into ./.agents/skills    "
    echo "=========================================================="
    echo "Source: $SOURCE_SKILLS (${#skills[@]} skill(s) in repo)"
    echo ""
    echo "  1) Link skills globally (~/.agents/skills)"
    echo "  2) Link globally + detected tools"
    echo "  3) Link globally + specific tools (antigravity, claude, cursor, codex)"
    echo "  4) Link skills into a project (<project>/.agents/skills)"
    echo "  5) Show link status and external skills"
    echo "  6) Uninstall only repo links globally"
    echo "  0) Exit"
    echo ""
    read -r -p "Choose an option: " choice
    case "$choice" in
      1)
        INCLUDE_TOOLS=0
        TOOLS_RESOLVED=""
        run_global || true
        ;;
      2)
        INCLUDE_TOOLS=1
        TOOLS_RESOLVED=""
        run_global || true
        ;;
      3)
        read -r -p "Comma-separated tools (antigravity,claude,cursor,codex,all): " raw_tools
        TOOLS_RESOLVED="$(resolve_requested_tools "$raw_tools")" || continue
        if [[ -z "$TOOLS_RESOLVED" ]]; then
          echo "[ERROR] Please specify at least one tool."
          continue
        fi
        INCLUDE_TOOLS=0
        run_global || true
        ;;
      4)
        read -r -p "Enter project path (e.g. ~/projects/my-app): " proj
        if [[ -z "$proj" || ! -d "$proj" ]]; then
          echo "[ERROR] Invalid or missing path: $proj"
          continue
        fi
        read -r -p "Also link into detected project tools (.claude/.cursor/.codex)? (y/N): " ask_tools
        if [[ "$ask_tools" =~ ^[yYsS] ]]; then
          INCLUDE_TOOLS=1
        else
          INCLUDE_TOOLS=0
        fi
        TOOLS_RESOLVED=""
        run_project "$proj" || true
        ;;
      5)
        read -r -p "Project path to check (press Enter for global): " proj
        TOOLS_RESOLVED=""
        run_status "$proj"
        ;;
      6)
        INCLUDE_TOOLS=1
        TOOLS_RESOLVED=""
        run_uninstall ""
        ;;
      0) exit 0 ;;
      *) echo "Invalid option." ;;
    esac
  done
}

TOOLS_RESOLVED=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --global)
      MODE="global"
      shift
      ;;
    --project)
      MODE="project"
      if [[ $# -gt 1 && "$2" != --* && "$2" != -* ]]; then
        PROJECT_PATH="$2"
        shift 2
      else
        shift
      fi
      ;;
    --status)
      MODE="status"
      if [[ $# -gt 1 && "$2" != --* && "$2" != -* ]]; then
        PROJECT_PATH="$2"
        shift 2
      else
        shift
      fi
      ;;
    --uninstall)
      MODE="uninstall"
      if [[ $# -gt 1 && "$2" != --* && "$2" != -* ]]; then
        PROJECT_PATH="$2"
        shift 2
      else
        shift
      fi
      ;;
    --include-tools)
      INCLUDE_TOOLS=1
      shift
      ;;
    --tools)
      if [[ $# -lt 2 ]]; then
        echo "[ERROR] --tools requires a list (e.g. --tools antigravity,claude)"
        exit 1
      fi
      if [[ -n "$TOOLS_RAW" ]]; then
        TOOLS_RAW="$TOOLS_RAW,$2"
      else
        TOOLS_RAW="$2"
      fi
      shift 2
      ;;
    --tools=*)
      val="${1#--tools=}"
      if [[ -n "$TOOLS_RAW" ]]; then
        TOOLS_RAW="$TOOLS_RAW,$val"
      else
        TOOLS_RAW="$val"
      fi
      shift
      ;;
    --prune)
      PRUNE=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      show_help
      exit 0
      ;;
    *)
      echo "[ERROR] Unknown option: $1"
      show_help
      exit 1
      ;;
  esac
done

if [[ -n "$TOOLS_RAW" ]]; then
  TOOLS_RESOLVED="$(resolve_requested_tools "$TOOLS_RAW")"
fi

if [[ ! -d "$SOURCE_SKILLS" ]]; then
  echo "[ERROR] Source directory not found: $SOURCE_SKILLS"
  exit 1
fi

case "$MODE" in
  menu)
    run_menu
    ;;
  global)
    run_global
    ;;
  project)
    run_project "$PROJECT_PATH"
    ;;
  status)
    run_status "$PROJECT_PATH"
    ;;
  uninstall)
    run_uninstall "$PROJECT_PATH"
    ;;
esac
