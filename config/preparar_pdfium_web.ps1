function Preparar-PdfiumWeb([string]$Salida) {
  $pdfium = Join-Path $Salida 'assets/packages/pdfrx/assets'
  $clientePdf = Join-Path $pdfium 'pdfium_client.js'
  $workerPdf = Join-Path $pdfium 'pdfium_worker.js'
  $wasmPdf = Join-Path $pdfium 'pdfium.wasm'
  $inicioBlob = 'new Worker(globalThis.pdfiumWasmWorkerUrl)'
  $cliente = Get-Content -LiteralPath $clientePdf -Raw
  if (!$cliente.Contains($inicioBlob) -or !(Test-Path -LiteralPath $wasmPdf -PathType Leaf)) {
    throw 'Los recursos PDFium no corresponden a la versión fijada.'
  }
  $cliente = $cliente.Replace($inicioBlob, 'new Worker(new URL("pdfium_worker.js", import.meta.url))')
  $worker = Get-Content -LiteralPath $workerPdf -Raw
  $urlPdfium = 'const pdfiumWasmUrl = new URL("pdfium.wasm", self.location.href).href;'
  Set-Content -LiteralPath $clientePdf -Value $cliente -Encoding utf8NoBOM
  Set-Content -LiteralPath $workerPdf -Value "$urlPdfium`n$worker" -Encoding utf8NoBOM
  Get-FileHash -LiteralPath $clientePdf,$workerPdf,$wasmPdf -Algorithm SHA256
}
