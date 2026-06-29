---
name: fix-powershell-utf8
description: Diagnose and fix Windows PowerShell UTF-8 mojibake and persistent console encoding issues. Use when PowerShell displays UTF-8 files as garbled text such as "鈥?", when Get-Content or Select-String reads UTF-8 without BOM incorrectly, when Chinese or punctuation appears corrupted, or when the user wants a long-term PowerShell profile configuration for UTF-8 input, output, and text cmdlet defaults.
---

# Fix PowerShell UTF-8

## Overview

Use this skill to separate three issues that are often mixed together:

1. The file is UTF-8 but Windows PowerShell 5.1 read it as ANSI or the system code page.
2. PowerShell read the string correctly but the console output encoding cannot display it.
3. A persistent profile fix exists but the PowerShell execution policy prevents the profile from loading.

Prefer the bundled script because profile edits are easy to get subtly wrong. The script is preview-first, backs up existing profile files before writing, preserves common profile encodings, validates the result, and supports rollback.

## Quick Diagnosis

Check whether explicit UTF-8 reading fixes the text:

```powershell
Get-Content -LiteralPath <path> -Encoding UTF8 -Raw
```

If explicit `-Encoding UTF8` fixes text like `鈥?`, the file is probably fine and the default read encoding is the problem. If it remains corrupted after explicit UTF-8, the file may already have been mojibaked and saved incorrectly.

Check the current output and policy state:

```powershell
$OutputEncoding.WebName
[Console]::OutputEncoding.WebName
Get-ExecutionPolicy -List
```

## Persistent Fix

Preview first:

```powershell
powershell.exe -NoProfile -File "<skill-dir>\scripts\Configure-PowerShellUtf8.ps1"
```

Apply the profile update:

```powershell
powershell.exe -NoProfile -File "<skill-dir>\scripts\Configure-PowerShellUtf8.ps1" -Apply
```

If execution policy blocks the script itself, use a process-local fallback and explain that it only applies to that one command:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Configure-PowerShellUtf8.ps1" -Apply
```

The script targets the Windows PowerShell 5.1 current-user profile by default, even if launched from PowerShell 7. It writes this managed block:

- Run `chcp.com 65001`.
- Set `[Console]::InputEncoding`, `[Console]::OutputEncoding`, and `$OutputEncoding` to UTF-8 without BOM.
- Set `$PSDefaultParameterValues` for `Get-Content`, `Set-Content`, `Add-Content`, `Out-File`, `Import-Csv`, `Export-Csv`, and `Select-String` to `UTF8`.
- Use start and end markers so the block can be replaced idempotently.

## Backups

Before modifying an existing profile, the script copies the original file byte-for-byte next to it:

```text
Microsoft.PowerShell_profile.ps1.bak-YYYYMMDD-HHMMSS
```

Report the `BackupPath` to the user after applying. If no profile existed, no backup is created and the script reports `<none-created-profile-did-not-exist>`.

The script preserves these common encodings when rewriting an existing profile:

- UTF-8 with BOM
- UTF-8 without BOM
- UTF-16 little-endian with BOM
- UTF-16 big-endian with BOM
- The current Windows ANSI code page when the file is not valid UTF-8

## Execution Policy

If startup validation reports that the profile cannot be loaded because scripts are disabled, ask for explicit user approval before changing execution policy. Use the minimum useful scope:

```powershell
powershell.exe -NoProfile -File "<skill-dir>\scripts\Configure-PowerShellUtf8.ps1" -Apply -AllowExecutionPolicyChange
```

This sets:

```powershell
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force
```

Explain that `RemoteSigned` allows local scripts for the current user while downloaded scripts still require a trusted signature or unblocking. Avoid changing `LocalMachine`, `MachinePolicy`, or `UserPolicy` unless the user explicitly asks and understands the broader effect.

## Validation

After applying the fix, the script runs strict validation:

1. Dot-source the target profile in a fresh Windows PowerShell process and verify the managed block works.
2. If the target is the default Windows PowerShell profile, start a normal fresh Windows PowerShell process and verify the profile loads at startup.

The required values are:

```text
OUTPUT=utf-8
CONSOLE=utf-8
GETCONTENT=UTF8
SELECTSTRING=UTF8
```

If validation fails, treat the operation as incomplete. Report the failure and the backup path, then either fix the policy issue with explicit approval or roll back.

## Rollback

Restore the latest backup:

```powershell
powershell.exe -NoProfile -File "<skill-dir>\scripts\Configure-PowerShellUtf8.ps1" -Rollback
```

Restore a specific backup:

```powershell
powershell.exe -NoProfile -File "<skill-dir>\scripts\Configure-PowerShellUtf8.ps1" -Rollback -BackupPath "<backup-file>"
```

If there is no backup, `-Rollback` removes the managed block between:

```text
# >>> codex utf8 defaults >>>
# <<< codex utf8 defaults <<<
```

Manual rollback is also safe: copy the `.bak-YYYYMMDD-HHMMSS` file over the profile, or delete only the marked block.
