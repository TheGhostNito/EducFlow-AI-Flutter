param(
  [string]$ConfiguracionLocal = (Join-Path $PSScriptRoot 'android_testing.local.json'),
  [switch]$PrepararSinServir,
  [ValidatePattern('^testing-pwa-[a-z0-9]+(?:-[a-z0-9]+)*$')]
  [string]$NombreSalida,
  [ValidateRange(1, 2100000000)]
  [int]$NumeroCompilacion
)

$ErrorActionPreference = 'Stop'
$perfil = Join-Path $PSScriptRoot 'web_testing.json'
$local = Get-Content -LiteralPath $ConfiguracionLocal -Raw | ConvertFrom-Json
$destino = 'https://oxrvksaljxcwdhkeapej.supabase.co'
if ($local.EDUFLOW_APP_ENVIRONMENT -cne 'testing' -or
    $local.EDUFLOW_SUPABASE_URL -cne $destino -or
    $local.EDUFLOW_SUPABASE_PUBLISHABLE_KEY -cnotmatch '^sb_publishable_[a-zA-Z0-9_-]+$') {
  throw 'La configuración local debe declarar el proyecto de Supabase Testing y su clave publicable.'
}

$raiz = Split-Path -Parent $PSScriptRoot
$carpeta = if ($NombreSalida) { $NombreSalida } elseif ($PrepararSinServir) {
  'testing-pwa-candidato'
} else { 'testing-pwa' }
$salida = Join-Path (Join-Path $raiz 'build') $carpeta
if ($NombreSalida -and (Test-Path -LiteralPath $salida)) {
  throw 'La salida de Testing indicada ya existe.'
}
$archivoJs = Join-Path $salida 'main.dart.js'
$archivosTexto = @('main.dart.js', 'flutter_bootstrap.js', 'index.html', 'manifest.json')
$marcasProduccion = @(
  'ubjmdfwkjgblnjgmufpc.supabase.co', '621346416674:web:',
  'educflow-ai.firebaseapp.com', 'educflow-ai.firebasestorage.app',
  'AIzaSyDOtgnZS3tX4tfus_6Tb3ZAou9BjIimPes', 'sb_publishable_DmUj02VfZSkZOzoR11oq5A_TumX6rfA'
)

Push-Location $raiz
try {
  $argumentos = @(
    'build', 'web', '--release', '--no-pub', '--target', 'lib/main_web_testing.dart',
    '--pwa-strategy=none',
    "--output=$salida", "--dart-define-from-file=$perfil",
    "--dart-define=EDUFLOW_SUPABASE_PUBLISHABLE_KEY=$($local.EDUFLOW_SUPABASE_PUBLISHABLE_KEY)"
  )
  if ($PSBoundParameters.ContainsKey('NumeroCompilacion')) {
    $argumentos += "--build-number=$NumeroCompilacion"
  }
  flutter @argumentos
  if ($LASTEXITCODE -ne 0) { throw 'Falló la compilación Web Testing.' }

  # PDFium conserva su motor y recursos, pero inicia el worker desde el mismo origen.
  . (Join-Path $PSScriptRoot 'preparar_pdfium_web.ps1')
  Preparar-PdfiumWeb $salida

  $app = Get-Content -LiteralPath $archivoJs -Raw
  if (!$app.Contains($destino) -or !$app.Contains('1:495312343955:web:b5e677017f65d3f5f9ce66')) {
    throw 'El artefacto no contiene ambos identificadores de Testing.'
  }
  if ($PSBoundParameters.ContainsKey('NumeroCompilacion')) {
    $versionPwa = Get-Content -LiteralPath (Join-Path $salida 'version.json') -Raw | ConvertFrom-Json
    if ($versionPwa.build_number -ne "$NumeroCompilacion") {
      throw 'El número de compilación de la PWA no coincide con el solicitado.'
    }
  }
  foreach ($nombre in $archivosTexto) {
    $artefacto = Join-Path $salida $nombre
    $contenido = Get-Content -LiteralPath $artefacto -Raw
    foreach ($marca in $marcasProduccion) {
      if ($contenido.Contains($marca)) {
        throw "El artefacto $nombre contiene una configuración de Producción."
      }
    }
  }

  # Aísla también las conexiones iniciadas por scripts en el navegador.
  $index = Join-Path $salida 'index.html'
  $html = Get-Content -LiteralPath $index -Raw
  $csp = '<meta http-equiv="Content-Security-Policy" content="connect-src ''self'' https://oxrvksaljxcwdhkeapej.supabase.co wss://oxrvksaljxcwdhkeapej.supabase.co https://eduflow-ai-testing.firebaseapp.com https://*.googleapis.com https://www.gstatic.com https://fonts.gstatic.com">'
  $html = $html.Replace('<head>', "<head>$([Environment]::NewLine)  $csp")
  $html = $html.Replace('<title>EducFlow AI</title>', '<title>EducFlow AI · Testing</title>')
  $html = $html.Replace('name="apple-mobile-web-app-title" content="EducFlow AI"',
    'name="apple-mobile-web-app-title" content="EducFlow Testing"')
  Set-Content -LiteralPath $index -Value $html -Encoding UTF8
  $manifiesto = Join-Path $salida 'manifest.json'
  $manifest = Get-Content -LiteralPath $manifiesto -Raw | ConvertFrom-Json
  $manifest.name = 'EducFlow AI · Testing'
  $manifest.short_name = 'EducFlow Testing'
  $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifiesto -Encoding UTF8
  Get-FileHash -LiteralPath $archivoJs,$index,$manifiesto -Algorithm SHA256
} finally {
  Pop-Location
}
