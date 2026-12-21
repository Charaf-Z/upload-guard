# Local service: gives Chrome the extension and writes the upload log.
# Runs as SYSTEM from the "UploadGuard" scheduled task. Listens on this PC only.
$ErrorActionPreference = 'Stop'
$prefix = 'http://127.0.0.1:47821/'
$id     = (Get-Content (Join-Path $PSScriptRoot 'extension-id.txt') -Raw).Trim()
$logDir = Join-Path $PSScriptRoot 'logs'
$log    = Join-Path $logDir 'uploads.jsonl'
$maxBody = 65536

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($prefix)
$listener.Start()

function Send-File($res, $name, $type) {
    $bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $name))
    $res.ContentType = $type
    $res.ContentLength64 = $bytes.Length
    $res.OutputStream.Write($bytes, 0, $bytes.Length)
}

while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    $req = $ctx.Request
    $res = $ctx.Response
    try {
        $route = $req.HttpMethod + ' ' + $req.Url.AbsolutePath
        if ($route -eq 'GET /update.xml') {
            Send-File $res 'update.xml' 'text/xml'
        }
        elseif ($route -eq 'GET /upload-guard.crx') {
            Send-File $res 'upload-guard.crx' 'application/x-chrome-extension'
        }
        elseif ($route -eq 'POST /log') {
            # Only our extension may write; web pages cannot fake this header.
            if ($req.Headers['Origin'] -ne "chrome-extension://$id") { $res.StatusCode = 403 }
            elseif ($req.ContentLength64 -lt 1 -or $req.ContentLength64 -gt $maxBody) { $res.StatusCode = 413 }
            else {
                $reader = New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)
                $e = $reader.ReadToEnd() | ConvertFrom-Json
                $line = [ordered]@{
                    time   = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
                    action = $e.action
                    via    = $e.via
                    site   = $e.site
                    page   = $e.page
                    files  = @($e.files)
                    reason = $e.reason
                } | ConvertTo-Json -Compress
                [IO.File]::AppendAllText($log, $line + [Environment]::NewLine)
                $res.StatusCode = 204
            }
        }
        else { $res.StatusCode = 404 }
    }
    catch {
        try { $res.StatusCode = 500 } catch {}
        try { [IO.File]::AppendAllText((Join-Path $logDir 'errors.txt'), "$(Get-Date -Format s) $_" + [Environment]::NewLine) } catch {}
    }
    finally { try { $res.Close() } catch {} }
}
