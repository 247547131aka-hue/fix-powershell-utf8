param(
    [switch]$Apply,
    [switch]$Rollback,
    [switch]$AllowExecutionPolicyChange,
    [ValidateSet("AllSigned", "Bypass", "RemoteSigned", "Restricted", "Undefined", "Unrestricted")]
    [string]$ExecutionPolicy = "RemoteSigned",
    [string]$ProfilePath = "",
    [string]$BackupPath = ""
)

$ErrorActionPreference = "Stop"

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw "This script is intended for Windows PowerShell on Windows."
}

if ($Apply -and $Rollback) {
    throw "Use either -Apply or -Rollback, not both."
}

$startMarker = "# >>> codex utf8 defaults >>>"
$endMarker = "# <<< codex utf8 defaults <<<"

$profileBlock = @"
$startMarker
# Prefer UTF-8 in Windows PowerShell consoles and common text cmdlets.
try {
    chcp.com 65001 > `$null
    `$utf8NoBom = New-Object System.Text.UTF8Encoding `$false
    [Console]::InputEncoding = `$utf8NoBom
    [Console]::OutputEncoding = `$utf8NoBom
    `$OutputEncoding = `$utf8NoBom

    `$PSDefaultParameterValues['Get-Content:Encoding'] = 'UTF8'
    `$PSDefaultParameterValues['Set-Content:Encoding'] = 'UTF8'
    `$PSDefaultParameterValues['Add-Content:Encoding'] = 'UTF8'
    `$PSDefaultParameterValues['Out-File:Encoding'] = 'UTF8'
    `$PSDefaultParameterValues['Import-Csv:Encoding'] = 'UTF8'
    `$PSDefaultParameterValues['Export-Csv:Encoding'] = 'UTF8'
    `$PSDefaultParameterValues['Select-String:Encoding'] = 'UTF8'
} catch {
    Write-Verbose "Failed to configure UTF-8 defaults: `$_"
}
$endMarker
"@

function Get-WindowsPowerShellProfilePath {
    $documents = [Environment]::GetFolderPath("MyDocuments")
    if ([string]::IsNullOrWhiteSpace($documents)) {
        throw "Cannot resolve the user's Documents folder."
    }

    Join-Path (Join-Path $documents "WindowsPowerShell") "Microsoft.PowerShell_profile.ps1"
}

function Get-WindowsPowerShellExe {
    $windowsDirectory = $env:WINDIR
    if ([string]::IsNullOrWhiteSpace($windowsDirectory)) {
        $windowsDirectory = $env:SystemRoot
    }

    if (-not [string]::IsNullOrWhiteSpace($windowsDirectory)) {
        $candidate = Join-Path $windowsDirectory "System32\WindowsPowerShell\v1.0\powershell.exe"
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }

    return "powershell.exe"
}

function Get-ProfileContent {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return [pscustomobject]@{
            Text = ""
            Encoding = New-Object System.Text.UTF8Encoding $false
            EncodingName = "UTF8NoBom"
            Exists = $false
        }
    }

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -eq 0) {
        return [pscustomobject]@{
            Text = ""
            Encoding = New-Object System.Text.UTF8Encoding $false
            EncodingName = "UTF8NoBom"
            Exists = $true
        }
    }

    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $encoding = New-Object System.Text.UTF8Encoding $true
        $text = $encoding.GetString($bytes)
        return [pscustomobject]@{
            Text = $text.TrimStart([char]0xFEFF)
            Encoding = $encoding
            EncodingName = "UTF8Bom"
            Exists = $true
        }
    }

    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $encoding = [System.Text.Encoding]::Unicode
        $text = $encoding.GetString($bytes)
        return [pscustomobject]@{
            Text = $text.TrimStart([char]0xFEFF)
            Encoding = $encoding
            EncodingName = "UTF16LE"
            Exists = $true
        }
    }

    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $encoding = [System.Text.Encoding]::BigEndianUnicode
        $text = $encoding.GetString($bytes)
        return [pscustomobject]@{
            Text = $text.TrimStart([char]0xFEFF)
            Encoding = $encoding
            EncodingName = "UTF16BE"
            Exists = $true
        }
    }

    $utf8Strict = New-Object System.Text.UTF8Encoding $false, $true
    try {
        $text = $utf8Strict.GetString($bytes)
        return [pscustomobject]@{
            Text = $text
            Encoding = New-Object System.Text.UTF8Encoding $false
            EncodingName = "UTF8NoBom"
            Exists = $true
        }
    } catch {
        $encoding = [System.Text.Encoding]::Default
        return [pscustomobject]@{
            Text = $encoding.GetString($bytes)
            Encoding = $encoding
            EncodingName = "DefaultAnsiCodePage$($encoding.CodePage)"
            Exists = $true
        }
    }
}

function Save-Text {
    param(
        [string]$Path,
        [string]$Text,
        [System.Text.Encoding]$Encoding
    )

    $directory = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    [System.IO.File]::WriteAllText($Path, $Text, $Encoding)
}

function New-ProfileBackup {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return ""
    }

    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $candidate = "$Path.bak-$timestamp"
    $counter = 1
    while (Test-Path -LiteralPath $candidate) {
        $candidate = "$Path.bak-$timestamp-$counter"
        $counter++
    }

    Copy-Item -LiteralPath $Path -Destination $candidate
    return $candidate
}

function Get-LatestProfileBackup {
    param([string]$Path)

    $directory = Split-Path -Parent $Path
    $leaf = Split-Path -Leaf $Path
    if (-not (Test-Path -LiteralPath $directory)) {
        return $null
    }

    Get-ChildItem -LiteralPath $directory -Filter "$leaf.bak-*" -File |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1
}

function Set-ProfileBlock {
    param([string]$Path)

    $profile = Get-ProfileContent -Path $Path
    $backup = New-ProfileBackup -Path $Path
    $pattern = "(?s)" + [regex]::Escape($startMarker) + ".*?" + [regex]::Escape($endMarker)

    if ($profile.Text -match $pattern) {
        $newContent = [regex]::Replace(
            $profile.Text,
            $pattern,
            [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $profileBlock }
        )
    } else {
        $newContent = $profile.Text
        if ($newContent.Length -gt 0 -and -not $newContent.EndsWith("`n")) {
            $newContent += "`r`n"
        }
        if ($newContent.Length -gt 0) {
            $newContent += "`r`n"
        }
        $newContent += $profileBlock + "`r`n"
    }

    Save-Text -Path $Path -Text $newContent -Encoding $profile.Encoding

    [pscustomobject]@{
        ProfilePath = $Path
        BackupPath = $backup
        EncodingName = $profile.EncodingName
    }
}

function Remove-ProfileBlock {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return $false
    }

    $profile = Get-ProfileContent -Path $Path
    $pattern = "(?s)" + [regex]::Escape($startMarker) + ".*?" + [regex]::Escape($endMarker)
    if ($profile.Text -notmatch $pattern) {
        return $false
    }

    $newContent = [regex]::Replace($profile.Text, $pattern, "").TrimEnd() + "`r`n"
    Save-Text -Path $Path -Text $newContent -Encoding $profile.Encoding
    return $true
}

function Restore-ProfileBackup {
    param(
        [string]$Path,
        [string]$RequestedBackupPath
    )

    $selectedBackup = $RequestedBackupPath
    if ([string]::IsNullOrWhiteSpace($selectedBackup)) {
        $latest = Get-LatestProfileBackup -Path $Path
        if ($null -ne $latest) {
            $selectedBackup = $latest.FullName
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($selectedBackup)) {
        if (-not (Test-Path -LiteralPath $selectedBackup)) {
            throw "Backup file not found: $selectedBackup"
        }

        $directory = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $directory)) {
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
        }

        Copy-Item -LiteralPath $selectedBackup -Destination $Path -Force
        Write-Output "RollbackMode=RestoredBackup"
        Write-Output "RestoredBackup=$selectedBackup"
        return
    }

    if (Remove-ProfileBlock -Path $Path) {
        Write-Output "RollbackMode=RemovedManagedBlock"
    } else {
        Write-Output "RollbackMode=NoBackupOrManagedBlockFound"
    }
}

function Invoke-Validation {
    param(
        [string]$Name,
        [string]$Path,
        [switch]$DotSourceProfile
    )

    $verifyBody = @'
Write-Output ("OUTPUT=" + $OutputEncoding.WebName)
Write-Output ("CONSOLE=" + [Console]::OutputEncoding.WebName)
Write-Output ("GETCONTENT=" + $PSDefaultParameterValues['Get-Content:Encoding'])
Write-Output ("SELECTSTRING=" + $PSDefaultParameterValues['Select-String:Encoding'])
Write-Output ("POLICY=" + (Get-ExecutionPolicy -Scope CurrentUser))
'@

    if ($DotSourceProfile) {
        $escapedPath = $Path.Replace("'", "''")
        $verifyBody = ". '$escapedPath'`r`n" + $verifyBody
    }

    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($verifyBody))
    $powerShellExe = Get-WindowsPowerShellExe

    if ($DotSourceProfile) {
        $arguments = "-NoLogo -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded"
    } else {
        $arguments = "-NoLogo -EncodedCommand $encoded"
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $powerShellExe
    $startInfo.Arguments = $arguments
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true

    $process = [System.Diagnostics.Process]::Start($startInfo)
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    Write-Output "${Name}.Output:"
    Write-Output $stdout.TrimEnd()
    if (-not [string]::IsNullOrWhiteSpace($stderr)) {
        Write-Output "${Name}.Error:"
        Write-Output $stderr.TrimEnd()
    }

    $values = @{}
    foreach ($line in ($stdout -split "`r?`n")) {
        $key, $value = $line -split "=", 2
        if (-not [string]::IsNullOrWhiteSpace($key) -and $line.Contains("=")) {
            $values[$key] = $value
        }
    }

    $expected = @{
        OUTPUT = "utf-8"
        CONSOLE = "utf-8"
        GETCONTENT = "UTF8"
        SELECTSTRING = "UTF8"
    }

    $failures = New-Object System.Collections.Generic.List[string]
    if ($process.ExitCode -ne 0) {
        $failures.Add("exit code $($process.ExitCode)")
    }

    foreach ($key in $expected.Keys) {
        if (-not $values.ContainsKey($key)) {
            $failures.Add("missing $key")
        } elseif ($values[$key] -ne $expected[$key]) {
            $failures.Add("$key expected '$($expected[$key])' but got '$($values[$key])'")
        }
    }

    if ($failures.Count -gt 0) {
        Write-Output "$Name=Failed"
        throw "Validation failed for ${Name}: $($failures -join '; ')"
    }

    Write-Output "$Name=Passed"
}

if ([string]::IsNullOrWhiteSpace($ProfilePath)) {
    $ProfilePath = Get-WindowsPowerShellProfilePath
}

$defaultProfilePath = Get-WindowsPowerShellProfilePath
$resolvedProfilePath = [System.IO.Path]::GetFullPath($ProfilePath)
$resolvedDefaultProfilePath = [System.IO.Path]::GetFullPath($defaultProfilePath)

Write-Output "ProfilePath=$resolvedProfilePath"
Write-Output "ProfileExists=$([bool](Test-Path -LiteralPath $resolvedProfilePath))"
Write-Output "WindowsPowerShellProfilePath=$resolvedDefaultProfilePath"
Write-Output "CurrentUserPolicy=$(Get-ExecutionPolicy -Scope CurrentUser)"
Write-Output "EffectivePolicy=$(Get-ExecutionPolicy)"

if ($Rollback) {
    Restore-ProfileBackup -Path $resolvedProfilePath -RequestedBackupPath $BackupPath
    exit 0
}

if (-not $Apply) {
    Write-Output "Mode=Preview"
    Write-Output "Run with -Apply to update the profile."
    Write-Output "Run with -Rollback to restore the newest backup or remove the managed block."
    Write-Output "Execution policy is not changed unless -AllowExecutionPolicyChange is supplied with -Apply."
    exit 0
}

$result = Set-ProfileBlock -Path $resolvedProfilePath
Write-Output "UpdatedProfile=$($result.ProfilePath)"
Write-Output "DetectedProfileEncoding=$($result.EncodingName)"
if ([string]::IsNullOrWhiteSpace($result.BackupPath)) {
    Write-Output "BackupPath=<none-created-profile-did-not-exist>"
} else {
    Write-Output "BackupPath=$($result.BackupPath)"
}

if ($AllowExecutionPolicyChange) {
    Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy $ExecutionPolicy -Force
    Write-Output "UpdatedCurrentUserPolicy=$(Get-ExecutionPolicy -Scope CurrentUser)"
} else {
    Write-Output "SkippedExecutionPolicyChange=True"
}

Invoke-Validation -Name "ContentValidation" -Path $resolvedProfilePath -DotSourceProfile

if ($resolvedProfilePath -ieq $resolvedDefaultProfilePath) {
    Invoke-Validation -Name "StartupValidation" -Path $resolvedProfilePath
} else {
    Write-Output "StartupValidation=SkippedCustomProfilePath"
}
