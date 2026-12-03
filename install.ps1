<#
.SYNOPSIS
    Crea enlaces simbolicos (o junctions) por cada skill propia hacia .\.agents\skills respetando skills existentes de otros origenes.

.DESCRIPTION
    En lugar de reemplazar toda la carpeta .\.agents o .\.agents\skills, este script recorre cada skill
    propia ubicada en <repo>\skills\<nombre-skill> y crea un enlace individual dentro de:
      - Global: $HOME\.agents\skills\<nombre-skill> (y opcionalmente en .gemini\antigravity\skills, .claude\skills, .cursor\skills, .codex\skills)
      - Proyecto: <proyecto>\.agents\skills\<nombre-skill> (y opcionalmente en .claude\skills, .cursor\skills, .codex\skills del proyecto)

    Cualquier skill existente de otro origen en las carpetas destino permanece intacta.

.EXAMPLE
    .\install.ps1
    Abre el menu interactivo.

.EXAMPLE
    .\install.ps1 -Mode global -IncludeTools
    Enlaza cada skill propia en $HOME\.agents\skills y en Antigravity, Claude, Cursor y Codex.

.EXAMPLE
    .\install.ps1 -Mode project -ProjectPath "C:\Proyectos\mi-app"
    Enlaza cada skill propia en C:\Proyectos\mi-app\.agents\skills\<skill>.
#>
[CmdletBinding()]
param(
    [ValidateSet("menu", "global", "project", "status", "uninstall")]
    [string]$Mode = "menu",

    [string]$ProjectPath = "",

    [switch]$IncludeTools,

    [string[]]$Tools = @(),

    [ValidateSet("auto", "symlink", "junction")]
    [string]$LinkType = "auto",

    [switch]$Prune,

    [switch]$Force,

    [switch]$DryRun,

    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = $PSScriptRoot
$SourceSkills = Join-Path $RepoRoot "skills"

function Show-Help {
    Write-Host @'
Uso:
  .\install.ps1 [opciones]

Modos (-Mode):
  menu       Menu interactivo (por defecto)
  global     Enlaza cada skill en $HOME\.agents\skills\<skill>
  project    Enlaza cada skill en <ProjectPath>\.agents\skills\<skill>
  status     Muestra el estado de tus skills y detecta cuantas skills externas conviven
  uninstall  Elimina solo los enlaces que apuntan a skills de este repositorio

Opciones:
  -ProjectPath <ruta>   Ruta del proyecto destino (para -Mode project/status/uninstall)
  -IncludeTools         Detecta herramientas existentes (.gemini/antigravity, .claude, .cursor, .codex) y enlaza en ellas
  -Tools <lista>        Lista explicita de herramientas (antigravity, claude, cursor, codex o all); crea sus carpetas si faltan
  -LinkType <tipo>      auto (defecto: symlink con fallback a junction) | symlink | junction
  -Prune                Elimina enlaces rotos en destino que apuntaban a skills borradas de este repo
  -Force                Respalda una skill real con el mismo nombre (.backup.FECHA) y reemplaza enlaces previos
  -DryRun               Muestra las acciones sin realizar cambios
  -Help                 Muestra esta ayuda

Ejemplos:
  .\install.ps1 -Mode global
  .\install.ps1 -Mode global -IncludeTools
  .\install.ps1 -Mode global -Tools antigravity,claude
  .\install.ps1 -Mode project -ProjectPath "C:\mi-proyecto" -Tools claude,cursor
  .\install.ps1 -Mode status
  .\install.ps1 -Mode uninstall -IncludeTools
'@
}

function Normalize-PathValue {
    param([string]$PathValue)
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return "" }
    $cleaned = $PathValue -replace '^\\\\\?\\', ''
    try {
        $cleaned = [System.IO.Path]::GetFullPath($cleaned)
    } catch {
        # Mantener valor limpio si no se puede resolver
    }
    return $cleaned.TrimEnd('\', '/').ToLowerInvariant()
}

function Get-RepoSkills {
    if (-not (Test-Path -LiteralPath $SourceSkills)) { return }
    $dirs = @(Get-ChildItem -LiteralPath $SourceSkills -Directory -Force | Where-Object {
        -not $_.Name.StartsWith(".")
    } | Sort-Object Name)
    return $dirs
}

function Test-PathExistsRaw {
    param([string]$Path)
    # Detecta incluso enlaces simbolicos rotos
    try {
        $null = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Test-IsReparsePoint {
    param([string]$Path)
    if (-not (Test-PathExistsRaw -Path $Path)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force
    return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Get-LinkTargetNormalized {
    param([string]$Path)
    if (-not (Test-PathExistsRaw -Path $Path)) { return "" }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSObject.Properties['Target'] -and $item.Target) {
        $rawTarget = if ($item.Target -is [array]) { $item.Target[0] } else { [string]$item.Target }
        if (-not [System.IO.Path]::IsPathRooted($rawTarget)) {
            $parent = Split-Path -Parent $Path
            $rawTarget = Join-Path $parent $rawTarget
        }
        return (Normalize-PathValue $rawTarget)
    }
    return ""
}

function Test-TargetBelongsToRepo {
    param([string]$NormalizedTarget)
    if ([string]::IsNullOrWhiteSpace($NormalizedTarget)) { return $false }
    $normRepoSkills = Normalize-PathValue $SourceSkills
    return (
        $NormalizedTarget -eq $normRepoSkills -or
        $NormalizedTarget.StartsWith("$normRepoSkills\")
    )
}

function Remove-ReparsePointSafely {
    param([string]$LinkPath)
    if ($DryRun) {
        Write-Host "[DRY-RUN] Eliminaria enlace: $LinkPath" -ForegroundColor Cyan
        return
    }
    try {
        [System.IO.Directory]::Delete($LinkPath, $false)
    } catch {
        [System.IO.File]::Delete($LinkPath)
    }
}

function Ensure-RealDirectory {
    param([string]$DirPath)
    $normDir = Normalize-PathValue $DirPath
    $normSourceSkills = Normalize-PathValue $SourceSkills
    if ($normDir -eq $normSourceSkills) {
        Write-Host "[ERROR] El directorio destino coincide con el origen del repositorio: $DirPath" -ForegroundColor Red
        return $false
    }

    if (Test-PathExistsRaw -Path $DirPath) {
        if (Test-IsReparsePoint -Path $DirPath) {
            $target = Get-LinkTargetNormalized -Path $DirPath
            Write-Host "[WARN] $DirPath es un enlace completo (-> $target), no un directorio real." -ForegroundColor Yellow
            Write-Host "       Para respetar skills de otros origenes, debe ser una carpeta real." -ForegroundColor Yellow
            return $false
        }
        return $true
    }

    if ($DryRun) {
        Write-Host "[DRY-RUN] Crearia carpeta destino: $DirPath" -ForegroundColor Cyan
        return $true
    }

    New-Item -ItemType Directory -Path $DirPath -Force | Out-Null
    return $true
}

function New-SkillLink {
    param(
        [string]$LinkPath,
        [string]$TargetPath
    )

    $normLink = Normalize-PathValue $LinkPath
    $normTarget = Normalize-PathValue $TargetPath

    if ($normLink -eq $normTarget) {
        Write-Host "[ERROR] No se puede enlazar una skill sobre si misma: $LinkPath" -ForegroundColor Red
        return $false
    }

    if (-not (Test-Path -LiteralPath $TargetPath)) {
        Write-Host "[ERROR] No existe la skill origen: $TargetPath" -ForegroundColor Red
        return $false
    }

    if (Test-PathExistsRaw -Path $LinkPath) {
        if (Test-IsReparsePoint -Path $LinkPath) {
            $currentTarget = Get-LinkTargetNormalized -Path $LinkPath
            if ($currentTarget -eq $normTarget) {
                Write-Host "[OK] Ya enlazada: $LinkPath -> $TargetPath" -ForegroundColor Green
                return $true
            }
            if (-not $Force) {
                Write-Host "[WARN] Ya existe un enlace distinto en $LinkPath (apunta a '$currentTarget'). Usa -Force para reemplazar." -ForegroundColor Yellow
                return $false
            }
            Remove-ReparsePointSafely -LinkPath $LinkPath
        } else {
            if (-not $Force) {
                Write-Host "[WARN] Ya existe una carpeta real con el mismo nombre en $LinkPath. Se respeta; usa -Force para respaldarla y enlazar." -ForegroundColor Yellow
                return $false
            }
            $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
            $backupPath = "$LinkPath.backup.$stamp"
            if ($DryRun) {
                Write-Host "[DRY-RUN] Respaldaria existente $LinkPath -> $backupPath" -ForegroundColor Cyan
            } else {
                Move-Item -LiteralPath $LinkPath -Destination $backupPath -Force
                Write-Host "[BACKUP] Movido existente a: $backupPath" -ForegroundColor DarkYellow
            }
        }
    }

    if ($DryRun) {
        Write-Host "[DRY-RUN] Enlazaria skill ($LinkType): $LinkPath -> $TargetPath" -ForegroundColor Cyan
        return $true
    }

    $created = $false
    if ($LinkType -eq "symlink" -or $LinkType -eq "auto") {
        try {
            New-Item -ItemType SymbolicLink -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
            Write-Host "[OK] SymbolicLink creado: $LinkPath -> $TargetPath" -ForegroundColor Green
            $created = $true
        } catch {
            if ($LinkType -eq "symlink") {
                Write-Host "[ERROR] No se pudo crear SymbolicLink en Windows." -ForegroundColor Red
                Write-Host "        Activa el 'Modo para programadores' en Configuracion o ejecuta PowerShell como Administrador." -ForegroundColor Yellow
                Write-Host "        Detalle: $($_.Exception.Message)" -ForegroundColor DarkGray
                return $false
            }
            Write-Host "[INFO] Sin permisos de SymbolicLink; usando Directory Junction (/J)..." -ForegroundColor Yellow
        }
    }

    if (-not $created) {
        try {
            New-Item -ItemType Junction -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
            Write-Host "[OK] Junction creado: $LinkPath -> $TargetPath" -ForegroundColor Green
            $created = $true
        } catch {
            Write-Host "[ERROR] No se pudo crear Junction en ${LinkPath}: $($_.Exception.Message)" -ForegroundColor Red
            return $false
        }
    }

    return $true
}

function Test-PathSafe {
    param([string]$Path)
    try {
        return (Test-Path -LiteralPath $Path -ErrorAction Stop)
    } catch {
        return $false
    }
}

function Resolve-RequestedTools {
    param([string[]]$ToolArgs)

    $valid = @("antigravity", "claude", "cursor", "codex")
    $resolved = New-Object System.Collections.Generic.List[string]

    foreach ($rawEntry in $ToolArgs) {
        if ([string]::IsNullOrWhiteSpace($rawEntry)) { continue }
        foreach ($token in ($rawEntry -split ',')) {
            $name = $token.Trim().ToLowerInvariant()
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            if ($name -eq "all") {
                foreach ($v in $valid) {
                    if (-not $resolved.Contains($v)) { $resolved.Add($v) }
                }
                continue
            }
            if ($valid -notcontains $name) {
                throw "Herramienta desconocida '$name'. Opciones validas: antigravity, claude, cursor, codex, all"
            }
            if (-not $resolved.Contains($name)) { $resolved.Add($name) }
        }
    }
    return $resolved.ToArray()
}

function Get-ToolCatalog {
    param(
        [string]$Scope,
        [string]$ResolvedProject = ""
    )

    if ($Scope -eq "global") {
        return @(
            @{ Id = "antigravity"; BaseDir = (Join-Path $HOME ".gemini\antigravity"); Dir = (Join-Path $HOME ".gemini\antigravity\skills"); Label = "Antigravity skills" },
            @{ Id = "claude";      BaseDir = (Join-Path $HOME ".claude");             Dir = (Join-Path $HOME ".claude\skills");             Label = "Claude Code skills" },
            @{ Id = "cursor";      BaseDir = (Join-Path $HOME ".cursor");             Dir = (Join-Path $HOME ".cursor\skills");             Label = "Cursor skills" },
            @{ Id = "codex";       BaseDir = (Join-Path $HOME ".codex");              Dir = (Join-Path $HOME ".codex\skills");              Label = "Codex skills" }
        )
    }

    return @(
        @{ Id = "claude"; BaseDir = (Join-Path $ResolvedProject ".claude"); Dir = (Join-Path $ResolvedProject ".claude\skills"); Label = "Proyecto Claude skills" },
        @{ Id = "cursor"; BaseDir = (Join-Path $ResolvedProject ".cursor"); Dir = (Join-Path $ResolvedProject ".cursor\skills"); Label = "Proyecto Cursor skills" },
        @{ Id = "codex";  BaseDir = (Join-Path $ResolvedProject ".codex");  Dir = (Join-Path $ResolvedProject ".codex\skills");  Label = "Proyecto Codex skills" }
    )
}

function Get-TargetSkillDirectories {
    param(
        [string]$Scope,
        [string]$BaseProjectPath,
        [bool]$WithTools,
        [string[]]$SelectedTools = @(),
        [switch]$IncludeMissingForUninstall
    )

    $targets = @()
    $resolvedProject = if ($Scope -eq "project") { [System.IO.Path]::GetFullPath($BaseProjectPath) } else { "" }

    if ($Scope -eq "global") {
        $targets += @{ Id = "agents"; BaseDir = (Join-Path $HOME ".agents"); Dir = (Join-Path $HOME ".agents\skills"); Label = "Global .agents\skills" }
    } else {
        $targets += @{ Id = "agents"; BaseDir = (Join-Path $resolvedProject ".agents"); Dir = (Join-Path $resolvedProject ".agents\skills"); Label = "Proyecto .agents\skills" }
    }

    $catalog = @(Get-ToolCatalog -Scope $Scope -ResolvedProject $resolvedProject)

    if ($SelectedTools.Count -gt 0) {
        if ($Scope -eq "project" -and ($SelectedTools -contains "antigravity")) {
            Write-Host "[INFO] Antigravity ya lee <proyecto>\.agents\skills directamente." -ForegroundColor Gray
        }
        foreach ($tool in $catalog) {
            if ($SelectedTools -contains $tool.Id) {
                $targets += $tool
            }
        }
    } elseif ($IncludeMissingForUninstall) {
        foreach ($tool in $catalog) {
            $targets += $tool
        }
    } elseif ($WithTools) {
        $detectedCount = 0
        foreach ($tool in $catalog) {
            if (Test-PathSafe -Path $tool.BaseDir) {
                Write-Host ("[DETECTADA] {0} ({1})" -f $tool.Id, $tool.BaseDir) -ForegroundColor DarkCyan
                $targets += $tool
                $detectedCount++
            }
        }
        if ($detectedCount -eq 0) {
            Write-Host "[INFO] No se detectaron carpetas previas de herramientas (.gemini/antigravity, .claude, .cursor, .codex)." -ForegroundColor Yellow
            Write-Host "       Usa -Tools <lista> (ej. -Tools antigravity,claude) si deseas crearlas explicitamente." -ForegroundColor Gray
        }
    }
    return $targets
}

function Invoke-PruneInDirectory {
    param([string]$TargetSkillsDir)
    if (-not (Test-Path -LiteralPath $TargetSkillsDir)) { return }
    if (Test-IsReparsePoint -Path $TargetSkillsDir) { return }

    $items = @(Get-ChildItem -LiteralPath $TargetSkillsDir -Force -ErrorAction SilentlyContinue)
    foreach ($item in $items) {
        if (-not (Test-IsReparsePoint -Path $item.FullName)) { continue }
        $currentTarget = Get-LinkTargetNormalized -Path $item.FullName
        if ((Test-TargetBelongsToRepo -NormalizedTarget $currentTarget) -and (-not (Test-Path -LiteralPath $currentTarget))) {
            Remove-ReparsePointSafely -LinkPath $item.FullName
            if (-not $DryRun) {
                Write-Host "[PRUNE] Enlace huerfano eliminado: $($item.FullName)" -ForegroundColor DarkYellow
            }
        }
    }
}

function Invoke-SyncSkills {
    param([array]$TargetDirs)

    $skills = @(Get-RepoSkills)
    $allOk = $true

    if ($skills.Count -eq 0) {
        Write-Host "[INFO] No hay carpetas de skills propias en $SourceSkills todavia." -ForegroundColor Yellow
        Write-Host "       Crea carpetas como skills\mi-skill\SKILL.md y vuelve a ejecutar." -ForegroundColor Gray
    }

    foreach ($entry in $TargetDirs) {
        $destDir = $entry.Dir
        Write-Host "`n--- $($entry.Label): $destDir ---" -ForegroundColor Cyan

        if (-not (Ensure-RealDirectory -DirPath $destDir)) {
            $allOk = $false
            continue
        }

        if ($Prune) {
            Invoke-PruneInDirectory -TargetSkillsDir $destDir
        }

        foreach ($skill in $skills) {
            $linkPath = Join-Path $destDir $skill.Name
            $ok = New-SkillLink -LinkPath $linkPath -TargetPath $skill.FullName
            if (-not $ok) { $allOk = $false }
        }
    }

    return $allOk
}

function Show-Status {
    param(
        [string]$BaseProjectPath = "",
        [string[]]$SelectedTools = @()
    )
    $skills = @(Get-RepoSkills)
    $scope = if ([string]::IsNullOrWhiteSpace($BaseProjectPath)) { "global" } else { "project" }
    $targets = @(Get-TargetSkillDirectories -Scope $scope -BaseProjectPath $BaseProjectPath -WithTools $false -SelectedTools $SelectedTools -IncludeMissingForUninstall:($SelectedTools.Count -eq 0))

    Write-Host "`n=== Estado de enlaces por skill hacia $SourceSkills ===" -ForegroundColor Cyan
    Write-Host ("Skills propias en el repo: {0}" -f $skills.Count)

    foreach ($entry in $targets) {
        $destDir = $entry.Dir
        Write-Host "`n[$($entry.Label)] $destDir" -ForegroundColor White

        $dirExists = $false
        try {
            $dirExists = Test-Path -LiteralPath $destDir -ErrorAction Stop
        } catch {
            Write-Host "  [SIN ACCESO] No se pudo inspeccionar esta ruta." -ForegroundColor Red
            continue
        }

        if (-not $dirExists) {
            if ($entry.Id -ne "agents" -and (-not (Test-PathSafe -Path $entry.BaseDir))) {
                Write-Host ("  [NO DETECTADA] No existe la carpeta base ({0})." -f $entry.BaseDir) -ForegroundColor DarkGray
            } else {
                Write-Host "  [NO EXISTE] Carpeta aun no creada." -ForegroundColor DarkGray
            }
            continue
        }

        if (Test-IsReparsePoint -Path $destDir) {
            $t = Get-LinkTargetNormalized -Path $destDir
            Write-Host "  [WARN] La carpeta completa es un enlace (-> $t), no una carpeta combinada." -ForegroundColor Yellow
            continue
        }

        $existingItems = @(Get-ChildItem -LiteralPath $destDir -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith(".") })
        $externalCount = 0
        foreach ($item in $existingItems) {
            $isOurs = $false
            if (Test-IsReparsePoint -Path $item.FullName) {
                $t = Get-LinkTargetNormalized -Path $item.FullName
                if (Test-TargetBelongsToRepo -NormalizedTarget $t) { $isOurs = $true }
            }
            if (-not $isOurs) { $externalCount++ }
        }
        Write-Host ("  Skills de otros origenes preservadas: {0}" -f $externalCount) -ForegroundColor Gray

        foreach ($skill in $skills) {
            $linkPath = Join-Path $destDir $skill.Name
            $normExpected = Normalize-PathValue $skill.FullName
            if (-not (Test-PathExistsRaw -Path $linkPath)) {
                Write-Host ("  [FALTA]     {0}" -f $skill.Name) -ForegroundColor DarkGray
                continue
            }
            if (Test-IsReparsePoint -Path $linkPath) {
                $item = Get-Item -LiteralPath $linkPath -Force
                $currentTarget = Get-LinkTargetNormalized -Path $linkPath
                $kind = if ($item.PSObject.Properties['LinkType'] -and $item.LinkType) { $item.LinkType } else { "Link" }
                if ($currentTarget -eq $normExpected) {
                    Write-Host ("  [ENLAZADA]  {0} ({1})" -f $skill.Name, $kind) -ForegroundColor Green
                } else {
                    Write-Host ("  [OTRO DEST] {0} -> {1}" -f $skill.Name, $currentTarget) -ForegroundColor Yellow
                }
            } else {
                Write-Host ("  [DIR REAL]  {0} (skill local existente, no sobreescrita)" -f $skill.Name) -ForegroundColor Yellow
            }
        }
    }
    Write-Host ""
}

function Invoke-Uninstall {
    param(
        [string]$BaseProjectPath = "",
        [bool]$WithTools = $true,
        [string[]]$SelectedTools = @()
    )

    $scope = if ([string]::IsNullOrWhiteSpace($BaseProjectPath)) { "global" } else { "project" }
    $targets = @(Get-TargetSkillDirectories -Scope $scope -BaseProjectPath $BaseProjectPath -WithTools $WithTools -SelectedTools $SelectedTools -IncludeMissingForUninstall:($WithTools -and $SelectedTools.Count -eq 0))

    foreach ($entry in $targets) {
        $destDir = $entry.Dir
        $dirExists = $false
        try {
            $dirExists = Test-Path -LiteralPath $destDir -ErrorAction Stop
        } catch {
            Write-Host "[SIN ACCESO] No se pudo leer $destDir" -ForegroundColor Red
            continue
        }
        if (-not $dirExists) { continue }
        if (Test-IsReparsePoint -Path $destDir) {
            $t = Get-LinkTargetNormalized -Path $destDir
            if (Test-TargetBelongsToRepo -NormalizedTarget $t) {
                Remove-ReparsePointSafely -LinkPath $destDir
                if (-not $DryRun) { Write-Host "[ELIMINADO] Enlace completo removido: $destDir" -ForegroundColor Green }
            }
            continue
        }

        $items = Get-ChildItem -LiteralPath $destDir -Force -ErrorAction SilentlyContinue
        foreach ($item in $items) {
            if (-not (Test-IsReparsePoint -Path $item.FullName)) { continue }
            $currentTarget = Get-LinkTargetNormalized -Path $item.FullName
            if (Test-TargetBelongsToRepo -NormalizedTarget $currentTarget) {
                Remove-ReparsePointSafely -LinkPath $item.FullName
                if (-not $DryRun) {
                    Write-Host "[ELIMINADO] Enlace de skill removido: $($item.FullName)" -ForegroundColor Green
                }
            }
        }
    }
}

function Start-InteractiveMenu {
    while ($true) {
        $skills = @(Get-RepoSkills)
        Write-Host ""
        Write-Host "==========================================================" -ForegroundColor Cyan
        Write-Host "  agent-skills | Enlaces por skill hacia .\.agents\skills " -ForegroundColor Cyan
        Write-Host "==========================================================" -ForegroundColor Cyan
        Write-Host ("Origen: {0} ({1} skill(s) propia(s))" -f $SourceSkills, $skills.Count)
        Write-Host ""
        Write-Host "  1) Enlazar mis skills globalmente ($HOME\.agents\skills)"
        Write-Host "  2) Enlazar global + herramientas detectadas"
        Write-Host "  3) Enlazar global + herramientas especificas (antigravity, claude, cursor, codex)"
        Write-Host "  4) Enlazar mis skills en un proyecto (<proyecto>\.agents\skills)"
        Write-Host "  5) Ver estado de enlaces y skills externas"
        Write-Host "  6) Desinstalar solo mis enlaces globales"
        Write-Host "  0) Salir"
        Write-Host ""
        $choice = Read-Host "Elige una opcion"

        switch ($choice) {
            "1" {
                $targets = @(Get-TargetSkillDirectories -Scope "global" -BaseProjectPath "" -WithTools $false)
                $null = Invoke-SyncSkills -TargetDirs $targets
            }
            "2" {
                $targets = @(Get-TargetSkillDirectories -Scope "global" -BaseProjectPath "" -WithTools $true)
                $null = Invoke-SyncSkills -TargetDirs $targets
            }
            "3" {
                $rawTools = Read-Host "Herramientas separadas por coma (antigravity,claude,cursor,codex,all)"
                try {
                    $chosen = @(Resolve-RequestedTools -ToolArgs @($rawTools))
                } catch {
                    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
                    continue
                }
                if ($chosen.Count -eq 0) {
                    Write-Host "[ERROR] Debes indicar al menos una herramienta." -ForegroundColor Red
                    continue
                }
                $targets = @(Get-TargetSkillDirectories -Scope "global" -BaseProjectPath "" -WithTools $false -SelectedTools $chosen)
                $null = Invoke-SyncSkills -TargetDirs $targets
            }
            "4" {
                $proj = Read-Host "Ingresa la ruta del proyecto (ej. C:\Repo\mi-proyecto)"
                if ([string]::IsNullOrWhiteSpace($proj) -or -not (Test-Path -LiteralPath $proj)) {
                    Write-Host "[ERROR] Ruta invalida o inexistente: $proj" -ForegroundColor Red
                    continue
                }
                $askTools = Read-Host "¿Enlazar tambien en herramientas detectadas (.claude/.cursor/.codex) del proyecto? (s/N)"
                $withTools = ($askTools -match '^[sSyY]')
                $targets = @(Get-TargetSkillDirectories -Scope "project" -BaseProjectPath $proj -WithTools $withTools)
                $null = Invoke-SyncSkills -TargetDirs $targets
            }
            "5" {
                $proj = Read-Host "Ruta de proyecto a revisar (Enter para revisar global)"
                Show-Status -BaseProjectPath $proj
            }
            "6" {
                Invoke-Uninstall -WithTools $true
            }
            "0" { return }
            default { Write-Host "Opcion invalida." -ForegroundColor Yellow }
        }
    }
}

if ($Help) {
    Show-Help
    exit 0
}

if (-not (Test-Path -LiteralPath $SourceSkills)) {
    Write-Host "[ERROR] No se encontro $SourceSkills" -ForegroundColor Red
    exit 1
}

$ResolvedTools = @()
if ($Tools.Count -gt 0) {
    try {
        $ResolvedTools = @(Resolve-RequestedTools -ToolArgs $Tools)
    } catch {
        Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

switch ($Mode) {
    "menu" {
        Start-InteractiveMenu
    }
    "global" {
        $targets = @(Get-TargetSkillDirectories -Scope "global" -BaseProjectPath "" -WithTools $IncludeTools.IsPresent -SelectedTools $ResolvedTools)
        $ok = Invoke-SyncSkills -TargetDirs $targets
        if (-not $ok) { exit 1 }
    }
    "project" {
        if ([string]::IsNullOrWhiteSpace($ProjectPath)) {
            $ProjectPath = (Get-Location).Path
        }
        if (-not (Test-Path -LiteralPath $ProjectPath)) {
            Write-Host "[ERROR] El directorio del proyecto no existe: $ProjectPath" -ForegroundColor Red
            exit 1
        }
        $targets = @(Get-TargetSkillDirectories -Scope "project" -BaseProjectPath $ProjectPath -WithTools $IncludeTools.IsPresent -SelectedTools $ResolvedTools)
        $ok = Invoke-SyncSkills -TargetDirs $targets
        if (-not $ok) { exit 1 }
    }
    "status" {
        Show-Status -BaseProjectPath $ProjectPath -SelectedTools $ResolvedTools
    }
    "uninstall" {
        Invoke-Uninstall -BaseProjectPath $ProjectPath -WithTools ($IncludeTools.IsPresent -or [string]::IsNullOrWhiteSpace($ProjectPath) -or $ResolvedTools.Count -gt 0) -SelectedTools $ResolvedTools
    }
}
