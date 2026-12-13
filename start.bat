@echo off
cd /d "%~dp0"
start "" http://localhost:8080
py -3 server.py
pause
