# Compares the real WPF material visuals over the same media and blend settings.
# The window is never shown and no desktop pixels or user media are read.
#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    throw 'Run with Windows PowerShell 5.1 and -STA.'
}
Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/PrismWallpaper.ps1')

$width = 384
$height = 216
$bounds = [Windows.Rect]::new(0,0,$width,$height)
$size = [Windows.Size]::new($width,$height)
Add-Type -TypeDefinition @'
using System;
public static class PrismMaterialPixels {
    // Return the mean RGB delta, percentage with a 3-level change in any channel, and peak.
    public static double[] Difference(byte[] first, byte[] second) {
        if (first.Length != second.Length) throw new ArgumentException("Frame dimensions differ.");
        int changed = 0, peak = 0;
        long sum = 0;
        for (int i = 0; i < first.Length; i += 4) {
            int local = 0;
            for (int channel = 0; channel < 3; ++channel) {
                int delta = Math.Abs(first[i + channel] - second[i + channel]);
                sum += delta;
                local = Math.Max(local, delta);
            }
            if (local >= 3) ++changed;
            peak = Math.Max(peak, local);
        }
        int count = first.Length / 4;
        return new double[] { (double)sum / (count * 3), changed * 100.0 / count, peak };
    }
}
'@

function Get-VisualPixels($Visual, [switch]$Blend) {
    $image = [Windows.Media.Imaging.RenderTargetBitmap]::new($width,$height,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $image.Render($Visual)
    if ($Blend) {
        $layer = [Windows.Media.DrawingVisual]::new()
        $dc = $layer.RenderOpen()
        $dc.DrawRectangle([Windows.Media.Brushes]::DimGray, $null, $bounds)
        $dc.PushOpacity(0.20)
        $dc.DrawImage($image, $bounds)
        $dc.Pop()
        $dc.Close()
        $image = [Windows.Media.Imaging.RenderTargetBitmap]::new($width,$height,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $image.Render($layer)
    }
    $buffer = [byte[]]::new($width * $height * 4)
    $image.CopyPixels($buffer, $width * 4, 0)
    return ,$buffer
}

$wall = New-PrismWallpaper
try {
    # A fixed, full-frame background with highlights, midtones and a dark foreground.
    $source = [Windows.Markup.XamlReader]::Parse(@'
<DrawingImage xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
  <DrawingImage.Drawing><DrawingGroup>
    <GeometryDrawing Geometry="M0,0 H384 V216 H0 Z">
      <GeometryDrawing.Brush><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.8">
        <GradientStop Offset="0" Color="#344B83"/><GradientStop Offset="0.52" Color="#E9AB78"/>
        <GradientStop Offset="0.8" Color="#D3DCCD"/><GradientStop Offset="1" Color="#508184"/>
      </LinearGradientBrush></GeometryDrawing.Brush>
    </GeometryDrawing>
    <GeometryDrawing Brush="#ECDBAE" Geometry="M258,33 A24,24 0 1 1 257.9,33 Z"/>
    <GeometryDrawing Brush="#416C77" Geometry="M0,163 L67,94 103,130 149,76 219,143 285,112 384,151 V216 H0 Z"/>
    <GeometryDrawing Brush="#233E4D" Geometry="M0,183 Q72,124 143,172 T284,166 L384,137 V216 H0 Z"/>
  </DrawingGroup></DrawingImage.Drawing>
</DrawingImage>
'@)
    $source.Freeze()
    $wall.Aurora.Visibility = 'Collapsed'
    $wall.Picture.Visibility = 'Visible'
    $wall.Picture.Source = $source
    $wall.Mode = 'Image'
    Set-PrismWallpaperBlur -Wallpaper $wall -Radius 7
    $effect = $wall.Canvas.Effect
    $surface = $wall.Window.Content
    $surface.Measure($size)
    $surface.Arrange($bounds)
    $surface.UpdateLayout()
    $media = Get-VisualPixels $wall.Canvas
    $baseline = Get-VisualPixels $surface -Blend
    $frames = [ordered]@{ classic = $baseline }

    foreach ($id in 'frost','prism','smoke','fluted','classic') {
        Set-PrismGlassMaterial -Wallpaper $wall -Material $id
        $surface.UpdateLayout()
        if ($wall.Material -ne $id -or $wall.Mode -ne 'Image' -or $surface.IsHitTestVisible -or
            $wall.Picture.Source -ne $source -or $wall.Canvas.Effect -ne $effect -or $effect.Radius -ne 7) {
            throw "Selecting $id changed the source, wallpaper blur, or input behavior."
        }
        if ([PrismMaterialPixels]::Difference($media, (Get-VisualPixels $wall.Canvas))[2] -ne 0) {
            throw "Selecting $id changed the media pixels before composition."
        }
        $frame = Get-VisualPixels $surface -Blend
        if ($id -eq 'classic') {
            if ([PrismMaterialPixels]::Difference($baseline, $frame)[2] -ne 0) {
                throw 'Restoring classic did not reproduce the initial frame.'
            }
        } else {
            foreach ($name in $frames.Keys) {
                $delta = [PrismMaterialPixels]::Difference($frames[$name], $frame)
                if ($delta[1] -lt 1 -or $delta[2] -lt 4) {
                    throw ("Materials {0}/{1} are visually indistinguishable at 20% strength ({2:N2}% changed, peak {3})." -f $name,$id,$delta[1],$delta[2])
                }
                Write-Output ('{0}/{1}: {2:N1}% changed, mean RGB delta {3:N2}, peak {4}.' -f $name,$id,$delta[1],$delta[0],$delta[2])
            }
            $frames[$id] = $frame
        }
    }
} finally {
    Close-PrismWallpaper -Wallpaper $wall
}
'PASS: all five rendered materials differ at 20% strength, preserve media and restore the original frame.'
