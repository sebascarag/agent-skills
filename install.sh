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
Uso:
  ./install.sh [opciones]

Modos:
  (sin argumentos)     Abre el menu interactivo
  --global             Enlaza cada skill propia en ~/.agents/skills/<skill>
  --project [RUTA]     Enlaza cada skill propia en <RUTA>/.agents/skills/<skill> (usa PWD si se omite RUTA)
  --status [RUTA]      Muestra el estado de tus skills y detecta skills externas preservadas
  --uninstall [RUTA]   Elimina solo los symlinks que apuntan a skills de este repositorio

Opciones:
  --include-tools      Detecta herramientas existentes (.gemini/antigravity, .claude, .cursor, .codex) y enlaza en ellas
  --tools <lista>      Lista explicita de herramientas (antigravity,claude,cursor,codex o all); crea sus carpetas si faltan
  --prune              Elimina symlinks rotos en destino que apuntaban a skills borradas de este repo
  --force              Respalda una skill real con el mismo nombre (.backup.FECHA) y reemplaza enlaces previos
  --dry-run            Muestra las acciones sin realizar cambios
  -h, --help           Muestra esta ayuda

Ejemplos:
  ./install.sh --global
  ./install.sh --global --include-tools
  ./install.sh --global --tools antigravity,claude
  ./install.sh --project ~/proyectos/mi-app --tools claude,cursor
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
      echo "[ERROR] El directorio destino coincide con el origen del repositorio: $dir_path"
      return 1
    fi
    return 0
  fi

  if [[ -L "$dir_path" ]]; then
    local t
    t="$(resolve_link_target "$dir_path")"
    echo "[WARN] $dir_path es un enlace completo (-> $t), no un directorio real."
    echo "       Para respetar skills de otros origenes, debe ser una carpeta real."
    return 1
  fi

  if [[ -e "$dir_path" ]]; then
    echo "[ERROR] Existe un archivo (no directorio) en $dir_path"
    return 1
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Crearia carpeta destino: $dir_path"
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
    echo "[ERROR] No se puede enlazar una skill sobre si misma: $link_path"
    return 1
  fi

  if [[ ! -d "$resolved_target" ]]; then
    echo "[ERROR] No existe la skill origen: $target_path"
    return 1
  fi

  if [[ -L "$link_path" ]]; then
    local current_target
    current_target="$(resolve_link_target "$link_path")"
    if [[ "$current_target" == "$resolved_target" ]]; then
      echo "[OK] Ya enlazada: $link_path -> $resolved_target"
      return 0
    fi
    if [[ "$FORCE" -ne 1 ]]; then
      echo "[WARN] Ya existe un symlink distinto en $link_path (apunta a '$current_target'). Usa --force para reemplazar."
      return 1
    fi
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[DRY-RUN] Eliminaria symlink previo: $link_path"
    else
      rm "$link_path"
    fi
  elif [[ -e "$link_path" ]]; then
    if [[ "$FORCE" -ne 1 ]]; then
      echo "[WARN] Ya existe una carpeta real con el mismo nombre en $link_path. Se respeta; usa --force para respaldarla y enlazar."
      return 1
    fi
    local stamp backup_path
    stamp="$(date +%Y%m%d-%H%M%S)"
    backup_path="${link_path}.backup.${stamp}"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[DRY-RUN] Respaldaria existente $link_path -> $backup_path"
    else
      mv "$link_path" "$backup_path"
      echo "[BACKUP] Movido existente a: $backup_path"
    fi
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Enlazaria skill: $link_path -> $resolved_target"
    return 0
  fi

  ln -s "$resolved_target" "$link_path"
  echo "[OK] Symlink creado: $link_path -> $resolved_target"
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
        echo "[DRY-RUN] Eliminaria symlink huerfano: $item"
      else
        rm "$item"
        echo "[PRUNE] Symlink huerfano eliminado: $item"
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
        echo "[ERROR] Herramienta desconocida '$name'. Opciones validas: antigravity, claude, cursor, codex, all" >&2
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
    printf '%s\n' "claude|Proyecto Claude skills|$proj/.claude|$proj/.claude/skills"
    printf '%s\n' "cursor|Proyecto Cursor skills|$proj/.cursor|$proj/.cursor/skills"
    printf '%s\n' "codex|Proyecto Codex skills|$proj/.codex|$proj/.codex/skills"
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
    printf '%s\n' "agents|Proyecto .agents/skills|$proj/.agents|$proj/.agents/skills"
  fi

  if [[ -n "$selected_tools" ]]; then
    if [[ "$scope" == "project" ]]; then
      case " $selected_tools " in
        *" antigravity "*)
          echo "[INFO] Antigravity ya lee <proyecto>/.agents/skills directamente." >&2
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
        echo "[DETECTADA] $tid ($base_dir)" >&2
        printf '%s\n' "$line"
        detected=$((detected + 1))
      fi
    done < <(tool_catalog "$scope" "$proj")
    if [[ "$detected" -eq 0 ]]; then
      echo "[INFO] No se detectaron carpetas previas de herramientas (.gemini/antigravity, .claude, .cursor, .codex)." >&2
      echo "       Usa --tools <lista> (ej. --tools antigravity,claude) si deseas crearlas explicitamente." >&2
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
    echo "[INFO] No hay carpetas de skills propias en $SOURCE_SKILLS todavia."
    echo "       Crea carpetas como skills/mi-skill/SKILL.md y vuelve a ejecutar."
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
    echo "[ERROR] El directorio del proyecto no existe: $proj"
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
      echo "[ERROR] El directorio del proyecto no existe: $proj"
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
  echo "=== Estado de enlaces por skill hacia $SOURCE_SKILLS ==="
  echo "Skills propias en el repo: ${#skills[@]}"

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
      echo "  [WARN] La carpeta completa es un enlace (-> $(resolve_link_target "$dest_dir")), no una carpeta combinada."
      continue
    fi
    if [[ ! -d "$dest_dir" ]]; then
      if [[ "$tid" != "agents" && ! -d "$base_dir" ]]; then
        echo "  [NO DETECTADA] No existe la carpeta base ($base_dir)."
      else
        echo "  [NO EXISTE] Carpeta aun no creada."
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
    echo "  Skills de otros origenes preservadas: $external_count"

    local skill skill_name link_path resolved_expected
    for skill in "${skills[@]+"${skills[@]}"}"; do
      skill_name="$(basename "$skill")"
      link_path="$dest_dir/$skill_name"
      resolved_expected="$(resolve_path "$skill")"
      if [[ -L "$link_path" ]]; then
        local current
        current="$(resolve_link_target "$link_path")"
        if [[ "$current" == "$resolved_expected" ]]; then
          echo "  [ENLAZADA]  $skill_name"
        else
          echo "  [OTRO DEST] $skill_name -> $current"
        fi
      elif [[ -e "$link_path" ]]; then
        echo "  [DIR REAL]  $skill_name (skill local existente, no sobreescrita)"
      else
        echo "  [FALTA]     $skill_name"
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
      echo "[ERROR] El directorio del proyecto no existe: $proj"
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
          echo "[DRY-RUN] Eliminaria enlace completo: $dest_dir"
        else
          rm "$dest_dir"
          echo "[ELIMINADO] Enlace completo removido: $dest_dir"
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
          echo "[DRY-RUN] Eliminaria enlace de skill: $item"
        else
          rm "$item"
          echo "[ELIMINADO] Enlace de skill removido: $item"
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
    echo "  agent-skills | Enlaces por skill hacia ./.agents/skills "
    echo "=========================================================="
    echo "Origen: $SOURCE_SKILLS (${#skills[@]} skill(s) propia(s))"
    echo ""
    echo "  1) Enlazar mis skills globalmente (~/.agents/skills)"
    echo "  2) Enlazar global + herramientas detectadas"
    echo "  3) Enlazar global + herramientas especificas (antigravity, claude, cursor, codex)"
    echo "  4) Enlazar mis skills en un proyecto (<proyecto>/.agents/skills)"
    echo "  5) Ver estado de enlaces y skills externas"
    echo "  6) Desinstalar solo mis enlaces globales"
    echo "  0) Salir"
    echo ""
    read -r -p "Elige una opcion: " choice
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
        read -r -p "Herramientas separadas por coma (antigravity,claude,cursor,codex,all): " raw_tools
        TOOLS_RESOLVED="$(resolve_requested_tools "$raw_tools")" || continue
        if [[ -z "$TOOLS_RESOLVED" ]]; then
          echo "[ERROR] Debes indicar al menos una herramienta."
          continue
        fi
        INCLUDE_TOOLS=0
        run_global || true
        ;;
      4)
        read -r -p "Ingresa la ruta del proyecto (ej. ~/proyectos/mi-app): " proj
        if [[ -z "$proj" || ! -d "$proj" ]]; then
          echo "[ERROR] Ruta invalida o inexistente: $proj"
          continue
        fi
        read -r -p "¿Enlazar tambien en herramientas detectadas (.claude/.cursor/.codex) del proyecto? (s/N): " ask_tools
        if [[ "$ask_tools" =~ ^[sSyY] ]]; then
          INCLUDE_TOOLS=1
        else
          INCLUDE_TOOLS=0
        fi
        TOOLS_RESOLVED=""
        run_project "$proj" || true
        ;;
      5)
        read -r -p "Ruta de proyecto a revisar (Enter para revisar global): " proj
        TOOLS_RESOLVED=""
        run_status "$proj"
        ;;
      6)
        INCLUDE_TOOLS=1
        TOOLS_RESOLVED=""
        run_uninstall ""
        ;;
      0) exit 0 ;;
      *) echo "Opcion invalida." ;;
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
        echo "[ERROR] --tools requiere una lista (ej. --tools antigravity,claude)"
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
      echo "[ERROR] Opcion desconocida: $1"
      show_help
      exit 1
      ;;
  esac
done

if [[ -n "$TOOLS_RAW" ]]; then
  TOOLS_RESOLVED="$(resolve_requested_tools "$TOOLS_RAW")"
fi

if [[ ! -d "$SOURCE_SKILLS" ]]; then
  echo "[ERROR] No se encontro $SOURCE_SKILLS"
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
