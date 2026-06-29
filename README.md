# Fix PowerShell UTF-8

A Codex skill for diagnosing and fixing Windows PowerShell 5.1 UTF-8 mojibake, especially when UTF-8 files are displayed as text like `鈥?`, `鈫?`, or corrupted Chinese characters.

The skill includes a PowerShell script that:

- previews changes before writing;
- backs up an existing PowerShell profile byte-for-byte;
- preserves common profile encodings, including UTF-8, UTF-16LE, UTF-16BE, and the current Windows ANSI code page;
- adds an idempotent UTF-8 defaults block;
- strictly validates the result in a fresh Windows PowerShell process;
- supports rollback from the latest or a specific backup.

## Install

With the Skills CLI:

```powershell
npx skills add 247547131aka-hue/fix-powershell-utf8@fix-powershell-utf8
```

Or install from a GitHub checkout with the Codex skill installer:

```powershell
python "%USERPROFILE%\.codex\skills\.system\skill-installer\scripts\install-skill-from-github.py" --repo 247547131aka-hue/fix-powershell-utf8 --path fix-powershell-utf8
```

## Use

Invoke the skill in Codex:

```text
Use $fix-powershell-utf8 to diagnose and permanently fix Windows PowerShell UTF-8 display issues.
```

Preview the bundled script:

```powershell
powershell.exe -NoProfile -File ".\fix-powershell-utf8\scripts\Configure-PowerShellUtf8.ps1"
```

Apply the profile fix:

```powershell
powershell.exe -NoProfile -File ".\fix-powershell-utf8\scripts\Configure-PowerShellUtf8.ps1" -Apply
```

Roll back:

```powershell
powershell.exe -NoProfile -File ".\fix-powershell-utf8\scripts\Configure-PowerShellUtf8.ps1" -Rollback
```

## Safety Notes

The script changes only the current user's Windows PowerShell profile by default. It does not edit arbitrary files, and it backs up existing profile content before writing. Execution policy is not changed unless `-AllowExecutionPolicyChange` is explicitly supplied.

## License

MIT
