# Witty shell integration for PowerShell (pwsh 7+ and Windows PowerShell 5.1).
# Emits OSC 133 prompt/command marks, OSC 7 CWD reporting, and optional
# cursor-shape integration while preserving existing prompts (Starship,
# Oh-My-Posh, or custom user prompt functions).

if ($global:__WittyShellIntegrationLoaded) {
    return
}
$global:__WittyShellIntegrationLoaded = $true

$global:__WittyFirstPrompt = $true
$global:__WittyLastHistoryId = 0
$global:__WittyFeatures = @()
if ($env:GHOSTTY_SHELL_FEATURES) {
    $global:__WittyFeatures = $env:GHOSTTY_SHELL_FEATURES.Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() }
}

if (-not $global:__WittyOriginalPrompt) {
    $existingPrompt = Get-Command -Name prompt -CommandType Function -ErrorAction SilentlyContinue
    if ($existingPrompt) {
        $global:__WittyOriginalPrompt = $existingPrompt.ScriptBlock
    }
}

function global:__Witty-EmitOsc7 {
    $cwd = (Get-Location -PSProvider FileSystem -ErrorAction SilentlyContinue).ProviderPath
    if (-not $cwd) {
        return
    }
    $normalized = $cwd.Replace('\', '/')
    if (-not $normalized.StartsWith('/')) {
        $normalized = '/' + $normalized
    }
    $encoded = ($normalized.Split('/') | ForEach-Object { [System.Uri]::EscapeDataString($_) }) -join '/'
    $hostName = [System.Net.Dns]::GetHostName()
    $esc = [char]27
    $bel = [char]7
    [Console]::Write("${esc}]7;file://${hostName}${encoded}${bel}")
}

function global:prompt {
    $lastSuccess = $?
    $lastNativeExit = $global:LASTEXITCODE
    $esc = [char]27
    $bel = [char]7
    $out = ''

    if (-not $global:__WittyFirstPrompt) {
        $exitCode = 0
        if (-not $lastSuccess) {
            if ($null -ne $lastNativeExit -and $lastNativeExit -ne 0) {
                $exitCode = [int]$lastNativeExit
            } else {
                $exitCode = 1
            }
        }
        $out += "${esc}]133;D;${exitCode}${bel}"
    }
    $global:__WittyFirstPrompt = $false

    __Witty-EmitOsc7
    $out += "${esc}]133;A${bel}"

    if ($global:__WittyFeatures -contains 'cursor') {
        $out += "${esc}[5 q"
    }

    if ($global:__WittyOriginalPrompt) {
        $inner = & $global:__WittyOriginalPrompt
        if ($null -ne $inner) {
            $out += [string]$inner
        }
    } else {
        $out += "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) "
    }

    $out += "${esc}]133;B${bel}"
    return $out
}

if (Get-Module -ListAvailable -Name PSReadLine) {
    try {
        $enterHandler = Get-PSReadLineKeyHandler -Key Enter -ErrorAction SilentlyContinue
        if ($enterHandler) {
            Set-PSReadLineKeyHandler -Key Enter -ScriptBlock {
                param($key, $arg)
                $esc = [char]27
                $bel = [char]7
                [Console]::Write("${esc}]133;C${bel}")
                [Microsoft.PowerShell.PSConsoleReadLine]::AcceptLine($key, $arg)
            }
        }
    } catch {
        # Keep interactive startup resilient when PSReadLine is disabled.
    }
}
