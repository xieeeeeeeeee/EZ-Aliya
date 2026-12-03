$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, WindowsBase
$root = Split-Path -Parent $PSScriptRoot
[xml]$svg = Get-Content -LiteralPath (Join-Path $root 'assets/icons/chatgpt-pink.svg') -Raw
$pathData = $svg.svg.path.d
$res = Join-Path $root 'android/app/src/main/res'
$foreground = @"
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="108" android:viewportHeight="108">
    <group android:scaleX="2.75" android:scaleY="2.75"
        android:translateX="21" android:translateY="21">
        <path android:fillColor="#F48FB1" android:pathData="$pathData" />
    </group>
</vector>
"@
[IO.File]::WriteAllText((Join-Path $res 'drawable/launcher_foreground.xml'), $foreground)
$geometry = [Windows.Media.Geometry]::Parse($pathData)
$background = [Windows.Media.BrushConverter]::new().ConvertFromString('#FFFFFF')
$pink = [Windows.Media.BrushConverter]::new().ConvertFromString('#F48FB1')
function Render-Icon([int]$size, [string]$output) {
    $visual = [Windows.Media.DrawingVisual]::new()
    $drawing = $visual.RenderOpen()
    $drawing.DrawRectangle($background, $null, [Windows.Rect]::new(0,0,$size,$size))
    $scale = $size / 108.0
    $drawing.PushTransform([Windows.Media.TranslateTransform]::new(21*$scale,21*$scale))
    $drawing.PushTransform([Windows.Media.ScaleTransform]::new(2.75*$scale,2.75*$scale))
    $drawing.DrawGeometry($pink, $null, $geometry)
    $drawing.Pop()
    $drawing.Pop()
    $drawing.Close()
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new($size,$size,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create($output)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
}
@{mdpi=48;hdpi=72;xhdpi=96;xxhdpi=144;xxxhdpi=192}.GetEnumerator() | ForEach-Object {
    Render-Icon $_.Value (Join-Path $res "mipmap-$($_.Key)/ic_launcher.png")
}
Render-Icon 1024 (Join-Path $root 'assets/icons/codex-icon-preview.png')
