@echo off
rem programar.bat - loads an R8032 bitstream into the Tang Nano 20K with openFPGALoader (must be in the PATH).
rem Usage: programar selftest | sdtest | cart   [flash]
rem   without "flash": SRAM (temporary)    with "flash": the board's flash (permanent)
cd /d "%~dp0"
set F=r8032_%1.fs
if "%1"=="" set F=r8032_selftest.fs
if not exist "%F%" (echo file not found: %F% & exit /b 1)
if "%2"=="flash" (openFPGALoader -b tangnano20k -f "%F%") else (openFPGALoader -b tangnano20k "%F%")
