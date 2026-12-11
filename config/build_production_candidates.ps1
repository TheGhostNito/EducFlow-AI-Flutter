param(
  [ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version = '0.1.3',
  [ValidateRange(1,2100000000)][int]$Compilacion = 10,
  [Parameter(Mandatory)][string]$ApkBase,
  [string]$AndroidSdk = "$env:LOCALAPPDATA/Android/Sdk"
)

$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent $PSScriptRoot
$referencia = (Resolve-Path -LiteralPath $ApkBase).Path
. (Join-Path $PSScriptRoot 'preparar_pdfium_web.ps1')

function Huella([string]$Ruta) {
  (Get-FileHash -LiteralPath $Ruta -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Fuente {
  $archivos = @(git -c core.quotepath=false ls-files --cached --others --exclude-standard -- `
    lib android web config pubspec.yaml pubspec.lock firebase.json firestore.rules `
    supabase/functions supabase/migrations supabase/production | Sort-Object -Unique)
  if ($LASTEXITCODE -ne 0 -or !$archivos) { throw 'No se pudo inventariar la fuente.' }
  foreach ($archivo in $archivos) {
    if (Test-Path -LiteralPath $archivo -PathType Leaf) { "$(Huella $archivo)  $archivo" }
  }
}

function Firma([string]$Ruta) {
  $resultado = @(& $apksigner verify --print-certs $Ruta)
  $certificado = $resultado | Select-String '^Signer #1 certificate SHA-256 digest: ([a-f0-9]{64})$'
  if ($LASTEXITCODE -ne 0 -or !$certificado) { throw "Firma inválida en $Ruta" }
  $certificado.Matches[0].Groups[1].Value
}

Push-Location $raiz
try {
  $buildTools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdk 'build-tools') -Directory |
    Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
  $apksigner = Join-Path $buildTools.FullName 'apksigner.bat'
  $aapt = Join-Path $buildTools.FullName 'aapt.exe'
  $paquete = 'com.martinrozas.eduflowai'
  $base = @(& $aapt dump badging $referencia)[0]
  if ($LASTEXITCODE -ne 0 -or $base -notmatch "^package: name='$([regex]::Escape($paquete))' versionCode='(\d+)'" -or
      $Compilacion -le [int]$Matches[1]) { throw 'El APK de referencia o el versionCode no son válidos.' }
  $versionBase = [int]$Matches[1]
  $firmaBase = Firma $referencia
  $salida = Join-Path $raiz "build/candidato-produccion-$Version-b$Compilacion"
  $pwa = Join-Path $salida 'web'
  $apk = Join-Path $salida "EducFlow-AI-$Version-b$Compilacion.apk"
  if ((Test-Path -LiteralPath $pwa) -or (Test-Path -LiteralPath $apk)) {
    throw 'Ya existen artefactos en la ruta del candidato.'
  }
  New-Item -ItemType Directory -Path $salida -Force | Out-Null
  $fuente = Join-Path $salida 'FUENTE-SHA256.txt'
  $antes = @(Fuente)
  Set-Content -LiteralPath $fuente -Value $antes -Encoding utf8NoBOM
  $argumentos = @('--release','--no-pub',"--build-name=$Version","--build-number=$Compilacion",
    '--dart-define-from-file=config/ocr_integrated_production.json')

  flutter build web @argumentos "--output=$pwa"
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo compilar la PWA.' }
  Preparar-PdfiumWeb $pwa | Out-Null
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'retirar_service_worker_web.js') `
    -Destination (Join-Path $pwa 'flutter_service_worker.js')
  $index = Join-Path $pwa 'index.html'
  $html = Get-Content -Raw -LiteralPath $index
  $html = [regex]::Replace($html, '(?s)\s*<script>\s*// Activación optativa .*?</script>', '')
  if ($html.Contains('FIREBASE_APPCHECK_DEBUG_TOKEN')) { throw 'La PWA contiene activación debug.' }
  Set-Content -LiteralPath $index -Value $html -Encoding utf8NoBOM
  $appIdWeb = '1:621346416674:web:9bb370b60d4c7a34dd027b'
  $supabase = 'ubjmdfwkjgblnjgmufpc'
  $app = Get-Content -Raw -LiteralPath (Join-Path $pwa 'main.dart.js')
  $metadatos = Get-Content -Raw -LiteralPath (Join-Path $pwa 'version.json') | ConvertFrom-Json
  if ($metadatos.version -ne $Version -or $metadatos.build_number -ne "$Compilacion" -or
      !$app.Contains($appIdWeb) -or !$app.Contains("$supabase.supabase.co") -or
      $app.Contains('oxrvksaljxcwdhkeapej') -or $app.Contains('b5e677017f65d3f5f9ce66')) {
    throw 'La versión o el entorno Web no corresponden al candidato.'
  }

  flutter build apk @argumentos --flavor production
  if ($LASTEXITCODE -ne 0) { throw 'No se pudo compilar el APK.' }
  Copy-Item -LiteralPath 'build/app/outputs/flutter-apk/app-production-release.apk' -Destination $apk
  $firma = Firma $apk
  $android = @(& $aapt dump badging $apk)[0]
  $appIdAndroid = '1:621346416674:android:ebdfb4dcdf7d41c8dd027b'
  $recursos = (& $aapt dump --values resources $apk) -join "`n"
  if ($firma -cne $firmaBase -or !$android.StartsWith("package: name='$paquete' versionCode='$Compilacion' versionName='$Version'") -or
      !$recursos.Contains($appIdAndroid) -or $recursos.Contains('3ca51a17095d2702f9ce66')) {
    throw 'El paquete, la versión, la firma o el App ID del APK no coincide.'
  }
  if (Compare-Object $antes @(Fuente)) { throw 'La fuente cambió durante la generación de los candidatos.' }

  $webArchivos = @(Get-ChildItem -LiteralPath $pwa -File -Recurse | Sort-Object FullName)
  $webArchivos | ForEach-Object { "$(Huella $_.FullName)  $($_.FullName.Substring($pwa.Length + 1).Replace('\','/'))" } |
    Set-Content -LiteralPath (Join-Path $salida 'PWA-SHA256.txt') -Encoding utf8NoBOM
  $zip = Join-Path $salida "EducFlow-AI-PWA-$Version-b$Compilacion.zip"
  [IO.Compression.ZipFile]::CreateFromDirectory($pwa, $zip)
  [ordered]@{
    version = "$Version+$Compilacion"
    gitHead = git rev-parse HEAD
    fuenteSha256 = Huella $fuente
    firebase = 'educflow-ai'
    supabase = $supabase
    android = @{ paquete = $paquete; appId = $appIdAndroid; certificadoSha256 = $firma;
      sha256 = Huella $apk; versionCodeBase = $versionBase; apkBaseSha256 = Huella $referencia }
    web = @{ origen = 'https://educflow-ai.web.app'; appId = $appIdWeb; sha256 = Huella $zip;
      archivosSha256 = Huella (Join-Path $salida 'PWA-SHA256.txt') }
  } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $salida 'manifiesto.json') -Encoding utf8NoBOM
} finally {
  Pop-Location
}
