$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$output = New-Item -ItemType Directory -Force (Join-Path $PSScriptRoot 'dist')
$path = Join-Path $output.FullName 'kavora-voxel-0.1.0.zip'
$files = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'shaders') -Recurse -File)
$files += Get-Item -LiteralPath (Join-Path $PSScriptRoot 'LICENSE'),(Join-Path $PSScriptRoot 'NOTICE')
$file = [IO.File]::Create($path)
try {
    $archive = [IO.Compression.ZipArchive]::new($file,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($entry in $files) {
            $name = $entry.FullName.Substring($PSScriptRoot.Length + 1).Replace('\','/')
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$entry.FullName,$name,[IO.Compression.CompressionLevel]::Optimal)
        }
    } finally { $archive.Dispose() }
} finally { $file.Dispose() }
Get-Item -LiteralPath $path

