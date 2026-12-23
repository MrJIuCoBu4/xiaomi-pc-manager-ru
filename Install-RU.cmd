@echo off
setlocal
chcp 65001 >nul
echo Xiaomi PC Manager RU 2.0
echo.
echo 1. Русификация
echo 2. Русификация и скрытие предупреждения камеры
echo 3. Откатиться к оригиналу
echo 4. Выход
echo.
echo Вариант 2 нарушает цифровую подпись DLL в копии и скрывает одно предупреждение.
echo Он не устраняет неисправности камеры. Чтобы вернуть предупреждение,
echo установите вариант 1 и используйте его ярлык.
echo.
choice /c 1234 /n /m "Выберите 1, 2, 3 или 4: "
if errorlevel 4 exit /b 0
if not errorlevel 1 exit /b 1
set "pick=%errorlevel%"
set "opt="
if "%pick%"=="2" set "opt=-CameraFix"
if "%pick%"=="3" set "opt=-Rollback"
powershell.exe -NoProfile -File "%~dp0Install-Copy.ps1" %opt%
if errorlevel 1 (
 echo Установка не завершена. Проверьте сообщение выше и README.md.
 pause
 exit /b 1
)
echo Операция завершена.
pause
