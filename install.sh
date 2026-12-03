#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SOURCE_AGENTS="$SCRIPT_DIR/.agents"
SOURCE_SKILLS="$SOURCE_AGENTS/skills"

MODE="menu"
PROJECT_PATH=""
INCLUDE_TOOLS=0
FORCE=0
DRY_RUN=0

show_help() {
  cat <<EOF
Uso:
  ./install.sh [opciones]

Modos:
  (sin argumentos)     Abre el menu interactivo
  --global             Enlaza ~/.agents -> .agents del repo
  --project [RUTA]     Enlaza <RUTA>/.agents -> .agents del repo (usa PWD si se omite RUTA)
  --status             Muestra el estado actual de los enlaces
  --uninstall          Elimina los enlaces simbolicos que apuntan a este repositorio

Opciones:
  --include-tools      Incluye enlaces de skills para herramientas (~/.gemini/antigravity, ~/.claude, ~/.cursor, ~/.codex)
  --force              Respalda directorios existentes (.backup.FECHA) y reemplaza enlaces previos
  --dry-run            Muestra las acciones sin realizar cambios
  -h, --help           Muestra esta ayuda

Ejemplos:
  ./install.sh --global
  ./install.sh --global --include-tools --force
  ./install.sh --project ~/proyectos/mi-app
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

create_symlink() {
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
    echo "[ERROR] No se puede enlazar una ruta sobre si misma: $link_path"
    return 1
  fi

  if [[ ! -d "$resolved_target" ]]; then
    echo "[ERROR] No existe el directorio origen: $target_path"
    return 1
  fi

  if [[ -L "$link_path" ]]; then
    local current_target
    current_target="$(resolve_link_target "$link_path")"
    if [[ "$current_target" == "$resolved_target" ]]; then
      echo "[OK] Ya enlazado: $link_path -> $resolved_target"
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
      echo "[WARN] Ya existe un directorio o archivo real en $link_path. Usa --force para respaldarlo y crear el symlink."
      return 1
    fi
    local stamp backup_path
    stamp="$(date +%Y%m%d-%H%M%S)"
    backup_path="${link_path}.backup.${stamp}"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[DRY-RUN] Respaldaria $link_path -> $backup_path"
    else
      mv "$link_path" "$backup_path"
      echo "[BACKUP] Movido existente a: $backup_path"
    fi
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Crearia symlink: $link_path -> $resolved_target"
    return 0
  fi

  mkdir -p "$link_parent"
  ln -s "$resolved_target" "$link_path"
  echo "[OK] Symlink creado: $link_path -> $resolved_target"
}

run_global() {
  local ok=0
  create_symlink "$HOME/.agents" "$SOURCE_AGENTS" || ok=1
  if [[ "$INCLUDE_TOOLS" -eq 1 ]]; then
    create_symlink "$HOME/.gemini/antigravity/skills" "$SOURCE_SKILLS" || ok=1
    create_symlink "$HOME/.claude/skills" "$SOURCE_SKILLS" || ok=1
    create_symlink "$HOME/.cursor/skills" "$SOURCE_SKILLS" || ok=1
    create_symlink "$HOME/.codex/skills" "$SOURCE_SKILLS" || ok=1
  fi
  return "$ok"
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
  proj="$(resolve_path "$proj")"

  local ok=0
  create_symlink "$proj/.agents" "$SOURCE_AGENTS" || ok=1
  if [[ "$INCLUDE_TOOLS" -eq 1 ]]; then
    create_symlink "$proj/.claude/skills" "$SOURCE_SKILLS" || ok=1
    create_symlink "$proj/.cursor/skills" "$SOURCE_SKILLS" || ok=1
    create_symlink "$proj/.codex/skills" "$SOURCE_SKILLS" || ok=1
  fi
  return "$ok"
}

print_link_status() {
  local link_path="$1"
  local expected="$2"
  local label="$3"
  local resolved_expected
  resolved_expected="$(resolve_path "$expected")"

  if [[ -L "$link_path" ]]; then
    local current
    current="$(resolve_link_target "$link_path")"
    if [[ "$current" == "$resolved_expected" ]]; then
      echo "  [ENLAZADO]    $link_path -> $resolved_expected ($label)"
    else
      echo "  [OTRO DEST]   $link_path -> $current ($label)"
    fi
  elif [[ -e "$link_path" ]]; then
    echo "  [DIR REAL]    $link_path (no es enlace simbolico) ($label)"
  else
    echo "  [NO EXISTE]   $link_path ($label)"
  fi
}

run_status() {
  local proj="${1:-}"
  echo ""
  echo "=== Estado de enlaces hacia $SOURCE_AGENTS ==="
  if [[ -z "$proj" ]]; then
    print_link_status "$HOME/.agents" "$SOURCE_AGENTS" "Global .agents"
    print_link_status "$HOME/.gemini/antigravity/skills" "$SOURCE_SKILLS" "Antigravity skills"
    print_link_status "$HOME/.claude/skills" "$SOURCE_SKILLS" "Claude Code skills"
    print_link_status "$HOME/.cursor/skills" "$SOURCE_SKILLS" "Cursor skills"
    print_link_status "$HOME/.codex/skills" "$SOURCE_SKILLS" "Codex skills"
  else
    proj="$(resolve_path "$proj")"
    print_link_status "$proj/.agents" "$SOURCE_AGENTS" "Proyecto .agents"
    print_link_status "$proj/.claude/skills" "$SOURCE_SKILLS" "Proyecto Claude skills"
    print_link_status "$proj/.cursor/skills" "$SOURCE_SKILLS" "Proyecto Cursor skills"
    print_link_status "$proj/.codex/skills" "$SOURCE_SKILLS" "Proyecto Codex skills"
  fi
  echo ""
}

remove_if_ours() {
  local link_path="$1"
  local norm_agents norm_skills
  norm_agents="$(resolve_path "$SOURCE_AGENTS")"
  norm_skills="$(resolve_path "$SOURCE_SKILLS")"

  if [[ ! -e "$link_path" && ! -L "$link_path" ]]; then
    return 0
  fi
  if [[ ! -L "$link_path" ]]; then
    echo "[OMITIDO] $link_path es un directorio real, no se elimina."
    return 0
  fi
  local current
  current="$(resolve_link_target "$link_path")"
  if [[ "$current" == "$norm_agents" || "$current" == "$norm_skills" ]]; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[DRY-RUN] Eliminaria enlace: $link_path"
    else
      rm "$link_path"
      echo "[ELIMINADO] Enlace removido: $link_path"
    fi
  else
    echo "[OMITIDO] $link_path apunta a otro destino ($current)."
  fi
}

run_uninstall() {
  local proj="${1:-}"
  if [[ -z "$proj" ]]; then
    remove_if_ours "$HOME/.agents"
    if [[ "$INCLUDE_TOOLS" -eq 1 ]]; then
      remove_if_ours "$HOME/.gemini/antigravity/skills"
      remove_if_ours "$HOME/.claude/skills"
      remove_if_ours "$HOME/.cursor/skills"
      remove_if_ours "$HOME/.codex/skills"
    fi
  else
    proj="$(resolve_path "$proj")"
    remove_if_ours "$proj/.agents"
    if [[ "$INCLUDE_TOOLS" -eq 1 ]]; then
      remove_if_ours "$proj/.claude/skills"
      remove_if_ours "$proj/.cursor/skills"
      remove_if_ours "$proj/.codex/skills"
    fi
  fi
}

run_menu() {
  while true; do
    echo ""
    echo "============================================="
    echo "  agent-skills | Gestor de enlaces (.agents) "
    echo "============================================="
    echo "Origen del repo: $SOURCE_AGENTS"
    echo ""
    echo "  1) Enlace global (~/.agents -> repo)"
    echo "  2) Enlace global + herramientas (Antigravity, Claude, Cursor, Codex)"
    echo "  3) Enlace en un proyecto (<proyecto>/.agents -> repo)"
    echo "  4) Ver estado de enlaces"
    echo "  5) Desinstalar enlaces globales"
    echo "  0) Salir"
    echo ""
    read -r -p "Elige una opcion: " choice
    case "$choice" in
      1)
        INCLUDE_TOOLS=0
        run_global || true
        ;;
      2)
        INCLUDE_TOOLS=1
        run_global || true
        ;;
      3)
        read -r -p "Ingresa la ruta del proyecto (ej. ~/proyectos/mi-app): " proj
        if [[ -z "$proj" || ! -d "$proj" ]]; then
          echo "[ERROR] Ruta invalida o inexistente: $proj"
          continue
        fi
        read -r -p "¿Enlazar tambien .claude/.cursor/.codex dentro del proyecto? (s/N): " ask_tools
        if [[ "$ask_tools" =~ ^[sSyY] ]]; then
          INCLUDE_TOOLS=1
        else
          INCLUDE_TOOLS=0
        fi
        run_project "$proj" || true
        ;;
      4)
        read -r -p "Ruta de proyecto a revisar (Enter para omitir): " proj
        run_status "$proj"
        ;;
      5)
        INCLUDE_TOOLS=1
        run_uninstall ""
        ;;
      0) exit 0 ;;
      *) echo "Opcion invalida." ;;
    esac
  done
}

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

if [[ ! -d "$SOURCE_AGENTS" ]]; then
  echo "[ERROR] No se encontro $SOURCE_AGENTS"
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
