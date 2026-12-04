@echo off
setlocal

set "PROJECT_DIR=%~dp0.."
set "PYTHON_EXE=%PROJECT_DIR%\.venv\Scripts\python.exe"

if not exist "%PYTHON_EXE%" (
    set "PYTHON_EXE=%PROJECT_DIR%\venv\Scripts\python.exe"
)

if not exist "%PYTHON_EXE%" (
    set "PYTHON_EXE="
    for /f "delims=" %%I in ('where python.exe 2^>nul') do if not defined PYTHON_EXE set "PYTHON_EXE=%%I"
)

if not defined PYTHON_EXE (
    echo ERROR: No se encontro .venv, venv ni python.exe en PATH.
    exit /b 2
)

cd /d "%PROJECT_DIR%"
set "WAITRESS_HOST=0.0.0.0"
set "WAITRESS_PORT=8008"
"%PYTHON_EXE%" "%PROJECT_DIR%\deployment\waitress_server.py"
