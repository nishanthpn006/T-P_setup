#Requires -RunAsAdministrator
# Lab setup for Windows 10/11 (64-bit). Needs internet and winget.

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory -Force C:\Lab | Out-Null
Start-Transcript -Path C:\Lab\setup_log.txt -Append
$failed = @()

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Write-Host "winget not found. Install 'App Installer' from Microsoft Store, then run again." -ForegroundColor Red
    Stop-Transcript; exit 1
}

function Check($name) {
    if ($LASTEXITCODE -ne 0) { $script:failed += $name }
}

function Add-MachinePath($dir) {
    $p = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (($p -split ';') -notcontains $dir) {
        [Environment]::SetEnvironmentVariable('Path', "$p;$dir", 'Machine')
    }
    $env:Path += ";$dir"
}

# ---------- 1. Software ----------
$apps = 'Microsoft.VCRedist.2015+.x64', 'Git.Git', 'Microsoft.VisualStudioCode',
        'EclipseAdoptium.Temurin.21.JDK', 'Python.Python.3.12', 'OpenJS.NodeJS.LTS',
        'Oracle.MySQL', 'Oracle.MySQLWorkbench'

foreach ($app in $apps) {
    Write-Host "`n=== Installing $app ===" -ForegroundColor Cyan
    winget list --id $app -e --accept-source-agreements | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Host "Already installed."; continue }
    winget install --id $app -e --source winget --scope machine --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) {
        # some packages do not support --scope machine
        winget install --id $app -e --source winget --silent --accept-package-agreements --accept-source-agreements
        Check $app
    }
}

$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')

# ---------- 2. Java: JAVA_HOME and Maven ----------
$jdk = Get-ChildItem "$env:ProgramFiles\Eclipse Adoptium" -Directory -Filter 'jdk-21*' -ErrorAction SilentlyContinue | Select-Object -Last 1
if ($jdk) {
    [Environment]::SetEnvironmentVariable('JAVA_HOME', $jdk.FullName, 'Machine')
    $env:JAVA_HOME = $jdk.FullName
    Add-MachinePath "$($jdk.FullName)\bin"
}

$mvn = 'C:\Lab\apache-maven-3.9.9'
if (-not (Test-Path $mvn)) {
    try {
        Invoke-WebRequest 'https://archive.apache.org/dist/maven/maven-3/3.9.9/binaries/apache-maven-3.9.9-bin.zip' -OutFile C:\Lab\maven.zip -ErrorAction Stop
        Expand-Archive C:\Lab\maven.zip C:\Lab -Force
    } catch { $failed += 'Maven' }
}
if (Test-Path $mvn) { Add-MachinePath "$mvn\bin" }

# ---------- 3. Web frontend tools ----------
$npm = "$env:ProgramFiles\nodejs\npm.cmd"
& $npm install -g --prefix C:\Lab\npm '@angular/cli' create-vite typescript
Check 'npm packages'
Add-MachinePath 'C:\Lab\npm'

# ---------- 4. Python full stack + AI libraries ----------
$py = "$env:ProgramFiles\Python312\python.exe"
if (-not (Test-Path $py)) { $py = "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe" }
& $py -m venv C:\Lab\pyenv
$vpy = 'C:\Lab\pyenv\Scripts\python.exe'
& $vpy -m pip install --upgrade pip

$groups = [ordered]@{
    'Python fullstack' = 'flask','django','djangorestframework','fastapi','uvicorn','sqlalchemy','pymysql','mysql-connector-python','requests','python-dotenv','pytest'
    'Data and ML'      = 'numpy','pandas','matplotlib','seaborn','scipy','scikit-learn','jupyter','ipykernel','opencv-python','nltk'
    'Deep learning'    = 'torch','torchvision','tensorflow'
    'GenAI'            = 'transformers','datasets','sentence-transformers','langchain','langchain-community','langgraph','chromadb','faiss-cpu','openai','anthropic','streamlit','gradio'
}
foreach ($g in $groups.Keys) {
    Write-Host "`n=== pip: $g ===" -ForegroundColor Cyan
    & $vpy -m pip install $groups[$g]
    Check "pip: $g"
}
& $vpy -m ipykernel install --name lab --display-name "Lab Python"

# ---------- 5. VS Code extensions ----------
$code = "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd"
if (-not (Test-Path $code)) { $code = "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd" }
$ext = 'vscjava.vscode-java-pack','vmware.vscode-boot-dev-pack','ms-python.python','ms-python.vscode-pylance',
       'ms-toolsai.jupyter','batisteo.vscode-django','dbaeumer.vscode-eslint','esbenp.prettier-vscode',
       'Angular.ng-template','ritwickdey.LiveServer','eamodio.gitlens'
foreach ($e in $ext) { & $code --install-extension $e --force; Check "extension $e" }

# ---------- 6. MySQL server setup and test ----------
$rootPwd = 'jjcet'
$mysqld = Get-ChildItem "$env:ProgramFiles\MySQL\MySQL Server*\bin\mysqld.exe" -ErrorAction SilentlyContinue | Select-Object -Last 1

if (-not $mysqld) {
    $failed += 'MySQL Server not found'
} else {
    $bin = $mysqld.DirectoryName
    Add-MachinePath $bin
    $svc = Get-Service -Name 'MySQL*' -ErrorAction SilentlyContinue | Select-Object -First 1
    $fresh = $false

    if (-not $svc) {
        $base = (Split-Path $bin) -replace '\\','/'
        New-Item -ItemType Directory -Force C:\ProgramData\MySQLLab | Out-Null
        $ini = 'C:\ProgramData\MySQLLab\my.ini'
        "[mysqld]`r`nbasedir=`"$base`"`r`ndatadir=C:/ProgramData/MySQLLab/data`r`nport=3306`r`nbind-address=127.0.0.1" |
            Set-Content $ini -Encoding ASCII
        & $mysqld.FullName "--defaults-file=$ini" --initialize-insecure --console
        & $mysqld.FullName --install MySQLLab "--defaults-file=$ini"
        $svc = Get-Service MySQLLab
        $fresh = $true
    }
    Start-Service $svc.Name
    Start-Sleep -Seconds 15

    if ($fresh) {
        & "$bin\mysql.exe" -u root --skip-password -e "ALTER USER 'root'@'localhost' IDENTIFIED BY '$rootPwd';"
        Check 'MySQL password'
    }

    $env:MYSQL_PWD = $rootPwd
    $sql = "CREATE DATABASE IF NOT EXISTS labtest; USE labtest; " +
           "CREATE TABLE IF NOT EXISTS students(id INT PRIMARY KEY, name VARCHAR(30)); " +
           "REPLACE INTO students VALUES (1,'Test Student'); " +
           "SELECT VERSION() AS version; SELECT * FROM students;"
    Write-Host "`n=== MySQL test ===" -ForegroundColor Cyan
    & "$bin\mysql.exe" -u root -h 127.0.0.1 --table -e $sql
    Check 'MySQL test (existing server may have a different password)'
    Remove-Item Env:\MYSQL_PWD
}

# ---------- 7. Verify ----------
Write-Host "`n=== Versions ===" -ForegroundColor Cyan
git --version
java -version
mvn -version
node -v
& $vpy --version
& $code --version
& $vpy -c "import torch, tensorflow, sklearn, transformers, langchain; print('AI libraries OK')"
Check 'AI library import'

if ($failed.Count -eq 0) {
    Write-Host "`nSETUP COMPLETE" -ForegroundColor Green
} else {
    Write-Host "`nCheck these:" -ForegroundColor Yellow
    $failed | ForEach-Object { Write-Host " - $_" }
}
Write-Host "Log: C:\Lab\setup_log.txt. Restart the PC once."
Stop-Transcript
