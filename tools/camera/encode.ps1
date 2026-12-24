param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [string[]]$Lenses = @("imx890", "imx581", "imx709", "s5k3p9")
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName PresentationCore
$folder = (Resolve-Path -LiteralPath $Dir).Path
function Write-SensorJpeg($Frame, $Destination, $Quality) {
    $encoder = [System.Windows.Media.Imaging.JpegBitmapEncoder]::new()
    $encoder.QualityLevel = $Quality
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($Frame))
    $stream = [System.IO.File]::Create($Destination)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
    $check = [System.IO.File]::OpenRead($Destination)
    try {
        $dec = [System.Windows.Media.Imaging.JpegBitmapDecoder]::new($check, 0, 1)
        if ($dec.Frames[0].PixelWidth -ne $Frame.PixelWidth -or $dec.Frames[0].PixelHeight -ne $Frame.PixelHeight) { throw "JPEG size" }
    } finally { $check.Dispose() }
    Write-Output "$([System.IO.Path]::GetFileName($Destination)) $($Frame.PixelWidth)x$($Frame.PixelHeight)"
}
foreach ($lens in $Lenses) {
    $stem = Join-Path $folder $lens
    $w, $h = ([System.IO.File]::ReadAllText("$stem.dim").Trim() -split ' ') -as [int[]]
    $bytes = [System.IO.File]::ReadAllBytes("$stem.rgb")
    if ($bytes.Length -ne 3 * $w * $h) { throw 'buffer mismatch' }
    $bmp = [System.Windows.Media.Imaging.BitmapSource]::Create($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Rgb24, $null, $bytes, 3 * $w)
    Write-SensorJpeg $bmp "$stem.jpg" 96
    $scale = 960 / [Math]::Max($w, $h)
    $thumb = [System.Windows.Media.Imaging.TransformedBitmap]::new($bmp, [System.Windows.Media.ScaleTransform]::new($scale, $scale))
    Write-SensorJpeg $thumb "$stem-preview.jpg" 92
}
