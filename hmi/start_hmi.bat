@echo off
rem Double-click to open the FPGA video link dashboard (needs Python 3 and Quartus).
rem Add --demo to try it without boards.
python "%~dp0hmi_app.py" %*
if errorlevel 1 pause
