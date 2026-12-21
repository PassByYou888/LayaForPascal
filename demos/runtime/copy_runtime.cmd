@echo off
rem Copy the LingoFuse runtime DLLs into demos\lazarus\Binary and demos\delphi\Binary.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0copy_runtime.ps1" %*
