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

if ([string]::IsNullOrWhiteSpace($ProjectPath)) {
    $ProjectPath = Split-Path -Parent $PSScriptRoot
}

$publisher = Join-Path $ProjectPath 'scripts\publicar_portal_windows.ps1'
if (-not (Test-Path $publisher -PathType Leaf)) {
    throw "No se encontro $publisher. Actualiza el repositorio completo."
}

& $publisher `
    -ServiceAccount $ServiceAccount `
    -PublicUrl $PublicUrl `
    -Port $Port `
    -AllowInternalHttp:$AllowInternalHttp `
    -SkipFirewall:$SkipFirewall `
    -ProjectPath $ProjectPath
exit $LASTEXITCODE
