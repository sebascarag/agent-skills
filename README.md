# agent-skills

Repositorio personal de skills para agentes de IA, con instaladores para **Windows** y **macOS/Linux** que crean enlaces simbólicos **por cada skill** dentro de `.\.agents\skills` (`.agents/skills/`), respetando por completo las skills existentes de otros orígenes.

## Cómo funciona (convivencia con otras skills)

En lugar de reemplazar toda la carpeta `.agents` o `.agents/skills`, los instaladores:

1. Mantienen `.agents/skills/` del destino como una **carpeta real**.
2. Enlazan individualmente cada carpeta propia ubicada en `<repo>/skills/<mi-skill>/` dentro del destino (`<destino>/.agents/skills/<mi-skill>`).
3. Dejan intactas todas las demás skills instaladas desde otros orígenes (marketplaces, plugins, `npx skills`, skills locales de un proyecto, etc.).
4. Al desinstalar (`uninstall`), solo eliminan los enlaces que apuntan a este repositorio.

```text
destino/.agents/skills/
├── skill-de-otro-origen/          # Carpeta o symlink externo (intacto)
├── mi-skill-1 -> <repo>/skills/mi-skill-1
└── mi-skill-2 -> <repo>/skills/mi-skill-2
```

## Estructura del repositorio

```text
agent-skills/
├── skills/                   # Aquí guardas únicamente tus skills propias
├── templates/
│   └── SKILL.md.example      # Plantilla base para crear nuevas skills
├── install.ps1               # Script ejecutable PowerShell para Windows
├── install.sh                # Script Bash ejecutable para macOS / Linux
├── .gitattributes
├── .gitignore
└── README.md
```

---

## Cómo agregar una nueva skill

1. Crea una carpeta dentro de `skills/`, por ejemplo `skills/mi-skill/`.
2. Copia `templates/SKILL.md.example` dentro de esa carpeta y renómbralo a `SKILL.md`.
3. Edita el frontmatter YAML (`name`, `description`) y las instrucciones de la skill.
4. Vuelve a ejecutar el instalador para enlazar la nueva skill (con `-Prune` / `--prune` si también eliminaste alguna skill del repo).

---

## Uso en Windows (PowerShell)

Ejecuta `install.ps1` desde PowerShell:

### Menú interactivo

```powershell
.\install.ps1
```

### Comandos directos

```powershell
# Enlazar cada skill propia en %USERPROFILE%\.agents\skills\<skill>
.\install.ps1 -Mode global

# Enlazar en global + solo herramientas ya detectadas en tu equipo
.\install.ps1 -Mode global -IncludeTools

# Enlazar en global + herramientas específicas (crea su carpeta si no existe)
.\install.ps1 -Mode global -Tools antigravity,claude

# Enlazar en un proyecto específico: <proyecto>\.agents\skills\<skill>
.\install.ps1 -Mode project -ProjectPath "C:\Ruta\A\Tu\Proyecto"

# Enlazar en un proyecto + herramientas específicas
.\install.ps1 -Mode project -ProjectPath "C:\Ruta\A\Tu\Proyecto" -Tools claude,cursor

# Ver estado de tus skills y cuántas skills externas conviven
.\install.ps1 -Mode status

# Limpiar enlaces huérfanos si eliminaste una skill del repo
.\install.ps1 -Mode global -IncludeTools -Prune

# Simular sin modificar archivos
.\install.ps1 -Mode global -IncludeTools -DryRun

# Desinstalar únicamente los enlaces que apuntan a este repo
.\install.ps1 -Mode uninstall -IncludeTools
```

> **Si PowerShell bloquea la ejecución de scripts:**
> Puedes ejecutarlo directamente con:
> ```powershell
> powershell -ExecutionPolicy Bypass -File .\install.ps1
> ```
> O habilitar scripts locales para tu usuario una sola vez:
> ```powershell
> Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
> ```

> **Notas sobre enlaces en Windows:**
> - Los `SymbolicLink` nativos requieren **Modo para programadores** activo (`Configuración > Sistema > Para programadores`) o una terminal como **Administrador**.
> - Con el modo por defecto (`-LinkType auto`), si no hay permisos para `SymbolicLink`, se crea un **Directory Junction (`/J`)** sin necesidad de administrador.
> - Si ya existe una carpeta real con el mismo nombre de una de tus skills, el script **la respeta y no la borra**; usa `-Force` solo si deseas moverla primero a `<skill>.backup.<fecha>`.

---

## Uso en macOS / Linux

```bash
chmod +x ./install.sh   # Solo si fuera necesario
./install.sh            # Menú interactivo
```

### Comandos directos

```bash
# Enlazar cada skill propia en ~/.agents/skills/<skill>
./install.sh --global

# Enlazar en global + solo herramientas ya detectadas en tu equipo
./install.sh --global --include-tools

# Enlazar en global + herramientas específicas (crea su carpeta si no existe)
./install.sh --global --tools antigravity,claude

# Enlazar en un proyecto específico: <proyecto>/.agents/skills/<skill>
./install.sh --project ~/proyectos/mi-app

# Enlazar en un proyecto + herramientas específicas
./install.sh --project ~/proyectos/mi-app --tools claude,cursor

# Ver estado de tus skills y cuántas skills externas conviven
./install.sh --status

# Limpiar symlinks huérfanos de skills eliminadas del repo
./install.sh --global --include-tools --prune

# Simular sin modificar archivos
./install.sh --global --include-tools --dry-run

# Desinstalar únicamente los symlinks que apuntan a este repo
./install.sh --uninstall --include-tools
```

> **Nota de seguridad:** Si en el destino ya existe una skill real con el mismo nombre que una de tus skills, `./install.sh` la respeta y la omite. Usa `--force` únicamente si quieres respaldarla como `<skill>.backup.<fecha>` antes de crear el symlink.

---

## Enlazar una sola skill manualmente

Si en lugar de enlazar todas las skills del repositorio solo quieres enlazar una skill específica, puedes crear su enlace directamente sin afectar el resto de skills existentes en `.agents/skills`:

### Windows (PowerShell)

```powershell
# Asegúrate de que la carpeta destino exista
New-Item -ItemType Directory -Path "$HOME\.agents\skills" -Force | Out-Null

# Enlace global (usa -ItemType Junction si no tienes Modo para programadores o permisos de Admin)
New-Item -ItemType SymbolicLink `
  -Path "$HOME\.agents\skills\<nombre-skill>" `
  -Target "<ruta-repo>\skills\<nombre-skill>"

# Enlace para un proyecto específico
New-Item -ItemType Directory -Path "<ruta-proyecto>\.agents\skills" -Force | Out-Null
New-Item -ItemType SymbolicLink `
  -Path "<ruta-proyecto>\.agents\skills\<nombre-skill>" `
  -Target "<ruta-repo>\skills\<nombre-skill>"
```

### macOS / Linux

```bash
# Enlace global
mkdir -p ~/.agents/skills
ln -s "<ruta-repo>/skills/<nombre-skill>" ~/.agents/skills/<nombre-skill>

# Enlace para un proyecto específico
mkdir -p "<ruta-proyecto>/.agents/skills"
ln -s "<ruta-repo>/skills/<nombre-skill>" "<ruta-proyecto>/.agents/skills/<nombre-skill>"
```

---

## Rutas soportadas

| Alcance | Carpeta destino (real) | Enlaces creados por cada skill |
| --- | --- | --- |
| Global | `~/.agents/skills/` (`%USERPROFILE%\.agents\skills\`) | `<destino>/<skill>` → `skills/<skill>` |
| Antigravity (`--include-tools`) | `~/.gemini/antigravity/skills/` | `<destino>/<skill>` → `skills/<skill>` |
| Claude Code (`--include-tools`) | `~/.claude/skills/` | `<destino>/<skill>` → `skills/<skill>` |
| Cursor (`--include-tools`) | `~/.cursor/skills/` | `<destino>/<skill>` → `skills/<skill>` |
| Codex (`--include-tools`) | `~/.codex/skills/` | `<destino>/<skill>` → `skills/<skill>` |
| Proyecto (`--project`) | `<proyecto>/.agents/skills/` | `<destino>/<skill>` → `skills/<skill>` |
