@echo off
rem colibri-agent: goi model colibri tu agent/script. Xem AGENT-GUIDE.md hoac: colibri-agent.cmd --help
setlocal
set "COLI_AGENT=%~dp0menu\colibri_agent.py"
py -3 -c "import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)" >nul 2>&1
if errorlevel 1 goto :plain_python
py -3 -X utf8 "%COLI_AGENT%" %*
exit /b %ERRORLEVEL%
:plain_python
python -X utf8 "%COLI_AGENT%" %*
exit /b %ERRORLEVEL%
