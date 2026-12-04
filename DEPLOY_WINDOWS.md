# Publicación permanente en Windows Server

## Arquitectura final

- URL interna: `http://172.19.194.219:8008`
- Servidor WSGI: Waitress en `0.0.0.0:8008`, 8 hilos.
- Inicio automático: tarea `ClaroFacturacionLanding-8008` al arrancar Windows.
- Supervisor: reinicia Waitress de forma controlada si el proceso termina.
- Estáticos: WhiteNoise desde
  `C:\ProgramData\ClaroFacturacionLanding\staticfiles`.
- Logs: `C:\ProgramData\ClaroFacturacionLanding\logs`.
- Datos del portal: la base SQLite y `media` permanecen en el proyecto.

No se utiliza `runserver`, IIS, NSSM ni carpetas de otros portales. HTTPS debe
terminar en un proxy corporativo autorizado; esta instalación usa HTTP interno.

## Requisitos

- Ejecutar PowerShell como administrador.
- Reutilizar `.venv`/`venv` cuando exista. Si el servidor utiliza Python
  Embedded, las dependencias se mantienen aisladas en `libs` dentro del
  proyecto.
- La cuenta de servicio debe tener derecho a iniciar sesión como tarea por
  lotes, o la política corporativa debe concedérselo.
- El puerto TCP `8008` debe estar libre.
- `db.sqlite3` y `media` deben restaurarse desde el respaldo del servidor; los
  scripts no los reemplazan.

Instalar las dependencias sin actualizar Python ni librerías globales. Este
bloque detecta automáticamente el mecanismo disponible:

```powershell
cd "D:\Automatizaciones H\Landing Page\Landing-Page"

if (Test-Path ".\.venv\Scripts\python.exe") {
    $python = (Resolve-Path ".\.venv\Scripts\python.exe").Path
    & $python -m pip install -r requirements.txt
} elseif (Test-Path ".\venv\Scripts\python.exe") {
    $python = (Resolve-Path ".\venv\Scripts\python.exe").Path
    & $python -m pip install -r requirements.txt
} else {
    $python = (Get-Command python.exe).Source
    & $python -m pip install `
      --target ".\libs" `
      --ignore-installed `
      -r requirements.txt
}
```

En tu servidor actual se utiliza la tercera alternativa porque `python.exe`
corresponde a Python 3.13.9 Embedded. `libs` está excluida de Git y es cargada
explícitamente por `manage.py` y el arranque de Waitress.

## Secretos

`DJANGO_SECRET_KEY` y `POWER_AUTOMATE_URL` deben existir como variables de
entorno del servidor. No se escriben en los scripts, argumentos, repositorio ni
logs. `DJANGO_SECRET_KEY` es obligatoria; el flujo de IA solo es necesario si el
asistente está habilitado.

Para generar una clave Django sin mostrarla:

```powershell
[byte[]]$bytes = 1..64 | ForEach-Object { Get-Random -Maximum 256 }
$secret = [Convert]::ToBase64String($bytes)
[Environment]::SetEnvironmentVariable("DJANGO_SECRET_KEY", $secret, "Machine")
Remove-Variable secret, bytes
```

Para registrar la URL firmada de Power Automate sin pegarla en el comando:

```powershell
$secureValue = Read-Host "URL firmada de Power Automate" -AsSecureString
$pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureValue)
try {
    $value = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    [Environment]::SetEnvironmentVariable("POWER_AUTOMATE_URL", $value, "Machine")
} finally {
    if ($pointer -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
    Remove-Variable value, secureValue -ErrorAction SilentlyContinue
}
[Environment]::SetEnvironmentVariable("AI_ASSISTANT_ENABLED", "true", "Machine")
```

Cerrar y abrir PowerShell después de configurar variables `Machine`.

## Primera publicación

Desde la raíz del proyecto, en PowerShell como administrador:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File ".\scripts\publicar_portal_windows.ps1" `
  -ServiceAccount "DOMINIO\usuario_servicio" `
  -PublicUrl "http://172.19.194.219:8008" `
  -Port 8008 `
  -AllowInternalHttp
```

El script solicita la contraseña interactivamente, la entrega al Programador de
tareas y la elimina de memoria. Nunca la guarda en texto plano.

Antes de registrar la tarea, el script valida:

- entorno virtual y dependencias;
- `check --deploy`;
- conexión con la base de datos;
- ausencia de migraciones pendientes;
- `collectstatic` y permisos de escritura;
- disponibilidad del puerto `8008`;
- ausencia de procesos ajenos en ese puerto.

Como la URL aprobada es HTTP interno, `check --deploy` puede mostrar advertencias
de HSTS, redirección SSL y cookies `Secure`. No se fuerzan esas opciones porque
romperían HTTP; deben activarse solamente cuando un proxy corporativo termine
HTTPS. Los errores reales de Django sí cancelan la publicación.

También crea una regla idempotente de firewall limitada a perfiles
`Domain,Private` y `LocalSubnet`. Para que el equipo de infraestructura gestione
la regla por separado, agregar `-SkipFirewall`.

Si existen migraciones pendientes, la publicación se cancela. Aplicarlas
deliberadamente y volver a ejecutar el publicador:

```powershell
& $python manage.py migrate
```

## Administración

Los comandos admitidos son exactamente:

```powershell
.\scripts\portal.cmd start
.\scripts\portal.cmd stop
.\scripts\portal.cmd restart
.\scripts\portal.cmd status
.\scripts\portal.cmd logs
```

`stop` crea una marca persistente antes de cerrar Waitress. Por ello el
supervisor no lo reinicia hasta recibir `start`. `restart` espera el cierre y
evita levantar dos instancias simultáneas.

## Actualización segura

1. Respaldar `db.sqlite3` y `media`.
2. Ejecutar `portal.cmd stop`.
3. Actualizar el repositorio sin reemplazar la base ni `media`.
4. Instalar `requirements.txt` con el mismo mecanismo usado en la primera
   publicación (`.venv`, `venv` o `libs`).
5. Revisar y aplicar migraciones autorizadas.
6. Ejecutar nuevamente `publicar_portal_windows.ps1`; el proceso es idempotente.
7. Comprobar `portal.cmd status` y `portal.cmd logs`.

## Verificación

```powershell
Invoke-WebRequest http://127.0.0.1:8008/ -UseBasicParsing
Invoke-WebRequest http://172.19.194.219:8008/ -UseBasicParsing
.\scripts\portal.cmd status
.\scripts\portal.cmd logs
```

En el navegador comprobar portada, anuncios, imágenes, historial, panel de
administración y Facturita. La llamada del asistente debe dirigirse solamente a
`/api/ai/chat/`; la URL de Power Automate nunca debe aparecer en el navegador.

## Solución de problemas

### Puerto ocupado

```powershell
Get-NetTCPConnection -State Listen -LocalPort 8008 |
  Select-Object LocalAddress, LocalPort, OwningProcess
```

El publicador nunca finaliza un proceso ajeno. Identificar al propietario antes
de actuar.

### La tarea aparece `Ready`

`Ready` es normal cuando el portal fue detenido con `portal.cmd stop`. Ejecutar
`portal.cmd start`. Si debería estar activo, revisar `status`, luego `logs` y el
código de `Ultimo resultado`.

### Proceso caído

El supervisor espera 15 segundos antes de reiniciar. Tras cinco fallos en diez
minutos espera cinco minutos para evitar un bucle agresivo. Consultar los logs
`portal-*`, `waitress-*-stdout` y `waitress-*-stderr`.

### Permisos

Volver a ejecutar el publicador como administrador. Este reaplica permisos solo
sobre `C:\ProgramData\ClaroFacturacionLanding`, `db.sqlite3`, `media` y los
accesos mínimos necesarios del proyecto, sin tocar otros portales.

### Desinstalación controlada

La desinstalación no está automatizada para evitar eliminaciones accidentales.
Primero ejecutar `portal.cmd stop`; luego un administrador puede retirar
explícitamente la tarea y la regla por sus nombres exclusivos. No borrar
`db.sqlite3` ni `media` sin respaldo.
