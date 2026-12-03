# agent-skills

Repositorio centralizado de skills para agentes de IA, con instaladores ejecutables para **Windows** y **macOS** que crean enlaces simbólicos hacia `.\.agents` (`.agents/`).

## Estructura del repositorio

```text
agent-skills/
├── .agents/
│   └── skills/               # Carpeta principal donde viven tus skills
├── templates/
│   └── SKILL.md.example      # Plantilla base para crear nuevas skills
├── install.bat               # Ejecutable para Windows (doble clic o terminal)
├── install.ps1               # Script PowerShell para Windows
├── install.sh                # Script Bash ejecutable para macOS / Linux
├── .gitattributes
├── .gitignore
└── README.md
```

---

## Cómo agregar una nueva skill

1. Crea una carpeta dentro de `.agents/skills/`, por ejemplo `.agents/skills/mi-skill/`.
2. Copia `templates/SKILL.md.example` dentro de esa carpeta y renómbralo a `SKILL.md`.
3. Edita el frontmatter YAML (`name`, `description`) y las instrucciones de la skill.

---

## Uso en Windows

Puedes hacer **doble clic** en `install.bat` para abrir el menú interactivo o ejecutarlo desde PowerShell / CMD.

### Menú interactivo

```powershell
.\install.bat
```

### Comandos directos (Windows)

`install.bat` ejecuta `install.ps1` con `-ExecutionPolicy Bypass`, por lo que funciona incluso si PowerShell tiene la política de ejecución restringida:

```powershell
# Enlace global: %USERPROFILE%\.agents -> .\.agents
.\install.bat -Mode global

# Enlace global + herramientas (Antigravity, Claude Code, Cursor, Codex)
.\install.bat -Mode global -IncludeTools

# Enlace para un proyecto específico: <proyecto>\.agents -> .\.agents
.\install.bat -Mode project -ProjectPath "C:\Ruta\A\Tu\Proyecto"

# Ver estado actual de los enlaces
.\install.bat -Mode status

# Simular sin modificar archivos
.\install.bat -Mode global -IncludeTools -DryRun

# Desinstalar enlaces creados hacia este repo
.\install.bat -Mode uninstall -IncludeTools
```

> **Nota sobre permisos en Windows:**
> - Los `SymbolicLink` nativos en Windows requieren **Modo para programadores** activo (`Configuración > Sistema > Para programadores`) o ejecutar la terminal como **Administrador**.
> - Con el modo por defecto (`-LinkType auto`), si no hay permisos para `SymbolicLink`, el script crea automáticamente un **Directory Junction (`/J`)** sin necesidad de permisos de administrador.
> - Si ya existe una carpeta real en el destino, el script **no la borra**: usa `-Force` para moverla primero a `<carpeta>.backup.<fecha>`.

---

## Uso en macOS / Linux

Primero otorga permisos de ejecución (solo la primera vez si fuera necesario):

```bash
chmod +x ./install.sh
```

### Menú interactivo

```bash
./install.sh
```

### Comandos directos

```bash
# Enlace global: ~/.agents -> ./.agents
./install.sh --global

# Enlace global + herramientas (Antigravity, Claude Code, Cursor, Codex)
./install.sh --global --include-tools

# Enlace para un proyecto específico: <proyecto>/.agents -> ./.agents
./install.sh --project ~/proyectos/mi-app

# Ver estado actual de los enlaces
./install.sh --status

# Simular sin modificar archivos
./install.sh --global --include-tools --dry-run

# Desinstalar enlaces creados hacia este repo
./install.sh --uninstall --include-tools
```

> **Nota de seguridad:** Si ya existe un directorio real en la ruta destino, `./install.sh` no lo sobrescribe por defecto. Agrega `--force` para respaldarlo como `<carpeta>.backup.<fecha>` antes de crear el symlink.

---

## Rutas que se enlazan

| Alcance | Destino del enlace | Apunta a (en este repo) |
| --- | --- | --- |
| Global | `~/.agents` (`%USERPROFILE%\.agents`) | `.agents/` |
| Antigravity (`--include-tools`) | `~/.gemini/antigravity/skills` | `.agents/skills/` |
| Claude Code (`--include-tools`) | `~/.claude/skills` | `.agents/skills/` |
| Cursor (`--include-tools`) | `~/.cursor/skills` | `.agents/skills/` |
| Codex (`--include-tools`) | `~/.codex/skills` | `.agents/skills/` |
| Proyecto (`--project`) | `<proyecto>/.agents` | `.agents/` |
