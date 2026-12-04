# Landing Claro — Gerencia de Facturación

Portal Django interno de la Gerencia de Facturación a Clientes de Claro Perú.

## Desarrollo

El proyecto utiliza Django 5.1, SQLite, archivos multimedia locales y un
asistente corporativo integrado mediante Power Automate. Las variables de
ejemplo se encuentran en `.env.example`; los secretos reales nunca deben
confirmarse en Git.

## Producción en Windows

La instalación soportada utiliza Waitress en `0.0.0.0:8008`, WhiteNoise y una
tarea programada con supervisión y reinicio automático. Admite un entorno
virtual existente o Python Embedded con dependencias aisladas en `libs`.

Consulta [DEPLOY_WINDOWS.md](DEPLOY_WINDOWS.md) para la primera publicación,
administración, actualizaciones, verificación y solución de problemas.

Comandos operativos:

```powershell
.\scripts\portal.cmd start
.\scripts\portal.cmd stop
.\scripts\portal.cmd restart
.\scripts\portal.cmd status
.\scripts\portal.cmd logs
```
