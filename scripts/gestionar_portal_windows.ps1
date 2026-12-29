[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('start', 'stop', 'restart', 'status', 'logs')]
    [string]$Command,

    [string]$ConfigPath = "$env:ProgramData\ClaroFacturacionLanding\portal-config.json"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $ConfigPath -PathType Leaf)) {
    Write-Error "No existe $ConfigPath. Primero ejecuta publicar_portal_windows.ps1."
    exit 2
}

$config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
$stopFile = Join-Path ([string]$config.RunPath) 'stop-request.flag'
$pidFile = Join-Path ([string]$config.RunPath) 'waitress.pid'
$waitressScript = Join-Path ([string]$config.ProjectPath) 'deployment\waitress_server.py'

function Get-RecordedPortalProcess {
    if (-not (Test-Path $pidFile)) {
        return $null
    }
    $pidText = (Get-Content $pidFile -Raw).Trim()
    if ($pidText -notmatch '^\d+$') {
        return $null
    }
    $processInfo = Get-CimInstance Win32_Process `
        -Filter "ProcessId=$pidText" `
        -ErrorAction SilentlyContinue
    if (-not $processInfo) {
        return $null
    }
    $isPortal = $processInfo.CommandLine -like "*$waitressScript*" -or (
        $processInfo.CommandLine -like '*waitress_server.py*' -and
        $processInfo.CommandLine -like "*$($config.ProjectPath)*"
    )
    if (-not $isPortal) {
        Write-Warning "El PID registrado $pidText pertenece a otro proceso; no se modificara."
        return $null
    }
    return Get-Process -Id ([int]$pidText) -ErrorAction SilentlyContinue
}

function Get-PortListener {
    return Get-NetTCPConnection `
        -State Listen `
        -LocalPort ([int]$config.Port) `
        -ErrorAction SilentlyContinue |
        Select-Object -First 1
}

function Sync-StaticFiles {
    $secret = [Environment]::GetEnvironmentVariable('DJANGO_SECRET_KEY', 'Process')
    if ([string]::IsNullOrWhiteSpace($secret)) {
        $secret = [Environment]::GetEnvironmentVariable('DJANGO_SECRET_KEY', 'Machine')
    }
    if ([string]::IsNullOrWhiteSpace($secret)) {
        throw 'Falta DJANGO_SECRET_KEY. No se pueden actualizar los archivos estaticos.'
    }

    $env:DJANGO_SECRET_KEY = $secret
    $env:DJANGO_DEBUG = 'False'
    $env:DJANGO_ALLOWED_HOSTS = [string]$config.AllowedHosts
    $env:DJANGO_CSRF_TRUSTED_ORIGINS = [string]$config.CsrfTrustedOrigins
    $env:DJANGO_STATIC_ROOT = [string]$config.StaticPath
    $managePath = Join-Path ([string]$config.ProjectPath) 'manage.py'
    Write-Host "Actualizando CSS y JavaScript en $($config.StaticPath)..."
    & ([string]$config.PythonPath) $managePath collectstatic --noinput --verbosity 0
    if ($LASTEXITCODE -ne 0) {
        throw "collectstatic fallo con codigo $LASTEXITCODE. Revisa el entorno Python y los permisos de $($config.StaticPath)."
    }
}

function Start-Portal {
    $listener = Get-PortListener
    if ($listener) {
        $portalProcess = Get-RecordedPortalProcess
        if ($portalProcess -and $portalProcess.Id -eq $listener.OwningProcess) {
            Write-Host "El portal ya esta activo en el puerto $($config.Port), PID=$($portalProcess.Id)."
            return $true
        }
        Write-Error (
            "El puerto $($config.Port) esta ocupado por PID=" +
            "$($listener.OwningProcess). No se modifico ese proceso."
        )
        return $false
    }

    Remove-Item $stopFile -Force -ErrorAction SilentlyContinue
    $task = Get-ScheduledTask -TaskName ([string]$config.TaskName) `
        -ErrorAction SilentlyContinue
    if (-not $task) {
        Write-Error "No existe la tarea $($config.TaskName). Ejecuta publicar_portal_windows.ps1."
        return $false
    }
    Sync-StaticFiles
    Start-ScheduledTask -TaskName ([string]$config.TaskName)
    Write-Host "Iniciando $($config.TaskName)..."

    for ($second = 0; $second -lt 30; $second++) {
        Start-Sleep -Seconds 1
        if (Get-PortListener) {
            $responseOk = $false
            try {
                $response = Invoke-WebRequest `
                    -Uri "http://127.0.0.1:$($config.Port)/" `
                    -UseBasicParsing `
                    -TimeoutSec 5
                $responseOk = $response.StatusCode -ge 200 -and $response.StatusCode -lt 500
            }
            catch {
                $responseOk = $false
            }
            if ($responseOk) {
                $process = Get-RecordedPortalProcess
                $pidDisplay = if ($process) { $process.Id } else { 'desconocido' }
                Write-Host "Portal iniciado en $($config.PublicUrl), PID=$pidDisplay."
                return $true
            }
        }
    }

    Write-Error 'El portal no respondio en 30 segundos. Ejecuta portal.cmd logs.'
    return $false
}

function Stop-Portal {
    New-Item -ItemType File -Force -Path $stopFile | Out-Null
    $process = Get-RecordedPortalProcess
    if ($process) {
        Write-Host "Solicitando cierre controlado a PID=$($process.Id)..."
        for ($second = 0; $second -lt 20; $second++) {
            Start-Sleep -Seconds 1
            if (-not (Get-Process -Id $process.Id -ErrorAction SilentlyContinue)) {
                $process = $null
                break
            }
        }
    }

    if ($process -and (Get-Process -Id $process.Id -ErrorAction SilentlyContinue)) {
        $validatedProcess = Get-RecordedPortalProcess
        if ($validatedProcess) {
            Write-Warning "El cierre controlado excedio 20 segundos; se finalizara PID=$($validatedProcess.Id)."
            Stop-Process -Id $validatedProcess.Id -Force
        }
    }

    $task = Get-ScheduledTask -TaskName ([string]$config.TaskName) `
        -ErrorAction SilentlyContinue
    if ($task -and $task.State -eq 'Running') {
        for ($second = 0; $second -lt 10; $second++) {
            Start-Sleep -Seconds 1
            $task = Get-ScheduledTask -TaskName ([string]$config.TaskName)
            if ($task.State -ne 'Running') {
                break
            }
        }
        if ($task.State -eq 'Running') {
            Stop-ScheduledTask -TaskName ([string]$config.TaskName)
        }
    }
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    Write-Host 'Portal detenido. No se reiniciara hasta ejecutar portal.cmd start.'
    return $true
}

function Show-Status {
    $task = Get-ScheduledTask -TaskName ([string]$config.TaskName) `
        -ErrorAction SilentlyContinue
    $taskInfo = Get-ScheduledTaskInfo -TaskName ([string]$config.TaskName) `
        -ErrorAction SilentlyContinue
    $listener = Get-PortListener
    $process = Get-RecordedPortalProcess

    Write-Host "Nombre de la tarea : $($config.TaskName)"
    Write-Host "Estado de la tarea : $(if ($task) { $task.State } else { 'No registrada' })"
    Write-Host "Ultimo inicio       : $(if ($taskInfo) { $taskInfo.LastRunTime } else { 'N/D' })"
    Write-Host "Ultimo resultado    : $(if ($taskInfo) { $taskInfo.LastTaskResult } else { 'N/D' })"
    Write-Host "Puerto configurado  : $($config.Port)"
    Write-Host "Puerto              : $(if ($listener) { 'ABIERTO' } else { 'CERRADO' })"
    Write-Host "PID                 : $(if ($process) { $process.Id } elseif ($listener) { $listener.OwningProcess } else { 'N/D' })"
    Write-Host "URL                 : $($config.PublicUrl)"
    Write-Host "Logs                : $($config.LogsPath)"
    Write-Host "Detencion solicitada: $(Test-Path $stopFile)"
}

function Show-Logs {
    $latestLog = Get-ChildItem ([string]$config.LogsPath) `
        -File `
        -Filter '*.log' `
        -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if (-not $latestLog) {
        Write-Host "Aun no existen logs en $($config.LogsPath)."
        return
    }
    Write-Host "Log mas reciente: $($latestLog.FullName)"
    Write-Host ('-' * 72)
    Get-Content $latestLog.FullName -Tail 150
}

try {
    switch ($Command) {
        'start' {
            if (-not (Start-Portal)) { exit 1 }
        }
        'stop' {
            if (-not (Stop-Portal)) { exit 1 }
        }
        'restart' {
            if (-not (Stop-Portal)) { exit 1 }
            if (-not (Start-Portal)) { exit 1 }
        }
        'status' {
            Show-Status
        }
        'logs' {
            Show-Logs
        }
    }
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}
