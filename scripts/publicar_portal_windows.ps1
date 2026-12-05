[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ServiceAccount,

    [Parameter(Mandatory = $true)]
    [uri]$PublicUrl,

    [ValidateSet(8008)]
    [int]$Port = 8008,

    [switch]$AllowInternalHttp,
    [switch]$SkipFirewall,

    [string]$ProjectPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($ProjectPath)) {
    $ProjectPath = Split-Path -Parent $PSScriptRoot
}

$PortalName = 'ClaroFacturacionLanding'
$TaskName = 'ClaroFacturacionLanding-8008'
$FirewallName = 'Claro Facturacion Landing TCP 8008'
$ProgramDataPath = Join-Path $env:ProgramData $PortalName
$LogsPath = Join-Path $ProgramDataPath 'logs'
$StaticPath = Join-Path $ProgramDataPath 'staticfiles'
$RunPath = Join-Path $ProgramDataPath 'run'
$ConfigPath = Join-Path $ProgramDataPath 'portal-config.json'
$ManagePath = Join-Path $ProjectPath 'manage.py'
$ManagerScript = Join-Path $PSScriptRoot 'gestionar_portal_windows.ps1'
$StartScript = Join-Path $PSScriptRoot 'iniciar_portal_windows.ps1'

function Stop-Publication {
    param([string]$Message)
    throw "PUBLICACION CANCELADA: $Message"
}

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $isAdmin = $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    if (-not $isAdmin) {
        Stop-Publication 'Abre PowerShell como administrador y repite el comando.'
    }
}

function Invoke-CheckedCommand {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$FailureMessage
    )
    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        Stop-Publication "$FailureMessage (codigo $LASTEXITCODE)."
    }
}

function Invoke-Django {
    param(
        [string[]]$Arguments,
        [string]$FailureMessage
    )
    # manage.py adds the project root and local libs itself, including when
    # the interpreter is the Windows Embedded distribution.
    $pythonArguments = @($ManagePath)
    $pythonArguments += $Arguments
    Invoke-CheckedCommand `
        -FilePath $PythonPath `
        -Arguments $pythonArguments `
        -FailureMessage $FailureMessage
}

function Grant-PortalPermissions {
    param([string]$Path, [bool]$ResetInheritance = $false)
    if ($ResetInheritance) {
        Invoke-CheckedCommand -FilePath 'icacls.exe' -Arguments @(
            $Path,
            '/inheritance:r',
            '/grant:r',
            '*S-1-5-18:(OI)(CI)F',
            '*S-1-5-32-544:(OI)(CI)F',
            "${ServiceAccount}:(OI)(CI)M"
        ) -FailureMessage "No fue posible proteger $Path"
    }
    else {
        Invoke-CheckedCommand -FilePath 'icacls.exe' -Arguments @(
            $Path,
            '/grant',
            "${ServiceAccount}:(OI)(CI)RX"
        ) -FailureMessage "No fue posible conceder lectura a $ServiceAccount en $Path"
    }
}

Assert-Administrator
$ProjectPath = (Resolve-Path $ProjectPath).Path
$ManagePath = Join-Path $ProjectPath 'manage.py'

if (-not (Test-Path $ManagePath -PathType Leaf)) {
    Stop-Publication "No existe $ManagePath. Ejecuta el script desde la raiz del proyecto."
}
if (-not (Test-Path $StartScript -PathType Leaf)) {
    Stop-Publication "Falta el script $StartScript. Actualiza el repositorio completo."
}
if ($PublicUrl.Scheme -notin @('http', 'https')) {
    Stop-Publication 'PublicUrl debe comenzar con http:// o https://.'
}
if ($PublicUrl.Port -ne $Port) {
    Stop-Publication "PublicUrl debe utilizar el puerto $Port. Ejemplo: http://172.19.194.219:$Port"
}
if ($PublicUrl.AbsolutePath -ne '/') {
    Stop-Publication 'PublicUrl no debe incluir una ruta; usa solamente esquema, host y puerto.'
}
if ($PublicUrl.Scheme -eq 'http' -and -not $AllowInternalHttp) {
    Stop-Publication 'Para HTTP interno agrega -AllowInternalHttp. No se habilitara HTTPS ficticio.'
}

$ProjectLibraries = Join-Path $ProjectPath 'libs'
$pythonCommand = Get-Command 'python.exe' -ErrorAction SilentlyContinue
if (-not $pythonCommand) {
    $pythonCommand = Get-Command 'python' -ErrorAction SilentlyContinue
}

# libs was installed with the server's Python Embedded interpreter. Prefer
# that exact interpreter so compiled wheels such as Pillow remain compatible,
# even when an older or incomplete .venv directory is also present.
if ((Test-Path $ProjectLibraries -PathType Container) -and $pythonCommand) {
    $PythonPath = $pythonCommand.Source
    $PythonMode = 'ProjectLocalLibraries'
}
else {
    $PythonCandidates = @(
        (Join-Path $ProjectPath '.venv\Scripts\python.exe'),
        (Join-Path $ProjectPath 'venv\Scripts\python.exe')
    )
    $PythonPath = $PythonCandidates |
        Where-Object { Test-Path $_ -PathType Leaf } |
        Select-Object -First 1
    $PythonMode = 'VirtualEnvironment'
    if (-not $PythonPath) {
        if (-not $pythonCommand) {
            Stop-Publication (
                'No se encontro .venv, venv ni un comando python existente. ' +
                'No se reinstalo Python ni se modificaron otros proyectos.'
            )
        }
        $PythonPath = $pythonCommand.Source
        $PythonMode = 'ProjectLocalLibraries'
    }
}
$PythonPath = (Resolve-Path $PythonPath).Path

$secret = [Environment]::GetEnvironmentVariable('DJANGO_SECRET_KEY', 'Process')
if ([string]::IsNullOrWhiteSpace($secret)) {
    $secret = [Environment]::GetEnvironmentVariable('DJANGO_SECRET_KEY', 'Machine')
}
if ([string]::IsNullOrWhiteSpace($secret)) {
    Stop-Publication (
        'Falta DJANGO_SECRET_KEY. Configurala como variable Machine y abre una ' +
        'consola nueva. No escribas el secreto en el repositorio.'
    )
}

New-Item -ItemType Directory -Force -Path @(
    $ProgramDataPath,
    $LogsPath,
    $StaticPath,
    $RunPath
) | Out-Null
Grant-PortalPermissions -Path $ProgramDataPath -ResetInheritance $true
Grant-PortalPermissions -Path $ProjectPath

$MediaPath = Join-Path $ProjectPath 'media'
if (Test-Path $MediaPath) {
    Invoke-CheckedCommand -FilePath 'icacls.exe' -Arguments @(
        $MediaPath,
        '/grant',
        "${ServiceAccount}:(OI)(CI)M"
    ) -FailureMessage 'No fue posible conceder permisos sobre media'
}
$DatabasePath = Join-Path $ProjectPath 'db.sqlite3'
if (Test-Path $DatabasePath) {
    Invoke-CheckedCommand -FilePath 'icacls.exe' -Arguments @(
        $ProjectPath,
        '/grant',
        "${ServiceAccount}:(M)"
    ) -FailureMessage 'No fue posible conceder permisos para el journal de SQLite'
    Invoke-CheckedCommand -FilePath 'icacls.exe' -Arguments @(
        $DatabasePath,
        '/grant',
        "${ServiceAccount}:(M)"
    ) -FailureMessage 'No fue posible conceder permisos sobre db.sqlite3'
}

$origin = $PublicUrl.GetLeftPart([System.UriPartial]::Authority).TrimEnd('/')
$allowedHosts = @('127.0.0.1', 'localhost', $PublicUrl.Host) |
    Select-Object -Unique
$env:DJANGO_SECRET_KEY = $secret
$env:DJANGO_DEBUG = 'False'
$env:DJANGO_ALLOWED_HOSTS = ($allowedHosts -join ',')
$env:DJANGO_CSRF_TRUSTED_ORIGINS = $origin
$env:DJANGO_STATIC_ROOT = $StaticPath
$env:WAITRESS_HOST = '0.0.0.0'
$env:WAITRESS_PORT = [string]$Port
$env:WAITRESS_THREADS = '8'
$env:WAITRESS_CHANNEL_TIMEOUT = '120'

Write-Host "Python seleccionado: $PythonPath ($PythonMode)"
Write-Host 'Validando dependencias del entorno Python...'
$dependencyProbe = 'import sys;sys.path.insert(0,sys.argv[1]);import django,requests,waitress,whitenoise;from PIL import Image'
$dependencyFix = if ($PythonMode -eq 'VirtualEnvironment') {
    "`"$PythonPath`" -m pip install -r requirements.txt"
}
else {
    "`"$PythonPath`" -m pip install --target `"$ProjectLibraries`" " +
    '--ignore-installed -r requirements.txt'
}
Invoke-CheckedCommand -FilePath $PythonPath -Arguments @(
    '-c',
    $dependencyProbe,
    $ProjectLibraries
) -FailureMessage (
    "Faltan dependencias. Ejecuta: $dependencyFix"
)

Write-Host 'Validando configuracion de produccion...'
Invoke-Django -Arguments @('check', '--deploy') `
    -FailureMessage 'Django check --deploy detecto un error'

Write-Host 'Validando conexion con la base de datos...'
Invoke-Django -Arguments @('check', '--database', 'default') `
    -FailureMessage 'No fue posible validar la base de datos'

Write-Host 'Comprobando migraciones pendientes...'
Invoke-Django -Arguments @('migrate', '--check') -FailureMessage (
    'Existen migraciones pendientes. Ejecuta migrate con el mismo entorno ' +
    'antes de volver a publicar'
)

Write-Host 'Recolectando archivos estaticos...'
Invoke-Django -Arguments @('collectstatic', '--noinput', '--clear') `
    -FailureMessage 'collectstatic no pudo escribir en STATIC_ROOT'

$writeTest = Join-Path $StaticPath ('.write-test-' + [guid]::NewGuid().ToString('N'))
try {
    Set-Content -Path $writeTest -Value 'ok' -Encoding Ascii
}
finally {
    Remove-Item $writeTest -Force -ErrorAction SilentlyContinue
}

$listeners = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
foreach ($listener in @($listeners)) {
    $processInfo = Get-CimInstance Win32_Process `
        -Filter "ProcessId=$($listener.OwningProcess)" `
        -ErrorAction SilentlyContinue
    $isThisPortal = $processInfo -and
        $processInfo.CommandLine -like "*$ProjectPath*" -and
        $processInfo.CommandLine -like '*waitress_server.py*'
    if (-not $isThisPortal) {
        Stop-Publication (
            "El puerto $Port esta ocupado por PID $($listener.OwningProcess). " +
            'No se detuvo ni modifico ese proceso.'
        )
    }
}

$config = [ordered]@{
    PortalName = $PortalName
    TaskName = $TaskName
    FirewallName = $FirewallName
    ProjectPath = $ProjectPath
    PythonPath = $PythonPath
    PythonMode = $PythonMode
    LibrariesPath = $ProjectLibraries
    PublicUrl = $origin
    AllowedHosts = ($allowedHosts -join ',')
    CsrfTrustedOrigins = $origin
    Port = $Port
    Threads = 8
    ChannelTimeout = 120
    ProgramDataPath = $ProgramDataPath
    LogsPath = $LogsPath
    StaticPath = $StaticPath
    RunPath = $RunPath
    ServiceAccount = $ServiceAccount
    LogRetentionDays = 30
    LogRetentionCount = 100
}
$config | ConvertTo-Json -Depth 4 | Set-Content `
    -Path $ConfigPath -Encoding UTF8

if (-not $SkipFirewall) {
    $firewallRule = Get-NetFirewallRule -DisplayName $FirewallName `
        -ErrorAction SilentlyContinue
    if (-not $firewallRule) {
        New-NetFirewallRule `
            -DisplayName $FirewallName `
            -Description 'Acceso interno al portal Claro Facturacion Landing' `
            -Direction Inbound `
            -Action Allow `
            -Protocol TCP `
            -LocalPort $Port `
            -RemoteAddress LocalSubnet `
            -Profile Domain, Private | Out-Null
    }
    else {
        Set-NetFirewallRule -DisplayName $FirewallName `
            -Enabled True -Action Allow -Profile Domain, Private | Out-Null
        Get-NetFirewallRule -DisplayName $FirewallName |
            Get-NetFirewallPortFilter |
            Set-NetFirewallPortFilter -Protocol TCP -LocalPort $Port | Out-Null
        Get-NetFirewallRule -DisplayName $FirewallName |
            Get-NetFirewallAddressFilter |
            Set-NetFirewallAddressFilter -RemoteAddress LocalSubnet | Out-Null
    }
}

$existingTask = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existingTask) {
    & $ManagerScript stop -ConfigPath $ConfigPath
    if ($LASTEXITCODE -ne 0) {
        Stop-Publication 'No fue posible detener limpiamente la instalacion existente.'
    }
}

Write-Host "Windows solicitara la credencial de $ServiceAccount."
Write-Host 'La contrasena se entrega directamente al Programador de tareas y no se guarda en archivos ni logs.'
$credential = Get-Credential -UserName $ServiceAccount `
    -Message "Credencial para ejecutar $TaskName aunque el usuario no inicie sesion"
if (-not $credential) {
    Stop-Publication 'No se proporciono la credencial de la cuenta de servicio.'
}
if ($credential.UserName -ne $ServiceAccount) {
    Stop-Publication (
        "La credencial corresponde a $($credential.UserName), pero se solicito " +
        "$ServiceAccount. Repite la publicacion con la cuenta correcta."
    )
}

$actionArguments = (
    '-NoProfile -ExecutionPolicy Bypass -File "{0}" -ConfigPath "{1}"' -f
    $StartScript,
    $ConfigPath
)
$action = New-ScheduledTaskAction `
    -Execute 'powershell.exe' `
    -Argument $actionArguments `
    -WorkingDirectory $ProjectPath
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet `
    -MultipleInstances IgnoreNew `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -StartWhenAvailable

$passwordPointer = [IntPtr]::Zero
$plainPassword = $null
try {
    $passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(
        $credential.Password
    )
    $plainPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR(
        $passwordPointer
    )
    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $action `
        -Trigger $trigger `
        -Settings $settings `
        -Description "Supervisor de $PortalName en $origin" `
        -User $ServiceAccount `
        -Password $plainPassword `
        -RunLevel Highest `
        -Force | Out-Null
}
finally {
    if ($passwordPointer -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
    }
    $plainPassword = $null
    $credential = $null
}

& $ManagerScript start -ConfigPath $ConfigPath
if ($LASTEXITCODE -ne 0) {
    throw "La tarea fue registrada, pero el portal no respondio. Revisa: .\scripts\portal.cmd logs"
}

Write-Host ''
Write-Host 'Publicacion completada correctamente.' -ForegroundColor Green
Write-Host "URL: $origin"
Write-Host "Tarea: $TaskName"
Write-Host "Logs: $LogsPath"
Write-Host 'Administracion: .\scripts\portal.cmd status'
