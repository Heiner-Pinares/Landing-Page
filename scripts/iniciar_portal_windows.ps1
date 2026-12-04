[CmdletBinding()]
param(
    [string]$ConfigPath = "$env:ProgramData\ClaroFacturacionLanding\portal-config.json"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $ConfigPath -PathType Leaf)) {
    throw "No existe la configuracion $ConfigPath. Ejecuta publicar_portal_windows.ps1."
}

$config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
$logDirectory = [string]$config.LogsPath
$runDirectory = [string]$config.RunPath
$stopFile = Join-Path $runDirectory 'stop-request.flag'
$pidFile = Join-Path $runDirectory 'waitress.pid'
$lockFile = Join-Path $runDirectory 'supervisor.lock'
$waitressScript = Join-Path ([string]$config.ProjectPath) 'deployment\waitress_server.py'

New-Item -ItemType Directory -Force -Path @(
    $logDirectory,
    $runDirectory,
    ([string]$config.StaticPath)
) | Out-Null

$executionStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$supervisorLog = Join-Path $logDirectory "portal-$executionStamp-$PID.log"

function Write-PortalLog {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (
        (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'),
        $Level,
        $Message
    )
    Add-Content -Path $supervisorLog -Value $line -Encoding UTF8
}

function Wait-Interruptible {
    param([int]$Seconds)
    for ($second = 0; $second -lt $Seconds; $second++) {
        if (Test-Path $stopFile) {
            return $false
        }
        Start-Sleep -Seconds 1
    }
    return $true
}

function Get-PortalProcess {
    $candidatePid = $null
    if (Test-Path $pidFile) {
        $pidText = (Get-Content $pidFile -Raw).Trim()
        if ($pidText -match '^\d+$') {
            $candidatePid = [int]$pidText
        }
    }

    if (-not $candidatePid) {
        $listener = Get-NetTCPConnection `
            -State Listen `
            -LocalPort ([int]$config.Port) `
            -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($listener) {
            $candidatePid = [int]$listener.OwningProcess
        }
    }

    if (-not $candidatePid) {
        return $null
    }
    $processInfo = Get-CimInstance Win32_Process `
        -Filter "ProcessId=$candidatePid" `
        -ErrorAction SilentlyContinue
    if (-not $processInfo) {
        return $null
    }
    $isPortal = $processInfo.CommandLine -like "*$waitressScript*" -or (
        $processInfo.CommandLine -like '*waitress_server.py*' -and
        $processInfo.CommandLine -like "*$($config.ProjectPath)*"
    )
    if (-not $isPortal) {
        return $null
    }
    return Get-Process -Id $candidatePid -ErrorAction SilentlyContinue
}

# FileShare.None prevents a second supervisor even if the task is invoked twice.
$lockHandle = $null
try {
    $lockHandle = [System.IO.File]::Open(
        $lockFile,
        [System.IO.FileMode]::OpenOrCreate,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::None
    )
}
catch {
    Write-PortalLog 'Ya existe otro supervisor activo; esta ejecucion termina.' 'WARN'
    exit 0
}

try {
    if (Test-Path $stopFile) {
        Write-PortalLog 'Existe una solicitud de detencion. No se iniciara Waitress.' 'INFO'
        exit 0
    }

    $secret = [Environment]::GetEnvironmentVariable('DJANGO_SECRET_KEY', 'Process')
    if ([string]::IsNullOrWhiteSpace($secret)) {
        $secret = [Environment]::GetEnvironmentVariable('DJANGO_SECRET_KEY', 'Machine')
    }
    if ([string]::IsNullOrWhiteSpace($secret)) {
        Write-PortalLog 'Falta DJANGO_SECRET_KEY en el entorno del servidor.' 'ERROR'
        exit 10
    }

    $env:DJANGO_SECRET_KEY = $secret
    $env:DJANGO_DEBUG = 'False'
    $env:DJANGO_ALLOWED_HOSTS = [string]$config.AllowedHosts
    $env:DJANGO_CSRF_TRUSTED_ORIGINS = [string]$config.CsrfTrustedOrigins
    $env:DJANGO_STATIC_ROOT = [string]$config.StaticPath
    $env:WAITRESS_HOST = '0.0.0.0'
    $env:WAITRESS_PORT = [string]$config.Port
    $env:WAITRESS_THREADS = [string]$config.Threads
    $env:WAITRESS_CHANNEL_TIMEOUT = [string]$config.ChannelTimeout
    $env:PORTAL_STOP_FILE = $stopFile

    Get-ChildItem $logDirectory -File -Filter '*.log' -ErrorAction SilentlyContinue |
        Where-Object {
            $_.LastWriteTime -lt (
                (Get-Date).AddDays(-1 * [int]$config.LogRetentionDays)
            )
        } |
        Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $logDirectory -File -Filter '*.log' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -Skip ([int]$config.LogRetentionCount) |
        Remove-Item -Force -ErrorAction SilentlyContinue

    Write-PortalLog (
        "Supervisor iniciado. Proyecto=$($config.ProjectPath) " +
        "Puerto=$($config.Port) Python=$($config.PythonPath)"
    )

    $failureTimes = New-Object System.Collections.Generic.List[datetime]
    while (-not (Test-Path $stopFile)) {
        $process = Get-PortalProcess
        if ($process) {
            Write-PortalLog "Se adopta la instancia existente PID=$($process.Id)."
        }
        else {
            $foreignListener = Get-NetTCPConnection `
                -State Listen `
                -LocalPort ([int]$config.Port) `
                -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($foreignListener) {
                Write-PortalLog (
                    "Puerto $($config.Port) ocupado por PID=" +
                    "$($foreignListener.OwningProcess); no se altero ese proceso."
                ) 'ERROR'
                exit 20
            }

            $attemptStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
            $stdoutLog = Join-Path $logDirectory "waitress-$attemptStamp-stdout.log"
            $stderrLog = Join-Path $logDirectory "waitress-$attemptStamp-stderr.log"
            $process = Start-Process `
                -FilePath ([string]$config.PythonPath) `
                -ArgumentList @("`"$waitressScript`"") `
                -WorkingDirectory ([string]$config.ProjectPath) `
                -RedirectStandardOutput $stdoutLog `
                -RedirectStandardError $stderrLog `
                -PassThru `
                -WindowStyle Hidden
            Set-Content -Path $pidFile -Value $process.Id -Encoding Ascii
            Write-PortalLog (
                "Waitress iniciado PID=$($process.Id). " +
                "stdout=$stdoutLog stderr=$stderrLog"
            )
        }

        $process.WaitForExit()
        $exitCode = $process.ExitCode
        Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
        Write-PortalLog "Waitress finalizo PID=$($process.Id) codigo=$exitCode."

        if (Test-Path $stopFile) {
            break
        }

        $now = Get-Date
        $failureTimes.Add($now)
        for ($index = $failureTimes.Count - 1; $index -ge 0; $index--) {
            if ($failureTimes[$index] -lt $now.AddMinutes(-10)) {
                $failureTimes.RemoveAt($index)
            }
        }

        if ($failureTimes.Count -ge 5) {
            Write-PortalLog 'Cinco fallos en diez minutos; espera controlada de cinco minutos.' 'WARN'
            if (-not (Wait-Interruptible -Seconds 300)) {
                break
            }
            $failureTimes.Clear()
        }
        else {
            Write-PortalLog 'Reinicio controlado en 15 segundos.' 'WARN'
            if (-not (Wait-Interruptible -Seconds 15)) {
                break
            }
        }
    }

    Write-PortalLog 'Supervisor detenido de forma controlada.'
}
catch {
    Write-PortalLog $_.Exception.Message 'ERROR'
    throw
}
finally {
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    if ($lockHandle) {
        $lockHandle.Dispose()
    }
}
