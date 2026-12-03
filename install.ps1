<#
.SYNOPSIS
    Creates per-skill symbolic links (or junctions) into .\.agents\skills while preserving existing skills from other sources.

.DESCRIPTION
    Instead of replacing the entire .\.agents or .\.agents\skills directory, this script iterates over each
    skill stored under <repo>\skills\<skill-name> and creates an individual link inside:
      - Global: $HOME\.agents\skills\<skill-name> (and optionally .gemini\antigravity\skills, .claude\skills, .cursor\skills, .codex\skills)
      - Project: <project>\.agents\skills\<skill-name> (and optionally .claude\skills, .cursor\skills, .codex\skills inside the project)

    Any existing skills from other sources in the target directories remain untouched.

.EXAMPLE
    .\install.ps1
    Opens the interactive menu.

.EXAMPLE
    .\install.ps1 -Mode global -IncludeTools
    Links each skill into $HOME\.agents\skills and any detected tool directories.

.EXAMPLE
    .\install.ps1 -Mode project -ProjectPath "C:\Projects\my-app"
    Links each skill into C:\Projects\my-app\.agents\skills\<skill>.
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
Usage:
  .\install.ps1 [options]

Modes (-Mode):
  menu       Interactive menu (default)
  global     Links each skill into $HOME\.agents\skills\<skill>
  project    Links each skill into <ProjectPath>\.agents\skills\<skill>
  status     Shows link status for your skills and counts preserved external skills
  uninstall  Removes only links pointing to skills in this repository

Options:
  -ProjectPath <path>   Target project path (for -Mode project/status/uninstall)
  -IncludeTools         Detects existing tool folders (.gemini/antigravity, .claude, .cursor, .codex) and links into them
  -Tools <list>         Explicit list of tools (antigravity, claude, cursor, codex, or all); creates folders if missing
  -LinkType <type>      auto (default: symlink with junction fallback) | symlink | junction
  -Prune                Removes broken links at target that pointed to skills deleted from this repo
  -Force                Backs up an existing real skill folder (.backup.TIMESTAMP) and replaces previous links
  -DryRun               Prints planned actions without making changes
  -Help                 Shows this help message

Examples:
  .\install.ps1 -Mode global
  .\install.ps1 -Mode global -IncludeTools
  .\install.ps1 -Mode global -Tools antigravity,claude
  .\install.ps1 -Mode project -ProjectPath "C:\my-project" -Tools claude,cursor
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
        # Keep cleaned string if full path cannot be resolved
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
    # Detects broken symbolic links as well
    try {
        $null = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Test-PathSafe {
    param([string]$Path)
    try {
        return (Test-Path -LiteralPath $Path -ErrorAction Stop)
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
        Write-Host "[DRY-RUN] Would remove link: $LinkPath" -ForegroundColor Cyan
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
        Write-Host "[ERROR] Target directory matches repository source: $DirPath" -ForegroundColor Red
        return $false
    }

    if (Test-PathExistsRaw -Path $DirPath) {
        if (Test-IsReparsePoint -Path $DirPath) {
            $target = Get-LinkTargetNormalized -Path $DirPath
            Write-Host "[WARN] $DirPath is a whole-folder link (-> $target), not a real directory." -ForegroundColor Yellow
            Write-Host "       To preserve skills from other sources, it must be a real directory." -ForegroundColor Yellow
            return $false
        }
        return $true
    }

    if ($DryRun) {
        Write-Host "[DRY-RUN] Would create target directory: $DirPath" -ForegroundColor Cyan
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
        Write-Host "[ERROR] Cannot link a skill onto itself: $LinkPath" -ForegroundColor Red
        return $false
    }

    if (-not (Test-Path -LiteralPath $TargetPath)) {
        Write-Host "[ERROR] Source skill does not exist: $TargetPath" -ForegroundColor Red
        return $false
    }

    if (Test-PathExistsRaw -Path $LinkPath) {
        if (Test-IsReparsePoint -Path $LinkPath) {
            $currentTarget = Get-LinkTargetNormalized -Path $LinkPath
            if ($currentTarget -eq $normTarget) {
                Write-Host "[OK] Already linked: $LinkPath -> $TargetPath" -ForegroundColor Green
                return $true
            }
            if (-not $Force) {
                Write-Host "[WARN] A different link already exists at $LinkPath (points to '$currentTarget'). Use -Force to replace." -ForegroundColor Yellow
                return $false
            }
            Remove-ReparsePointSafely -LinkPath $LinkPath
        } else {
            if (-not $Force) {
                Write-Host "[WARN] A real directory with the same name already exists at $LinkPath. Preserved; use -Force to back up and link." -ForegroundColor Yellow
                return $false
            }
            $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
            $backupPath = "$LinkPath.backup.$stamp"
            if ($DryRun) {
                Write-Host "[DRY-RUN] Would back up existing $LinkPath -> $backupPath" -ForegroundColor Cyan
            } else {
                Move-Item -LiteralPath $LinkPath -Destination $backupPath -Force
                Write-Host "[BACKUP] Moved existing folder to: $backupPath" -ForegroundColor DarkYellow
            }
        }
    }

    if ($DryRun) {
        Write-Host "[DRY-RUN] Would link skill ($LinkType): $LinkPath -> $TargetPath" -ForegroundColor Cyan
        return $true
    }

    $created = $false
    if ($LinkType -eq "symlink" -or $LinkType -eq "auto") {
        try {
            New-Item -ItemType SymbolicLink -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
            Write-Host "[OK] SymbolicLink created: $LinkPath -> $TargetPath" -ForegroundColor Green
            $created = $true
        } catch {
            if ($LinkType -eq "symlink") {
                Write-Host "[ERROR] Failed to create SymbolicLink on Windows." -ForegroundColor Red
                Write-Host "        Enable 'Developer Mode' in Windows Settings or run PowerShell as Administrator." -ForegroundColor Yellow
                Write-Host "        Details: $($_.Exception.Message)" -ForegroundColor DarkGray
                return $false
            }
            Write-Host "[INFO] Insufficient permissions for SymbolicLink; falling back to Directory Junction (/J)..." -ForegroundColor Yellow
        }
    }

    if (-not $created) {
        try {
            New-Item -ItemType Junction -Path $LinkPath -Target $TargetPath -ErrorAction Stop | Out-Null
            Write-Host "[OK] Junction created: $LinkPath -> $TargetPath" -ForegroundColor Green
            $created = $true
        } catch {
            Write-Host "[ERROR] Failed to create Junction at ${LinkPath}: $($_.Exception.Message)" -ForegroundColor Red
            return $false
        }
    }

    return $true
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
                throw "Unknown tool '$name'. Valid options: antigravity, claude, cursor, codex, all"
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
        @{ Id = "claude"; BaseDir = (Join-Path $ResolvedProject ".claude"); Dir = (Join-Path $ResolvedProject ".claude\skills"); Label = "Project Claude skills" },
        @{ Id = "cursor"; BaseDir = (Join-Path $ResolvedProject ".cursor"); Dir = (Join-Path $ResolvedProject ".cursor\skills"); Label = "Project Cursor skills" },
        @{ Id = "codex";  BaseDir = (Join-Path $ResolvedProject ".codex");  Dir = (Join-Path $ResolvedProject ".codex\skills");  Label = "Project Codex skills" }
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
        $targets += @{ Id = "agents"; BaseDir = (Join-Path $resolvedProject ".agents"); Dir = (Join-Path $resolvedProject ".agents\skills"); Label = "Project .agents\skills" }
    }

    $catalog = @(Get-ToolCatalog -Scope $Scope -ResolvedProject $resolvedProject)

    if ($SelectedTools.Count -gt 0) {
        if ($Scope -eq "project" -and ($SelectedTools -contains "antigravity")) {
            Write-Host "[INFO] Antigravity already reads <project>\.agents\skills directly." -ForegroundColor Gray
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
                Write-Host ("[DETECTED] {0} ({1})" -f $tool.Id, $tool.BaseDir) -ForegroundColor DarkCyan
                $targets += $tool
                $detectedCount++
            }
        }
        if ($detectedCount -eq 0) {
            Write-Host "[INFO] No existing tool folders detected (.gemini/antigravity, .claude, .cursor, .codex)." -ForegroundColor Yellow
            Write-Host "       Use -Tools <list> (e.g. -Tools antigravity,claude) to create them explicitly." -ForegroundColor Gray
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
                Write-Host "[PRUNE] Removed broken link: $($item.FullName)" -ForegroundColor DarkYellow
            }
        }
    }
}

function Invoke-SyncSkills {
    param([array]$TargetDirs)

    $skills = @(Get-RepoSkills)
    $allOk = $true

    if ($skills.Count -eq 0) {
        Write-Host "[INFO] No skill folders found in $SourceSkills yet." -ForegroundColor Yellow
        Write-Host "       Create folders like skills\my-skill\SKILL.md and re-run." -ForegroundColor Gray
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

    Write-Host "`n=== Skill Link Status for $SourceSkills ===" -ForegroundColor Cyan
    Write-Host ("Skills in repository: {0}" -f $skills.Count)

    foreach ($entry in $targets) {
        $destDir = $entry.Dir
        Write-Host "`n[$($entry.Label)] $destDir" -ForegroundColor White

        $dirExists = $false
        try {
            $dirExists = Test-Path -LiteralPath $destDir -ErrorAction Stop
        } catch {
            Write-Host "  [NO ACCESS] Could not inspect this path." -ForegroundColor Red
            continue
        }

        if (-not $dirExists) {
            if ($entry.Id -ne "agents" -and (-not (Test-PathSafe -Path $entry.BaseDir))) {
                Write-Host ("  [NOT DETECTED] Base folder does not exist ({0})." -f $entry.BaseDir) -ForegroundColor DarkGray
            } else {
                Write-Host "  [NOT CREATED] Folder does not exist yet." -ForegroundColor DarkGray
            }
            continue
        }

        if (Test-IsReparsePoint -Path $destDir) {
            $t = Get-LinkTargetNormalized -Path $destDir
            Write-Host "  [WARN] Entire folder is a link (-> $t), not a merged directory." -ForegroundColor Yellow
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
        Write-Host ("  Preserved skills from other sources: {0}" -f $externalCount) -ForegroundColor Gray

        foreach ($skill in $skills) {
            $linkPath = Join-Path $destDir $skill.Name
            $normExpected = Normalize-PathValue $skill.FullName
            if (-not (Test-PathExistsRaw -Path $linkPath)) {
                Write-Host ("  [MISSING]   {0}" -f $skill.Name) -ForegroundColor DarkGray
                continue
            }
            if (Test-IsReparsePoint -Path $linkPath) {
                $item = Get-Item -LiteralPath $linkPath -Force
                $currentTarget = Get-LinkTargetNormalized -Path $linkPath
                $kind = if ($item.PSObject.Properties['LinkType'] -and $item.LinkType) { $item.LinkType } else { "Link" }
                if ($currentTarget -eq $normExpected) {
                    Write-Host ("  [LINKED]    {0} ({1})" -f $skill.Name, $kind) -ForegroundColor Green
                } else {
                    Write-Host ("  [OTHER TGT] {0} -> {1}" -f $skill.Name, $currentTarget) -ForegroundColor Yellow
                }
            } else {
                Write-Host ("  [REAL DIR]  {0} (existing local skill, preserved)" -f $skill.Name) -ForegroundColor Yellow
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
            Write-Host "[NO ACCESS] Could not read $destDir" -ForegroundColor Red
            continue
        }
        if (-not $dirExists) { continue }
        if (Test-IsReparsePoint -Path $destDir) {
            $t = Get-LinkTargetNormalized -Path $destDir
            if (Test-TargetBelongsToRepo -NormalizedTarget $t) {
                Remove-ReparsePointSafely -LinkPath $destDir
                if (-not $DryRun) { Write-Host "[REMOVED] Whole-folder link removed: $destDir" -ForegroundColor Green }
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
                    Write-Host "[REMOVED] Skill link removed: $($item.FullName)" -ForegroundColor Green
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
        Write-Host "  agent-skills | Per-skill links into .\.agents\skills    " -ForegroundColor Cyan
        Write-Host "==========================================================" -ForegroundColor Cyan
        Write-Host ("Source: {0} ({1} skill(s) in repo)" -f $SourceSkills, $skills.Count)
        Write-Host ""
        Write-Host "  1) Link skills globally ($HOME\.agents\skills)"
        Write-Host "  2) Link globally + detected tools"
        Write-Host "  3) Link globally + specific tools (antigravity, claude, cursor, codex)"
        Write-Host "  4) Link skills into a project (<project>\.agents\skills)"
        Write-Host "  5) Show link status and external skills"
        Write-Host "  6) Uninstall only repo links globally"
        Write-Host "  0) Exit"
        Write-Host ""
        $choice = Read-Host "Choose an option"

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
                $rawTools = Read-Host "Comma-separated tools (antigravity,claude,cursor,codex,all)"
                try {
                    $chosen = @(Resolve-RequestedTools -ToolArgs @($rawTools))
                } catch {
                    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
                    continue
                }
                if ($chosen.Count -eq 0) {
                    Write-Host "[ERROR] Please specify at least one tool." -ForegroundColor Red
                    continue
                }
                $targets = @(Get-TargetSkillDirectories -Scope "global" -BaseProjectPath "" -WithTools $false -SelectedTools $chosen)
                $null = Invoke-SyncSkills -TargetDirs $targets
            }
            "4" {
                $proj = Read-Host "Enter project path (e.g. C:\Repo\my-project)"
                if ([string]::IsNullOrWhiteSpace($proj) -or -not (Test-Path -LiteralPath $proj)) {
                    Write-Host "[ERROR] Invalid or missing path: $proj" -ForegroundColor Red
                    continue
                }
                $askTools = Read-Host "Also link into detected project tools (.claude/.cursor/.codex)? (y/N)"
                $withTools = ($askTools -match '^[yYsS]')
                $targets = @(Get-TargetSkillDirectories -Scope "project" -BaseProjectPath $proj -WithTools $withTools)
                $null = Invoke-SyncSkills -TargetDirs $targets
            }
            "5" {
                $proj = Read-Host "Project path to check (press Enter for global)"
                Show-Status -BaseProjectPath $proj
            }
            "6" {
                Invoke-Uninstall -WithTools $true
            }
            "0" { return }
            default { Write-Host "Invalid option." -ForegroundColor Yellow }
        }
    }
}

if ($Help) {
    Show-Help
    exit 0
}

if (-not (Test-Path -LiteralPath $SourceSkills)) {
    Write-Host "[ERROR] Source directory not found: $SourceSkills" -ForegroundColor Red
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
            Write-Host "[ERROR] Project directory does not exist: $ProjectPath" -ForegroundColor Red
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
