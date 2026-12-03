# agent-skills

Personal repository for AI agent skills, with installers for **Windows** and **macOS/Linux** that create **per-skill symbolic links** inside `.\.agents\skills` (`.agents/skills/`), fully preserving existing skills from other sources.

## How It Works (Coexistence with Other Skills)

Instead of replacing the entire `.agents` or `.agents/skills` folder, the installers:

1. Keep the target `.agents/skills/` as a **real directory**.
2. Individually symlink each skill folder stored under `<repo>/skills/<my-skill>/` into `<target>/.agents/skills/<my-skill>`.
3. Leave all other skills from external sources (marketplaces, plugins, `npx skills`, project-local skills, etc.) untouched.
4. Remove **only** symlinks pointing to this repository when running `uninstall`.

```text
target/.agents/skills/
├── skill-from-other-source/       # External folder or symlink (untouched)
├── my-skill-1 -> <repo>/skills/my-skill-1
└── my-skill-2 -> <repo>/skills/my-skill-2
```

## Repository Structure

```text
agent-skills/
├── skills/                   # Store only your own skills here
├── templates/
│   └── SKILL.md.example      # Starter template for creating new skills
├── install.ps1               # PowerShell installer for Windows
├── install.sh                # Executable Bash installer for macOS / Linux
├── .gitattributes
├── .gitignore
└── README.md
```

---

## Adding a New Skill

1. Create a folder under `skills/`, for example `skills/my-skill/`.
2. Copy `templates/SKILL.md.example` into that folder and rename it to `SKILL.md`.
3. Edit the YAML frontmatter (`name`, `description`) and skill instructions.
4. Re-run the installer to link the new skill (add `-Prune` / `--prune` if you also removed skills from the repo).

---

## Usage on Windows (PowerShell)

Run `install.ps1` from PowerShell:

### Interactive Menu

```powershell
.\install.ps1
```

### Direct Commands

```powershell
# Link each skill into %USERPROFILE%\.agents\skills\<skill>
.\install.ps1 -Mode global

# Link globally + only tools already detected on your machine
.\install.ps1 -Mode global -IncludeTools

# Link globally + specific tools (creates their folders if missing)
.\install.ps1 -Mode global -Tools antigravity,claude

# Link into a specific project: <project>\.agents\skills\<skill>
.\install.ps1 -Mode project -ProjectPath "C:\Path\To\Your\Project"

# Link into a project + specific tools
.\install.ps1 -Mode project -ProjectPath "C:\Path\To\Your\Project" -Tools claude,cursor

# Check link status and count preserved external skills
.\install.ps1 -Mode status

# Remove broken links left behind after deleting a skill from the repo
.\install.ps1 -Mode global -IncludeTools -Prune

# Preview changes without modifying anything
.\install.ps1 -Mode global -IncludeTools -DryRun

# Uninstall only links pointing to this repository
.\install.ps1 -Mode uninstall -IncludeTools
```

> **If PowerShell blocks script execution:**
> Run it directly with bypass:
> ```powershell
> powershell -ExecutionPolicy Bypass -File .\install.ps1
> ```
> Or allow local scripts for your user once:
> ```powershell
> Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
> ```

> **Notes on Links in Windows:**
> - Native `SymbolicLink` creation requires **Developer Mode** enabled (`Settings > System > For developers`) or an **Administrator** terminal.
> - With the default `-LinkType auto`, if `SymbolicLink` lacks privileges, the script automatically falls back to a **Directory Junction (`/J`)** without requiring Administrator rights.
> - If a real folder with the same name as one of your skills already exists, the script **preserves it and does not delete it**; pass `-Force` only if you want to move it to `<skill>.backup.<timestamp>` first.

---

## Usage on macOS / Linux

```bash
chmod +x ./install.sh   # Only if needed
./install.sh            # Interactive menu
```

### Direct Commands

```bash
# Link each skill into ~/.agents/skills/<skill>
./install.sh --global

# Link globally + only tools already detected on your machine
./install.sh --global --include-tools

# Link globally + specific tools (creates their folders if missing)
./install.sh --global --tools antigravity,claude

# Link into a specific project: <project>/.agents/skills/<skill>
./install.sh --project ~/projects/my-app

# Link into a project + specific tools
./install.sh --project ~/projects/my-app --tools claude,cursor

# Check link status and count preserved external skills
./install.sh --status

# Remove broken symlinks left behind after deleting a skill from the repo
./install.sh --global --include-tools --prune

# Preview changes without modifying anything
./install.sh --global --include-tools --dry-run

# Uninstall only symlinks pointing to this repository
./install.sh --uninstall --include-tools
```

> **Safety Note:** If a real directory with the same name as one of your skills already exists at the target, `./install.sh` preserves and skips it. Pass `--force` only if you want to back it up to `<skill>.backup.<timestamp>` before creating the symlink.

---

## Linking a Single Skill Manually

If you only want to link one specific skill instead of all skills in the repository, you can create its link directly without affecting any other skills in `.agents/skills`:

### Windows (PowerShell)

```powershell
# Make sure the target directory exists
New-Item -ItemType Directory -Path "$HOME\.agents\skills" -Force | Out-Null

# Global link (use -ItemType Junction if you don't have Developer Mode or Admin rights)
New-Item -ItemType SymbolicLink `
  -Path "$HOME\.agents\skills\<skill-name>" `
  -Target "<repo-path>\skills\<skill-name>"

# Project-specific link
New-Item -ItemType Directory -Path "<project-path>\.agents\skills" -Force | Out-Null
New-Item -ItemType SymbolicLink `
  -Path "<project-path>\.agents\skills\<skill-name>" `
  -Target "<repo-path>\skills\<skill-name>"
```

### macOS / Linux

```bash
# Global link
mkdir -p ~/.agents/skills
ln -s "<repo-path>/skills/<skill-name>" ~/.agents/skills/<skill-name>

# Project-specific link
mkdir -p "<project-path>/.agents/skills"
ln -s "<repo-path>/skills/<skill-name>" "<project-path>/.agents/skills/<skill-name>"
```

---

## Supported Paths

| Scope | Target Folder (real directory) | Links Created Per Skill |
| --- | --- | --- |
| Global | `~/.agents/skills/` (`%USERPROFILE%\.agents\skills\`) | `<target>/<skill>` -> `skills/<skill>` |
| Antigravity (`--include-tools` / `--tools antigravity`) | `~/.gemini/antigravity/skills/` | `<target>/<skill>` -> `skills/<skill>` |
| Claude Code (`--include-tools` / `--tools claude`) | `~/.claude/skills/` | `<target>/<skill>` -> `skills/<skill>` |
| Cursor (`--include-tools` / `--tools cursor`) | `~/.cursor/skills/` | `<target>/<skill>` -> `skills/<skill>` |
| Codex (`--include-tools` / `--tools codex`) | `~/.codex/skills/` | `<target>/<skill>` -> `skills/<skill>` |
| Project (`--project`) | `<project>/.agents/skills/` | `<target>/<skill>` -> `skills/<skill>` |
