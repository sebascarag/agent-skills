<#
.SYNOPSIS
    Crea enlaces simbolicos (o junctions en Windows sin privilegios) hacia .\.agents de este repositorio.

.DESCRIPTION
    Permite enlazar el directorio .\.agents (y .\agents\skills) del repositorio hacia:
      - Rutas globales del usuario ($HOME\.agents y carpetas de herramientas como Antigravity, Claude, Cursor, Codex)
      - Un proyecto especifico (<proyecto>\.agents)

.EXAMPLE
    .\install.ps1
    Abre el menu interactivo.

.EXAMPLE
    .\install.ps1 -Mode global -IncludeTools
    Crea el enlace global $HOME\.agents y los enlaces de skills para Antigravity, Claude, Cursor y Codex.

.EXAMPLE
    .\install.ps1 -Mode project -ProjectPath "C:\Proyectos\mi-app"
    Crea C:\Proyectos\mi-app\.agents apuntando al .\.agents de este repositorio.
#>
[CmdletBinding()]
param(
    [ValidateSet("menu", "global", "project", "status", "uninstall")]
    [string]$Mode = "menu",

    [string]$ProjectPath = "",

    [switch]$IncludeTools,

    [ValidateSet("auto", "symlink", "junction")]
    [string]$LinkType = "auto",

    [switch]$Force,

    [switch]$DryRun,

    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = $PSScriptRoot
$SourceAgents = Join-Path $RepoRoot ".agents"
$SourceSkills = Join-Path $SourceAgents "skills"

function Show-Help {
    Write-Host @'
Uso:
  .\install.bat [opciones]
  .\install.ps1 [opciones]

Modos (-Mode):
  menu       Menu interactivo (por defecto)
  global     Enlaza $HOME\.agents -> .\.agents del repo
  project    Enlaza <ProjectPath>\.agents -> .\.agents del repo
  status     Muestra el estado actual de los enlaces
  uninstall  Elimina los enlaces que apuntan a este repositorio

Opciones:
  -ProjectPath <ruta>   Ruta del proyecto destino (para -Mode project/status/uninstall)
  -IncludeTools         Incluye enlaces de skills para herramientas (.gemini/antigravity, .claude, .cursor, .codex)
  -LinkType <tipo>      auto (defecto: symlink con fallback a junction) | symlink | junction
  -Force                Respalda directorios existentes (.backup.FECHA) y reemplaza enlaces previos
  -DryRun               Muestra las acciones sin realizar cambios
  -Help                 Muestra esta ayuda

Ejemplos:
  .\install.bat -Mode global
  .\install.bat -Mode global -IncludeTools -Force
  .\install.bat -Mode project -ProjectPath "C:\mi-proyecto"
  .\install.bat -Mode status
  .\install.bat -Mode uninstall -IncludeTools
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

function Test-IsReparsePoint {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force
    return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Get-LinkTargetNormalized {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return "" }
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

function Remove-ReparsePointSafely {
    param([string]$LinkPath)
    if ($DryRun) {
        Write-Host "[DRY-RUN] Eliminaria enlace: $LinkPath" -ForegroundColor Cyan
        return
    }
    # Usar Directory.Delete(path, false) evita seguir el enlace y tocar el directorio destino.
    [System.IO.Directory]::Delete($LinkPath, $false)
}

function Ensure-ParentDirectory {
    param([string]$Path)
    $parent = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent)) {
        if ($DryRun) {
            Write-Host "[DRY-RUN] Crearia directorio padre: $parent" -ForegroundColor Cyan
        } else {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
    }
}

function New-DirectoryLink {
    param(
        [string]$LinkPath,
        [string]$TargetPath
    )

    $normLink = Normalize-PathValue $LinkPath
    $normTarget = Normalize-PathValue $TargetPath

    if ($normLink -eq $normTarget) {
        Write-Host "[ERROR] No se puede enlazar una ruta sobre si misma: $LinkPath" -ForegroundColor Red
        return $false
    }

    if (-not (Test-Path -LiteralPath $TargetPath)) {
        Write-Host "[ERROR] No existe el directorio origen: $TargetPath" -ForegroundColor Red
        return $false
    }

    if (Test-Path -LiteralPath $LinkPath) {
        if (Test-IsReparsePoint -Path $LinkPath) {
            $currentTarget = Get-LinkTargetNormalized -Path $LinkPath
            if ($currentTarget -eq $normTarget) {
                Write-Host "[OK] Ya enlazado: $LinkPath -> $TargetPath" -ForegroundColor Green
                return $true
            }
            if (-not $Force) {
                Write-Host "[WARN] Ya existe un enlace distinto en $LinkPath (apunta a '$currentTarget'). Usa -Force para reemplazar." -ForegroundColor Yellow
                return $false
            }
            Remove-ReparsePointSafely -LinkPath $LinkPath
        } else {
            if (-not $Force) {
                Write-Host "[WARN] Ya existe un directorio o archivo real en $LinkPath. Usa -Force para respaldarlo y crear el enlace." -ForegroundColor Yellow
                return $false
            }
            $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
            $backupPath = "$LinkPath.backup.$stamp"
            if ($DryRun) {
                Write-Host "[DRY-RUN] Respaldaria $LinkPath -> $backupPath" -ForegroundColor Cyan
            } else {
                Move-Item -LiteralPath $LinkPath -Destination $backupPath -Force
                Write-Host "[BACKUP] Movido existente a: $backupPath" -ForegroundColor DarkYellow
            }
        }
    }

    Ensure-ParentDirectory -Path $LinkPath

    if ($DryRun) {
        Write-Host "[DRY-RUN] Crearia enlace ($LinkType): $LinkPath -> $TargetPath" -ForegroundColor Cyan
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

function Get-GlobalMappings {
    param([bool]$WithTools)
    $mappings = @(
        @{ Link = (Join-Path $HOME ".agents"); Target = $SourceAgents; Label = "Global .agents" }
    )
    if ($WithTools) {
        $mappings += @(
            @{ Link = (Join-Path $HOME ".gemini\antigravity\skills"); Target = $SourceSkills; Label = "Antigravity skills" },
            @{ Link = (Join-Path $HOME ".claude\skills"); Target = $SourceSkills; Label = "Claude Code skills" },
            @{ Link = (Join-Path $HOME ".cursor\skills"); Target = $SourceSkills; Label = "Cursor skills" },
            @{ Link = (Join-Path $HOME ".codex\skills"); Target = $SourceSkills; Label = "Codex skills" }
        )
    }
    return $mappings
}

function Get-ProjectMappings {
    param(
        [string]$BaseProjectPath,
        [bool]$WithTools
    )
    $resolvedProject = [System.IO.Path]::GetFullPath($BaseProjectPath)
    $mappings = @(
        @{ Link = (Join-Path $resolvedProject ".agents"); Target = $SourceAgents; Label = "Proyecto .agents" }
    )
    if ($WithTools) {
        $mappings += @(
            @{ Link = (Join-Path $resolvedProject ".claude\skills"); Target = $SourceSkills; Label = "Proyecto Claude skills" },
            @{ Link = (Join-Path $resolvedProject ".cursor\skills"); Target = $SourceSkills; Label = "Proyecto Cursor skills" },
            @{ Link = (Join-Path $resolvedProject ".codex\skills"); Target = $SourceSkills; Label = "Proyecto Codex skills" }
        )
    }
    return $mappings
}

function Invoke-LinkBatch {
    param([array]$Mappings)
    $allOk = $true
    foreach ($entry in $Mappings) {
        $ok = New-DirectoryLink -LinkPath $entry.Link -TargetPath $entry.Target
        if (-not $ok) { $allOk = $false }
    }
    return $allOk
}

function Show-Status {
    param([string]$BaseProjectPath = "")
    Write-Host "`n=== Estado de enlaces hacia $SourceAgents ===" -ForegroundColor Cyan
    $entries = @()
    if ([string]::IsNullOrWhiteSpace($BaseProjectPath)) {
        $entries += Get-GlobalMappings -WithTools $true
    } else {
        $entries += Get-ProjectMappings -BaseProjectPath $BaseProjectPath -WithTools $true
    }

    foreach ($entry in $entries) {
        $link = $entry.Link
        $normExpected = Normalize-PathValue $entry.Target
        $exists = $false
        try {
            $exists = Test-Path -LiteralPath $link -ErrorAction Stop
        } catch {
            Write-Host ("  [SIN ACCESO]  {0} ({1})" -f $link, $entry.Label) -ForegroundColor Red
            continue
        }
        if (-not $exists) {
            Write-Host ("  [NO EXISTE]   {0} ({1})" -f $link, $entry.Label) -ForegroundColor DarkGray
            continue
        }
        if (Test-IsReparsePoint -Path $link) {
            $item = Get-Item -LiteralPath $link -Force
            $currentTarget = Get-LinkTargetNormalized -Path $link
            $kind = if ($item.PSObject.Properties['LinkType'] -and $item.LinkType) { $item.LinkType } else { "Link" }
            if ($currentTarget -eq $normExpected) {
                Write-Host ("  [ENLAZADO]    {0} -> {1} ({2})" -f $link, $entry.Target, $kind) -ForegroundColor Green
            } else {
                Write-Host ("  [OTRO DEST]   {0} -> {1} ({2})" -f $link, $currentTarget, $kind) -ForegroundColor Yellow
            }
        } else {
            Write-Host ("  [DIR REAL]    {0} (no es enlace simbolico)" -f $link) -ForegroundColor Yellow
        }
    }
    Write-Host ""
}

function Invoke-Uninstall {
    param(
        [string]$BaseProjectPath = "",
        [bool]$WithTools = $true
    )
    $entries = @()
    if ([string]::IsNullOrWhiteSpace($BaseProjectPath)) {
        $entries += Get-GlobalMappings -WithTools $WithTools
    } else {
        $entries += Get-ProjectMappings -BaseProjectPath $BaseProjectPath -WithTools $WithTools
    }

    $normRepoAgents = Normalize-PathValue $SourceAgents
    $normRepoSkills = Normalize-PathValue $SourceSkills

    foreach ($entry in $entries) {
        $link = $entry.Link
        $exists = $false
        try {
            $exists = Test-Path -LiteralPath $link -ErrorAction Stop
        } catch {
            Write-Host "[SIN ACCESO] No se pudo leer $link" -ForegroundColor Red
            continue
        }
        if (-not $exists) { continue }
        if (-not (Test-IsReparsePoint -Path $link)) {
            Write-Host "[OMITIDO] $link es un directorio real, no se elimina." -ForegroundColor DarkGray
            continue
        }
        $currentTarget = Get-LinkTargetNormalized -Path $link
        if ($currentTarget -eq $normRepoAgents -or $currentTarget -eq $normRepoSkills) {
            Remove-ReparsePointSafely -LinkPath $link
            if (-not $DryRun) {
                Write-Host "[ELIMINADO] Enlace removido: $link" -ForegroundColor Green
            }
        } else {
            Write-Host "[OMITIDO] $link apunta a otro destino ($currentTarget)." -ForegroundColor Yellow
        }
    }
}

function Start-InteractiveMenu {
    while ($true) {
        Write-Host ""
        Write-Host "=============================================" -ForegroundColor Cyan
        Write-Host "  agent-skills | Gestor de enlaces (.agents) " -ForegroundColor Cyan
        Write-Host "=============================================" -ForegroundColor Cyan
        Write-Host "Origen del repo: $SourceAgents"
        Write-Host ""
        Write-Host "  1) Enlace global ($HOME\.agents -> repo)"
        Write-Host "  2) Enlace global + herramientas (Antigravity, Claude, Cursor, Codex)"
        Write-Host "  3) Enlace en un proyecto (<proyecto>\.agents -> repo)"
        Write-Host "  4) Ver estado de enlaces"
        Write-Host "  5) Desinstalar enlaces globales"
        Write-Host "  0) Salir"
        Write-Host ""
        $choice = Read-Host "Elige una opcion"

        switch ($choice) {
            "1" {
                $null = Invoke-LinkBatch -Mappings (Get-GlobalMappings -WithTools $false)
            }
            "2" {
                $null = Invoke-LinkBatch -Mappings (Get-GlobalMappings -WithTools $true)
            }
            "3" {
                $proj = Read-Host "Ingresa la ruta del proyecto (ej. C:\Repo\mi-proyecto)"
                if ([string]::IsNullOrWhiteSpace($proj)) {
                    Write-Host "[ERROR] Ruta vacia." -ForegroundColor Red
                    continue
                }
                if (-not (Test-Path -LiteralPath $proj)) {
                    Write-Host "[ERROR] La ruta no existe: $proj" -ForegroundColor Red
                    continue
                }
                $askTools = Read-Host "¿Enlazar tambien .claude/.cursor/.codex dentro del proyecto? (s/N)"
                $withTools = ($askTools -match '^[sSyY]')
                $null = Invoke-LinkBatch -Mappings (Get-ProjectMappings -BaseProjectPath $proj -WithTools $withTools)
            }
            "4" {
                $proj = Read-Host "Ruta de proyecto a revisar (Enter para omitir)"
                Show-Status -BaseProjectPath $proj
            }
            "5" {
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

if (-not (Test-Path -LiteralPath $SourceAgents)) {
    Write-Host "[ERROR] No se encontro $SourceAgents" -ForegroundColor Red
    exit 1
}

switch ($Mode) {
    "menu" {
        Start-InteractiveMenu
    }
    "global" {
        $ok = Invoke-LinkBatch -Mappings (Get-GlobalMappings -WithTools $IncludeTools.IsPresent)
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
        $ok = Invoke-LinkBatch -Mappings (Get-ProjectMappings -BaseProjectPath $ProjectPath -WithTools $IncludeTools.IsPresent)
        if (-not $ok) { exit 1 }
    }
    "status" {
        Show-Status -BaseProjectPath $ProjectPath
    }
    "uninstall" {
        Invoke-Uninstall -BaseProjectPath $ProjectPath -WithTools ($IncludeTools.IsPresent -or [string]::IsNullOrWhiteSpace($ProjectPath))
    }
}
