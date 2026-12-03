@echo off
setlocal

rem Locadev install root (normalized: strips the trailing \bin\..). The updater runs from a copy
rem in %TEMP% - a .cmd cannot rewrite itself while cmd is reading it - so the real root arrives in
rem LOCADEV_PARENT_DIR. That has to be resolved HERE, before PHPRC, PATH and the version are
rem derived from it: deriving them first made the updater run THIS install's php.exe against
rem ANOTHER install's php.ini, which is the "Entry Point Not Found" popup (and, because curl and
rem openssl are among the extensions that fail to load, a bogus "Cannot reach GitHub").
rem No guessed fallback paths: a stray copy must fail here, not update a different install.
for %%i in ("%~dp0..") do set "LOCADEV_DIR=%%~fi"
if defined LOCADEV_PARENT_DIR set "LOCADEV_DIR=%LOCADEV_PARENT_DIR%"
if not exist "%LOCADEV_DIR%\Caddyfile" (
    echo [Locadev] Cannot locate the install dir - no Caddyfile in "%LOCADEV_DIR%".
    exit /b 1
)

rem Path of THIS script. Windows keeps READING a .cmd while it runs, so the updater must never
rem rewrite the file it is executing - see :do_update.
set "LOCADEV_SELF=%~f0"

rem Version of the code in THIS install, read from the one source of truth (the constant the
rem dashboard serves). Empty when unreadable - the CLI never guesses a version. Same rule as the
rem bash CLI, and the reason the banner can print it on Windows too (README line 117).
set "LOCADEV_VER="
for /f "tokens=4 delims='" %%v in ('findstr /c:LOCODEV_VERSION "%LOCADEV_DIR%\dashboard\api.php" 2^>nul') do set "LOCADEV_VER=%%v"

rem ANSI escape codes (native, Windows 10+ terminal)
rem NOTE: the char right after ESC= is a literal 0x1B byte - do not retype this line
set "ESC="
set "C_RESET=%ESC%[0m"
set "C_GREEN=%ESC%[32m"
set "C_RED=%ESC%[31m"
set "C_YELLOW=%ESC%[33m"

set "PHPRC=%LOCADEV_DIR%\bin"
set "PATH=%LOCADEV_DIR%\bin;%LOCADEV_DIR%\bin\mariadb\bin;%PATH%"

rem Windows bundles MariaDB inside bin\, so its version only moves when Locadev does. Setting
rem LOCADEV_MARIADB_BIN points the server at your own build instead (newer release, another
rem install); data\mariadb is upgraded for it on the next start by scripts\db-upgrade.php.
set "MARIADB_SERVER=%LOCADEV_DIR%\bin\mariadb\bin\mariadbd.exe"
if defined LOCADEV_MARIADB_BIN if exist "%LOCADEV_MARIADB_BIN%" set "MARIADB_SERVER=%LOCADEV_MARIADB_BIN%"
for %%i in ("%MARIADB_SERVER%") do set "MARIADB_IMAGE=%%~nxi"

set "ACTION=%~1"
if "%ACTION%"=="" set "ACTION=start"

if /i "%ACTION%"=="menu" goto do_menu
if /i "%ACTION%"=="start" goto do_start
if /i "%ACTION%"=="stop" goto do_stop
if /i "%ACTION%"=="restart" goto do_restart
if /i "%ACTION%"=="reload" goto do_reload
if /i "%ACTION%"=="status" goto do_status
if /i "%ACTION%"=="open" goto do_open
if /i "%ACTION%"=="db-export" goto do_db_export
if /i "%ACTION%"=="db-import" goto do_db_import
if /i "%ACTION%"=="version" goto do_version
if /i "%ACTION%"=="--version" goto do_version
if /i "%ACTION%"=="-v" goto do_version
if /i "%ACTION%"=="update" goto do_update
if /i "%ACTION%"=="help" goto do_help
if /i "%ACTION%"=="--help" goto do_help
if /i "%ACTION%"=="-h" goto do_help

echo %C_RED%[Locadev] Unknown command: %ACTION%%C_RESET%
goto do_help

:do_start
call :banner
call :body_start
echo.
call :summary
goto :eof

:do_stop
call :banner
call :body_stop
call :summary
goto :eof

:do_restart
call :banner
call :body_restart
echo.
call :summary
goto :eof

:do_reload
call :banner
call :body_reload
call :summary
goto :eof

:do_status
call :banner
call :summary
goto :eof

:do_version
rem Bare output on purpose: scripts read it, the version command is not a banner.
if defined LOCADEV_VER echo Locadev %LOCADEV_VER%
if not defined LOCADEV_VER echo Locadev (unknown)
goto :eof

:do_update
rem Windows keeps READING this .cmd while it runs, so an update that rewrites bin\locadev.cmd
rem in place corrupts the running script: cmd resumes at a stale file offset, prints "The system
rem cannot find the path specified." and then falls into unrelated labels (db-export ran on its
rem own once). The update therefore runs from a copy in %TEMP%, and that copy re-enters this
rem label with LOCADEV_PARENT_DIR set.
if not defined LOCADEV_PARENT_DIR goto do_update_external
if not exist "%LOCADEV_DIR%\bin\php.exe" (
    echo %C_RED%[Locadev] No bundled PHP found - cannot update.%C_RESET%
    goto :eof
)
call :banner
rem Before PHP is started, not after: a php.ini left pointing at another install makes the very
rem process that would repair it die on "Entry Point Not Found" - and with it the download, since
rem curl and openssl are the extensions that fail to load. The update then failed with
rem "Cannot reach GitHub", which looked like a network problem.
call :ensure_php_ini
"%LOCADEV_DIR%\bin\php.exe" "%LOCADEV_DIR%\scripts\update.php" %2 %3 %4
rem The copy stays in %TEMP% on purpose. A batch cannot delete itself: cmd keeps reading it after
rem the delete and reports "The batch file cannot be found." (tried both as a bare line and joined
rem with goto on one line - two lines, two errors). The path is fixed, so every update overwrites
rem it and it can never linger as a stale copy of an older CLI.
goto :eof

:do_update_external
set "LOCADEV_PARENT_DIR=%LOCADEV_DIR%"
set "LOCADEV_UPDATER=%TEMP%\locadev-update.cmd"
copy /y "%LOCADEV_SELF%" "%LOCADEV_UPDATER%" >nul
rem Invoked WITHOUT 'call': cmd hands control to the copy and never returns here, which is exactly
rem why the file an update rewrites (this one) is never read again. Everything after this line is
rem dead - cleanup belongs in the copy, above.
"%LOCADEV_UPDATER%" update %2 %3 %4

:do_open
start https://localhost
goto :eof

:do_db_export
call :banner
setlocal EnableDelayedExpansion
set "DUMPFILE=%~2"
if not defined DUMPFILE set "DUMPFILE=%LOCADEV_DIR%\data\db-sync.sql"
netstat -an | findstr /R "127.0.0.1:3306[^0-9].*LISTENING" >nul 2>&1
if errorlevel 1 (
    echo %C_RED%[Locadev] MariaDB is not running. Run 'locadev start' first.%C_RESET%
    endlocal
    goto :eof
)
set "DBS="
for /f "delims=" %%D in ('mariadb -h 127.0.0.1 -P 3306 -u root -N -B -e "SHOW DATABASES"') do (
    if /i not "%%D"=="mysql" if /i not "%%D"=="performance_schema" if /i not "%%D"=="information_schema" if /i not "%%D"=="sys" set "DBS=!DBS! %%D"
)
if not defined DBS (
    echo %C_YELLOW%[Locadev] No user databases to export.%C_RESET%
    endlocal
    goto :eof
)
if not exist "%LOCADEV_DIR%\data" mkdir "%LOCADEV_DIR%\data"
echo %C_YELLOW%[Locadev] Exporting databases to !DUMPFILE! ...%C_RESET%
mariadb-dump -h 127.0.0.1 -P 3306 -u root --add-drop-database --databases !DBS! > "!DUMPFILE!"
if errorlevel 1 (
    del /q "!DUMPFILE!" >nul 2>&1
    echo %C_RED%[Locadev] Export failed.%C_RESET%
) else (
    echo %C_GREEN%[Locadev] Export complete: !DUMPFILE!%C_RESET%
)
endlocal
goto :eof

:do_db_import
call :banner
setlocal
set "SQLFILE=%~2"
if not defined SQLFILE set "SQLFILE=%LOCADEV_DIR%\data\db-sync.sql"
netstat -an | findstr /R "127.0.0.1:3306[^0-9].*LISTENING" >nul 2>&1
if errorlevel 1 (
    echo %C_RED%[Locadev] MariaDB is not running. Run 'locadev start' first.%C_RESET%
    endlocal
    goto :eof
)
if not exist "%SQLFILE%" (
    echo %C_RED%[Locadev] File not found: %SQLFILE%%C_RESET%
    endlocal
    goto :eof
)
echo %C_YELLOW%[Locadev] Importing %SQLFILE% (replaces the databases it contains) ...%C_RESET%
mariadb -h 127.0.0.1 -P 3306 -u root < "%SQLFILE%"
if errorlevel 1 (
    echo %C_RED%[Locadev] Import failed.%C_RESET%
) else (
    echo %C_GREEN%[Locadev] Import complete.%C_RESET%
)
endlocal
goto :eof

:do_help
call :banner
echo Usage: locadev [command]
echo.
echo Commands:
echo   start       Start FrankenPHP and MariaDB in background (default)
echo   stop        Stop all Locadev services
echo   restart     Restart all Locadev services
echo   reload      Hot reload Caddyfile without downtime
echo   status      Show running status of services
echo   db-export   Dump all user databases to a .sql file (default data\db-sync.sql)
echo   db-import   Import a .sql dump, replacing the databases it contains
echo   version     Print the installed Locadev version (also: -v, --version)
echo   update      Update Locadev in place (data\ and sites\ untouched)
echo   menu        Interactive control menu
echo   open        Open dashboard in default web browser
goto :eof

:do_menu
:menu_loop
call :banner
call :summary
echo ===================================================
echo   1) Start      2) Stop       3) Restart
echo   4) Reload     5) Status     6) Open
echo   7) Update     0) Exit
echo ===================================================
set "MENU_CHOICE="
set /p MENU_CHOICE=   Choose a number and press Enter: 
if not defined MENU_CHOICE exit /b 0
if "%MENU_CHOICE%"=="0" exit /b 0
if "%MENU_CHOICE%"=="1" call :body_start
if "%MENU_CHOICE%"=="2" call :body_stop
if "%MENU_CHOICE%"=="3" call :body_restart
if "%MENU_CHOICE%"=="4" call :body_reload
if "%MENU_CHOICE%"=="6" start https://localhost
if "%MENU_CHOICE%"=="7" call :do_update
goto menu_loop

:: ===== Action bodies (no banner / no summary) =====
:body_start
call :start_db
call :start_web
goto :eof

:body_stop
echo %C_YELLOW%[Locadev] Stopping services...%C_RESET%
call :stop_cmds
echo %C_GREEN%[Locadev] All services stopped.%C_RESET%
goto :eof

:body_restart
echo %C_YELLOW%[Locadev] Stopping services...%C_RESET%
call :stop_cmds
ping -n 2 127.0.0.1 >nul 2>&1
echo %C_YELLOW%[Locadev] Starting services...%C_RESET%
call :start_db
call :start_web
goto :eof

:body_reload
echo %C_YELLOW%[Locadev] Reloading Caddyfile...%C_RESET%
"%LOCADEV_DIR%\bin\frankenphp.exe" reload --config "%LOCADEV_DIR%\Caddyfile"
if not errorlevel 1 (
    echo %C_GREEN%[Locadev] Configuration reloaded.%C_RESET%
) else (
    echo %C_RED%[Locadev] Reload failed. Is FrankenPHP running?%C_RESET%
)
goto :eof

:: ===== Shared helpers (single visual source) =====
:ensure_db_files
mkdir "%LOCADEV_DIR%\data\mariadb" 2>nul
rem my.ini needs forward slashes - backslash is an escape char to MariaDB's parser
set "LOCADEV_DIR_FWD=%LOCADEV_DIR:\=/%"
set "DB_FRESH=0"
if not exist "%LOCADEV_DIR%\data\mariadb\mysql" (
    rem mariadb-install-db requires an EMPTY datadir - drop our my.ini first
    del "%LOCADEV_DIR%\data\mariadb\my.ini" >nul 2>&1
    echo %C_YELLOW%[Locadev] Initializing MariaDB data directory - first run...%C_RESET%
    "%LOCADEV_DIR%\bin\mariadb\bin\mariadb-install-db.exe" --datadir="%LOCADEV_DIR%\data\mariadb" >nul 2>&1
    set "DB_FRESH=1"
)
if not exist "%LOCADEV_DIR%\data\mariadb\my.ini" set "DB_FRESH=1"
if "%DB_FRESH%"=="1" (
    echo %C_YELLOW%[Locadev] Writing MariaDB config - first run...%C_RESET%
    (
        echo [mysqld]
        echo datadir=%LOCADEV_DIR_FWD%/data/mariadb
        echo port=3306
        echo bind-address=127.0.0.1
        echo innodb_use_native_aio=0
        echo lower_case_table_names=1
        echo max_allowed_packet=64M
        echo character-set-server=utf8mb4
        echo collation-server=utf8mb4_unicode_ci
        echo performance_schema=OFF
        echo max_connections=20
        echo key_buffer_size=8M
        echo aria_pagecache_buffer_size=8M
        echo tmp_table_size=16M
        echo max_heap_table_size=16M
        echo innodb_flush_log_at_trx_commit=2
        echo innodb_flush_neighbors=0
        echo skip_name_resolve=1
        echo innodb_log_file_size=32M
        echo innodb_buffer_pool_size=64M
        echo [client]
        echo port=3306
        echo default-character-set=utf8mb4
    ) > "%LOCADEV_DIR%\data\mariadb\my.ini"
)
goto :eof

:ensure_php_ini
rem The bundled php.ini names the maintainer's absolute extension_dir, so a second install (or a
rem moved one) loaded another install's DLLs and PHP died with "Entry Point Not Found" - before
rem any of this code could run. Repoint it at THIS install whenever it names a foreign bin\ext;
rem a custom extension dir of your own is left alone.
set "PHP_INI=%LOCADEV_DIR%\bin\php.ini"
if not exist "%PHP_INI%" goto :eof
if not exist "%LOCADEV_DIR%\bin\ext" goto :eof
set "LOCADEV_DIR_FWD=%LOCADEV_DIR:\=/%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$q=[char]34; $p='%PHP_INI%'; $d='%LOCADEV_DIR_FWD%/bin/ext'; if (-not (Test-Path $d)) { exit }; $t=[IO.File]::ReadAllText($p); $m=[regex]::Match($t, '(?m)^extension_dir\s*=\s*' + $q + '?([^' + $q + '\r\n]*)'); if (-not $m.Success) { exit }; $c=$m.Groups[1].Value.Trim(); if ($c -eq $d) { exit }; if ((Test-Path $c) -and ($c -notmatch '[/\\]bin[/\\]ext[/\\]?$')) { exit }; [IO.File]::WriteAllText($p, ($t -replace '(?m)^extension_dir\s*=.*', ('extension_dir = ' + $q + $d + $q)))" >nul 2>&1
goto :eof

:banner
echo ===================================================
rem Same shape as the bash banner: "Locadev v<version> - Just runs. Natively."
if not defined LOCADEV_VER goto banner_noversion
echo   Locadev v%LOCADEV_VER% - Just runs. Natively.
goto :eof
:banner_noversion
echo   Locadev - Just runs. Natively.
goto :eof

:summary
call :web_up
if not errorlevel 1 (
    echo   FrankenPHP : %C_GREEN%[ONLINE]%C_RESET%   https://localhost
) else (
    echo   FrankenPHP : %C_RED%[OFFLINE]%C_RESET%
)
netstat -an | findstr /R "127.0.0.1:3306[^0-9].*LISTENING" >nul 2>&1
if not errorlevel 1 (
    echo   MariaDB    : %C_GREEN%[ONLINE]%C_RESET%   127.0.0.1:3306
) else (
    echo   MariaDB    : %C_RED%[OFFLINE]%C_RESET%
)
echo ===================================================
goto :eof

:stop_cmds
rem cloudflared does NOT die when frankenphp stops, so kill the tunnels first
if exist "%LOCADEV_DIR%\scripts\stop-tunnels.php" "%LOCADEV_DIR%\bin\php.exe" "%LOCADEV_DIR%\scripts\stop-tunnels.php" >nul 2>&1
curl -s -X POST http://127.0.0.1:2019/stop >nul 2>&1
rem wait for graceful shutdown (process gone), force-kill is only a fallback
set STOP_TRIES=0
:wait_web_down
tasklist /FI "IMAGENAME eq frankenphp.exe" | findstr /I frankenphp >nul 2>&1
if errorlevel 1 goto web_killed
set /a STOP_TRIES+=1
if %STOP_TRIES% GTR 5 goto web_killed
ping -n 2 127.0.0.1 >nul 2>&1
goto wait_web_down
:web_killed
taskkill /F /IM frankenphp.exe >nul 2>&1
"%LOCADEV_DIR%\bin\mariadb\bin\mariadb-admin.exe" -u root shutdown >nul 2>&1
rem port 3306 closes before InnoDB finishes flushing - wait for the PROCESS, not the port
set STOP_TRIES=0
:wait_db_down
tasklist /FI "IMAGENAME eq %MARIADB_IMAGE%" | findstr /I "%MARIADB_IMAGE%" >nul 2>&1
if errorlevel 1 goto db_killed
set /a STOP_TRIES+=1
if %STOP_TRIES% GTR 10 goto db_killed
ping -n 2 127.0.0.1 >nul 2>&1
goto wait_db_down
:db_killed
taskkill /F /IM "%MARIADB_IMAGE%" >nul 2>&1
goto :eof

:web_up
netstat -an | findstr /R ":8080[^0-9].*LISTENING :443[^0-9].*LISTENING" >nul 2>&1
goto :eof

:start_db
netstat -an | findstr /R "127.0.0.1:3306[^0-9].*LISTENING" >nul 2>&1
if not errorlevel 1 goto :eof
call :ensure_db_files
echo %C_YELLOW%[Locadev] Starting MariaDB...%C_RESET%
if defined LOCADEV_MARIADB_BIN if exist "%LOCADEV_MARIADB_BIN%" echo %C_YELLOW%[Locadev] MariaDB override: %LOCADEV_MARIADB_BIN%%C_RESET%
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%MARIADB_SERVER%' -ArgumentList '--defaults-file=\"\"%LOCADEV_DIR%\data\mariadb\my.ini\"\"' -WindowStyle Hidden"
set DB_TRIES=0
:wait_db
netstat -an | findstr /R "127.0.0.1:3306[^0-9].*LISTENING" >nul 2>&1
if not errorlevel 1 goto db_up
set /a DB_TRIES+=1
if %DB_TRIES% GTR 30 (
    echo %C_RED%[Locadev] ERROR: MariaDB did not start within 30 seconds. Check data\mariadb\*.err%C_RESET%
    goto :eof
)
ping -n 2 127.0.0.1 >nul 2>&1
goto wait_db
:db_up
rem scripts\db-upgrade.php upgrades data\mariadb after a MariaDB change - see that file.
"%LOCADEV_DIR%\bin\php.exe" "%LOCADEV_DIR%\scripts\db-upgrade.php"
goto :eof

:start_web
call :web_up
if not errorlevel 1 goto :eof
call :ensure_php_ini
if not exist "%LOCADEV_DIR%\data" mkdir "%LOCADEV_DIR%\data" >nul 2>&1
echo %C_YELLOW%[Locadev] Starting FrankenPHP...%C_RESET%
powershell -NoProfile -ExecutionPolicy Bypass -Command "$env:PHPRC='%LOCADEV_DIR%\bin'; Start-Process -FilePath '%LOCADEV_DIR%\bin\frankenphp.exe' -ArgumentList 'run --config Caddyfile' -WorkingDirectory '%LOCADEV_DIR%' -RedirectStandardError '%LOCADEV_DIR%\data\frankenphp.log' -WindowStyle Hidden"
set WEB_TRIES=0
:wait_web
call :web_up
if not errorlevel 1 goto :eof
set /a WEB_TRIES+=1
if %WEB_TRIES% GTR 30 (
    echo %C_RED%[Locadev] ERROR: FrankenPHP did not start within 30 seconds. Check Caddyfile and data\frankenphp.log%C_RESET%
    if exist "%LOCADEV_DIR%\data\frankenphp.log" powershell -NoProfile -Command "Get-Content '%LOCADEV_DIR%\data\frankenphp.log' -Tail 10" 2>nul
    goto :eof
)
ping -n 2 127.0.0.1 >nul 2>&1
goto wait_web
