# DLSS 5 Deploy - game gallery & installer
# Lives in C:\Program Files (x86)\DLSS 5 Deploy.

# ---- self-elevate (needed to write into Program Files and into some game folders) ----
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    # relaunch elevated without a console window (conhost --headless also bypasses Windows Terminal)
    Start-Process "$env:SystemRoot\System32\conhost.exe" -Verb RunAs -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# The app runs without a console window, so any fatal error is shown in a dialog (and logged) instead of vanishing
trap {
    $msg = "DLSS 5 Deploy hit an error and has to close:`n`n$($_.Exception.Message)`n`n$($_.InvocationInfo.PositionMessage)"
    try { Add-Content -LiteralPath (Join-Path $PSScriptRoot 'install.log') -Value ("{0}  FATAL: {1}" -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $_.Exception.Message) } catch { }
    [void][Windows.Forms.MessageBox]::Show($msg, 'DLSS 5 Deploy', 'OK', 'Error')
    exit 1
}
. (Join-Path $PSScriptRoot 'Core.ps1')
. (Join-Path $PSScriptRoot 'Scanner.ps1')
. (Join-Path $PSScriptRoot 'Mods.ps1')
Limit-Log
$script:ModCatalog = @(Get-ModCatalog)
try { $null = Initialize-StandardProfiles } catch { Write-Log "PROFILES: could not create standard profiles: $($_.Exception.Message)" }

# ================= theme =================
function C([string]$hex) { [Drawing.ColorTranslator]::FromHtml($hex) }
$cBg = C '#080B10'; $cPanel = C '#12171F'; $cCard = C '#1B222C'; $cCard2 = C '#232B38'; $cHover = C '#171D26'; $cStroke = C '#262E3B'; $cBorderLight = C '#56647D'
# accent = green (ready / primary buttons); installed games use cyan
$cAccent = C '#6CC10A'; $cGreen = C '#35D0F2'; $cWarn = C '#F2B544'; $cText = C '#F0F4F9'; $cMuted = C '#9AA7B6'
$fUI    = New-Object Drawing.Font('Segoe UI', 10)
$fSmall = New-Object Drawing.Font('Segoe UI', 9)
$fBold  = New-Object Drawing.Font('Segoe UI Semibold', 10)
$fBig   = New-Object Drawing.Font('Segoe UI Semibold', 16)
$fTitle = New-Object Drawing.Font('Segoe UI Semibold', 18)
$fLetter= New-Object Drawing.Font('Segoe UI Semibold', 34)

function New-RoundPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath; $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}
function New-Btn([string]$text, [int]$w, [bool]$accent) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.Width = $w; $b.Height = 38; $b.FlatStyle = 'Flat'; $b.Cursor = [Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.BorderSize = 0; $b.Font = $fBold; $b.Margin = New-Object Windows.Forms.Padding(8, 0, 0, 0)
    $b.UseVisualStyleBackColor = $false
    if ($accent) { $b.Tag = @{ n = (C '#6CC10A'); h = (C '#84D820'); t = (C '#0B1405'); over = $false } }
    else         { $b.Tag = @{ n = (C '#232B38'); h = (C '#2D3747'); t = (C '#F0F4F9'); over = $false } }
    $b.ForeColor = $b.Tag.t
    $b.add_MouseEnter({ $this.Tag.over = $true; $this.Invalidate() })
    $b.add_MouseLeave({ $this.Tag.over = $false; $this.Invalidate() })
    $b.add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $pc = if ($s.Parent) { $s.Parent.BackColor } else { $script:cPanel }
        $g.Clear($pc)
        $col = if ($s.Tag.over) { $s.Tag.h } else { $s.Tag.n }
        $tc = $s.Tag.t
        if (-not $s.Enabled) { $col = $script:cCard; $tc = $script:cMuted }
        $path = New-RoundPath 0 0 ($s.Width - 1) ($s.Height - 1) 10
        $br = New-Object Drawing.SolidBrush $col
        $g.FillPath($br, $path); $br.Dispose(); $path.Dispose()
        $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $tb = New-Object Drawing.SolidBrush $tc
        $g.TextRenderingHint = 'ClearTypeGridFit'
        $g.DrawString($s.Text, $s.Font, $tb, (New-Object Drawing.RectangleF 0, 0, $s.Width, $s.Height), $sf)
        $tb.Dispose(); $sf.Dispose()
    })
    return $b
}
function New-Card($inner, [int]$pad) {
    $c = New-Object Windows.Forms.Panel
    $c.Dock = 'Fill'; $c.BackColor = $cBg; $c.Padding = New-Object Windows.Forms.Padding($pad); $c.Margin = New-Object Windows.Forms.Padding(0)
    Set-DoubleBuffered $c
    $c.add_Paint({ param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $path = New-RoundPath 0 0 ($s.Width - 1) ($s.Height - 1) 16
        $br = New-Object Drawing.SolidBrush $script:cPanel
        $g.FillPath($br, $path); $br.Dispose(); $path.Dispose() })
    $c.add_Resize({ $this.Invalidate() })
    $inner.Dock = 'Fill'; $c.Controls.Add($inner)
    return $c
}
# ---- native helpers (two plain Windows API declarations: window title-bar colour and list icon spacing) ----
$script:Native = $null
function Initialize-Native {
    if ($script:Native) { return }
    try {
        if (-not ('DlssNative' -as [type])) {
            Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DlssNative {
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool ChangeWindowMessageFilterEx(IntPtr hWnd, uint msg, uint action, IntPtr info);
}
'@
        }
        $script:Native = [DlssNative]
    } catch { $script:Native = $null }
}
function Set-DwmAttr($h, [int]$attr, [int]$value) {
    try { $v = $value; [void][DlssNative]::DwmSetWindowAttribute([IntPtr]$h, $attr, [ref]$v, 4) } catch { }
}
function Enable-ElevatedDrop($h) {
    # The app runs as administrator; Windows blocks drag-and-drop from a normal Explorer window unless these messages are allowed
    Initialize-Native
    if (-not $script:Native) { return }
    foreach ($m in 0x233, 0x49, 0x4A) { try { [void][DlssNative]::ChangeWindowMessageFilterEx([IntPtr]$h, [uint32]$m, [uint32]1, [IntPtr]::Zero) } catch { } }
}
function ConvertTo-ColorRef($c) { return ([int]$c.R -bor ([int]$c.G -shl 8) -bor ([int]$c.B -shl 16)) }
function Set-DwmDark($f) {
    Initialize-Native
    if (-not $script:Native) { return }
    $h = $f.Handle
    Set-DwmAttr $h 20 1                                   # dark title bar (stays dark when inactive)
    Set-DwmAttr $h 35 (ConvertTo-ColorRef $script:cBg)   # caption colour (Windows 11)
    Set-DwmAttr $h 34 (ConvertTo-ColorRef $script:cBg)   # border colour
    Set-DwmAttr $h 36 (ConvertTo-ColorRef $script:cText)    # caption text
    Set-DwmAttr $h 33 2                                   # rounded corners
    Enable-ElevatedDrop $h
}
function Set-DarkTitle($f, [bool]$dialog = $false) {
    $f.add_HandleCreated({ param($s, $e) Set-DwmDark $s })
    if ($dialog) {
        # pop-up windows: lighter surface + a light border so they stand out from the main window
        $f.add_HandleCreated({ param($s, $e) Set-DwmAttr $s.Handle 34 (ConvertTo-ColorRef $script:cBorderLight) })
        $f.add_Paint({ param($s, $e)
            $pn = New-Object Drawing.Pen $script:cBorderLight, 3
            $e.Graphics.DrawRectangle($pn, 0, 0, ($s.ClientSize.Width - 1), ($s.ClientSize.Height - 1)); $pn.Dispose() })
        $f.add_Resize({ $this.Invalidate() })
    }
}
function Set-IconSpacing($lv, [int]$cx, [int]$cy) {
    Initialize-Native
    if (-not $script:Native -or -not $lv.IsHandleCreated) { return }
    try { [void][DlssNative]::SendMessage([IntPtr]$lv.Handle, 0x1035, [IntPtr]0, [IntPtr]($cx -bor ($cy -shl 16))) } catch { }
}
function New-Lbl([string]$text, $font, $color, [int]$maxW) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text; $l.Font = $font; $l.ForeColor = $color; $l.AutoSize = $true; $l.BackColor = [Drawing.Color]::Transparent
    if ($maxW -gt 0) { $l.MaximumSize = New-Object Drawing.Size($maxW, 0) }
    return $l
}
function Set-DoubleBuffered($control) {
    $prop = [Windows.Forms.Control].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance')
    $prop.SetValue($control, $true, $null)
}

# ================= tiles =================
$script:TileCache = @{}

function New-Tile([string]$iconPath, [string]$coverPath, [string]$state, [string]$name, [bool]$risky = $false) {
    $W = 140; $H = 200
    $bmp = New-Object Drawing.Bitmap $W, $H
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'; $g.TextRenderingHint = 'ClearTypeGridFit'
    $g.Clear($cBg)
    $r = 22; $x = 4; $y = 4; $w = $W - 8; $h = $H - 8
    $path = New-Object Drawing.Drawing2D.GraphicsPath
    $path.AddArc($x, $y, $r, $r, 180, 90); $path.AddArc($x + $w - $r, $y, $r, $r, 270, 90)
    $path.AddArc($x + $w - $r, $y + $h - $r, $r, $r, 0, 90); $path.AddArc($x, $y + $h - $r, $r, $r, 90, 90); $path.CloseFigure()
    $brush = New-Object Drawing.SolidBrush $cCard
    $g.FillPath($brush, $path); $brush.Dispose()
    $drawn = $false
    if ($coverPath -and (Test-Path -LiteralPath $coverPath)) {
        try {
            $img = New-Object Drawing.Bitmap $coverPath
            $g.SetClip($path); $g.DrawImage($img, (New-Object Drawing.Rectangle $x, $y, $w, $h)); $g.ResetClip()
            $img.Dispose(); $drawn = $true
        } catch { }
    }
    if (-not $drawn -and $iconPath -and (Test-Path -LiteralPath $iconPath)) {
        try {
            $img = New-Object Drawing.Bitmap $iconPath
            $g.DrawImage($img, (New-Object Drawing.Rectangle 30, 56, 80, 80)); $img.Dispose(); $drawn = $true
        } catch { }
    }
    if (-not $drawn) {
        $letter = if ($name) { $name.Substring(0, 1).ToUpper() } else { '?' }
        $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $brush = New-Object Drawing.SolidBrush $cMuted
        $g.DrawString($letter, $fLetter, $brush, (New-Object Drawing.RectangleF 4, 4, ($W - 8), ($H - 8)), $sf)
        $brush.Dispose(); $sf.Dispose()
    }
    $col = switch ($state) { 'installed' { $cGreen } 'ready' { $cAccent } 'noprofile' { $cWarn } default { $cMuted } }
    $b1 = New-Object Drawing.SolidBrush $cBg; $b2 = New-Object Drawing.SolidBrush $col
    $g.FillEllipse($b1, ($W - 34), ($H - 34), 26, 26)
    $g.FillEllipse($b2, ($W - 30), ($H - 30), 18, 18)
    if ($risky) {
        # red "!" badge: multiplayer / anti-cheat ban risk
        $rb = New-Object Drawing.SolidBrush (C '#E5484D'); $ring = New-Object Drawing.SolidBrush $cBg
        $g.FillEllipse($ring, 8, 8, 30, 30); $g.FillEllipse($rb, 11, 11, 24, 24)
        $sf2 = New-Object Drawing.StringFormat; $sf2.Alignment = 'Center'; $sf2.LineAlignment = 'Center'
        $g.DrawString('!', $fBold, [Drawing.Brushes]::White, (New-Object Drawing.RectangleF 11, 11, 24, 24), $sf2)
        $rb.Dispose(); $ring.Dispose(); $sf2.Dispose()
    }
    $b1.Dispose(); $b2.Dispose(); $path.Dispose(); $g.Dispose()
    return $bmp
}

function Get-Tile($g, [string]$state, [bool]$risky) {
    $k = '{0}|{1}|{2}|{3}|{4}' -f $g.dir, $state, $g.cover, $g.icon, $risky
    if (-not $script:TileCache.ContainsKey($k)) { $script:TileCache[$k] = New-Tile $g.icon $g.cover $state $g.name $risky }
    return $script:TileCache[$k]
}

# ================= state =================
$script:Games = @(Get-Games)
$script:Sel = $null

function Get-GameDlssDirs($g) {
    $d = @($g.dlssDirs | Where-Object { $_ })
    if (-not $d.Count -and $g.dlssPath) {
        $p = Split-Path $g.dlssPath -Parent
        if ($p -ine (Format-Dir $g.installDir)) { $d = @($p) }     # entries scanned by older versions
    }
    return $d
}

function Get-State($g, $instMap, $profiles) {
    if ($instMap.ContainsKey((Format-Dir $g.installDir).ToLower())) { return 'installed' }
    $best = Get-BestProfile $g $profiles
    if ($best) { if ($profiles -contains $best) { return 'ready' } else { return 'noprofile' } }
    return 'unsupported'
}

# ================= main window (sidebar + views, modelled on DLSS 5 Swapper's layout) =================
$form = New-Object Windows.Forms.Form; Set-DarkTitle $form
$form.Text = "DLSS 5 Deploy  $AppVersion"; $form.Size = New-Object Drawing.Size(1360, 860); $form.MinimumSize = New-Object Drawing.Size(1120, 700)
$form.StartPosition = 'CenterScreen'; $form.BackColor = $cBg; $form.ForeColor = $cText; $form.Font = $fUI
$icoPath = Join-Path $AppDir 'app.ico'
if (Test-Path -LiteralPath $icoPath) { try { $form.Icon = New-Object Drawing.Icon($icoPath) } catch { } }

$fHead = New-Object Drawing.Font('Segoe UI Semibold', 13)
$script:Views = @{}; $script:NavBtns = @{}
$script:StatusInfo = @{ text = 'Ready'; sub = ''; frac = 0.0 }

$root = New-Object Windows.Forms.TableLayoutPanel
$root.Dock = 'Fill'; $root.ColumnCount = 2; $root.RowCount = 1; $root.BackColor = $cBg
$root.Padding = New-Object Windows.Forms.Padding(14); $root.Margin = New-Object Windows.Forms.Padding(0)
[void]$root.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 262)))
[void]$root.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
[void]$root.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
$form.Controls.Add($root)

function New-SecHead([string]$title, $btn) {
    $t = New-Object Windows.Forms.TableLayoutPanel
    $t.Dock = 'Fill'; $t.ColumnCount = 2; $t.RowCount = 1; $t.BackColor = $cBg; $t.Margin = New-Object Windows.Forms.Padding(0)
    [void]$t.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
    [void]$t.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    $l = New-Lbl $title $fHead $cText 0; $l.Margin = New-Object Windows.Forms.Padding(4, 12, 0, 0)
    $t.Controls.Add($l, 0, 0)
    if ($btn) { $btn.Margin = New-Object Windows.Forms.Padding(0, 6, 4, 0); $t.Controls.Add($btn, 1, 0) }
    return $t
}

function Add-View([string]$name, $panel) {
    $panel.Dock = 'Fill'; $panel.BackColor = $cBg; $panel.Visible = $false; $panel.Margin = New-Object Windows.Forms.Padding(0)
    $script:Main.Controls.Add($panel); $script:Views[$name] = $panel
}

function Show-NavIcon($g, [string]$kind, [float]$x, [float]$y, $pen) {
    switch ($kind) {
        'home' {
            $g.DrawLines($pen, [Drawing.PointF[]]@((New-Object Drawing.PointF $x, ($y + 10)), (New-Object Drawing.PointF ($x + 10), ($y + 2)), (New-Object Drawing.PointF ($x + 20), ($y + 10))))
            $g.DrawRectangle($pen, ($x + 3), ($y + 9), 14, 10)
        }
        'games' {
            $p = New-RoundPath $x ($y + 4) 20 13 6; $g.DrawPath($pen, $p); $p.Dispose()
            $g.DrawLine($pen, ($x + 5), ($y + 10), ($x + 5), ($y + 14)); $g.DrawLine($pen, ($x + 3), ($y + 12), ($x + 7), ($y + 12))
            $g.DrawEllipse($pen, ($x + 13), ($y + 9), 2, 2); $g.DrawEllipse($pen, ($x + 16), ($y + 12), 2, 2)
        }
        'addons' {
            $g.DrawRectangle($pen, ($x + 3), ($y + 6), 14, 13); $g.DrawEllipse($pen, ($x + 7), $y, 6, 6); $g.DrawEllipse($pen, ($x + 15), ($y + 9), 6, 6)
        }
        'history' {
            $g.DrawArc($pen, $x, $y, 20, 20, -60, 300)
            $g.DrawLine($pen, ($x + 10), ($y + 5), ($x + 10), ($y + 10)); $g.DrawLine($pen, ($x + 10), ($y + 10), ($x + 14), ($y + 12))
        }
        'settings' {
            $g.DrawEllipse($pen, ($x + 6), ($y + 6), 8, 8); $g.DrawEllipse($pen, $x, $y, 20, 20)
        }
        'about' {
            $g.DrawEllipse($pen, $x, $y, 20, 20); $g.DrawLine($pen, ($x + 10), ($y + 9), ($x + 10), ($y + 15)); $g.DrawEllipse($pen, ($x + 9.5), ($y + 5), 1, 1)
        }
    }
}

function New-NavBtn([string]$text, [string]$icon, [string]$view) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.Size = New-Object Drawing.Size(224, 46); $b.FlatStyle = 'Flat'; $b.Cursor = [Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.BorderSize = 0; $b.UseVisualStyleBackColor = $false; $b.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
    $b.Tag = @{ icon = $icon; view = $view; active = $false; over = $false }
    $b.add_MouseEnter({ $this.Tag.over = $true; $this.Invalidate() })
    $b.add_MouseLeave({ $this.Tag.over = $false; $this.Invalidate() })
    $b.add_Click({ Show-View $this.Tag.view })
    $b.add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($script:cPanel)
        $act = $s.Tag.active
        if ($act -or $s.Tag.over) {
            $path = New-RoundPath 0 0 ($s.Width - 1) ($s.Height - 1) 13
            $br = New-Object Drawing.SolidBrush $(if ($act) { $script:cCard } else { $script:cHover })
            $g.FillPath($br, $path); $br.Dispose()
            if ($act) { $pn = New-Object Drawing.Pen $script:cStroke; $g.DrawPath($pn, $path); $pn.Dispose() }
            $path.Dispose()
        }
        $col = if ($act) { $script:cText } else { $script:cMuted }
        $pen = New-Object Drawing.Pen $col, 1.7; $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
        Show-NavIcon $g $s.Tag.icon 16 13 $pen; $pen.Dispose()
        $tb = New-Object Drawing.SolidBrush $col
        $f = if ($act) { $script:fBold } else { $script:fUI }
        $sf = New-Object Drawing.StringFormat; $sf.LineAlignment = 'Center'
        $g.TextRenderingHint = 'ClearTypeGridFit'
        $g.DrawString($s.Text, $f, $tb, (New-Object Drawing.RectangleF 48, 0, 150, $s.Height), $sf)
        $tb.Dispose(); $sf.Dispose()
        if ($act) { $db = New-Object Drawing.SolidBrush $script:cAccent; $g.FillEllipse($db, ($s.Width - 26), (($s.Height / 2) - 3.5), 7, 7); $db.Dispose() }
    })
    $script:NavBtns[$view] = $b
    return $b
}

# ---- sidebar ----
$sbGrid = New-Object Windows.Forms.TableLayoutPanel
$sbGrid.Dock = 'Fill'; $sbGrid.ColumnCount = 1; $sbGrid.RowCount = 3; $sbGrid.BackColor = $cPanel; $sbGrid.Padding = New-Object Windows.Forms.Padding(4, 8, 4, 4)
[void]$sbGrid.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 84)))
[void]$sbGrid.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
[void]$sbGrid.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 124)))

$brand = New-Object Windows.Forms.Panel; $brand.Dock = 'Fill'; $brand.BackColor = $cPanel
$pic = New-Object Windows.Forms.PictureBox
$pic.Size = New-Object Drawing.Size(46, 46); $pic.SizeMode = 'Zoom'; $pic.BackColor = $cPanel; $pic.Location = New-Object Drawing.Point(8, 10)
$pngPath = Join-Path $AppDir 'app.png'
if (Test-Path -LiteralPath $pngPath) { try { $pic.Image = New-Object Drawing.Bitmap $pngPath } catch { } }
$lblBrand = New-Lbl 'DLSS 5 Deploy' $fHead $cText 0; $lblBrand.Location = New-Object Drawing.Point(62, 20); $lblBrand.BackColor = $cPanel
$brand.Controls.AddRange(@($pic, $lblBrand))
$sbGrid.Controls.Add($brand, 0, 0)

$nav = New-Object Windows.Forms.FlowLayoutPanel
$nav.Dock = 'Fill'; $nav.FlowDirection = 'TopDown'; $nav.WrapContents = $false; $nav.BackColor = $cPanel
$nav.Controls.AddRange(@((New-NavBtn 'Home' 'home' 'home'), (New-NavBtn 'Games' 'games' 'games'), (New-NavBtn 'Add-ons' 'addons' 'addons'),
                         (New-NavBtn 'History' 'history' 'history'), (New-NavBtn 'Settings' 'settings' 'settings'), (New-NavBtn 'About' 'about' 'about')))
$sbGrid.Controls.Add($nav, 0, 1)

$script:StatusCard = New-Object Windows.Forms.Panel
$script:StatusCard.Dock = 'Fill'; $script:StatusCard.BackColor = $cPanel; $script:StatusCard.Margin = New-Object Windows.Forms.Padding(2, 0, 2, 2)
Set-DoubleBuffered $script:StatusCard
$script:StatusCard.add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($script:cPanel); $g.TextRenderingHint = 'ClearTypeGridFit'
    $path = New-RoundPath 0 0 ($s.Width - 1) ($s.Height - 1) 16
    $br = New-Object Drawing.SolidBrush $script:cCard; $g.FillPath($br, $path); $br.Dispose(); $path.Dispose()
    $ab = New-Object Drawing.SolidBrush $script:cAccent; $g.FillEllipse($ab, 18, 22, 9, 9)
    $tb = New-Object Drawing.SolidBrush $script:cText; $mb = New-Object Drawing.SolidBrush $script:cMuted
    $g.DrawString([string]$script:StatusInfo.text, $script:fBold, $tb, 34, 15)
    $g.DrawString('DLSS 5 Deploy', $script:fSmall, $mb, 18, 44)
    $g.DrawString([string]$script:StatusInfo.sub, $script:fSmall, $mb, 18, 62)
    $bw = $s.Width - 36
    $tr = New-RoundPath 18 92 $bw 5 2.5; $tb2 = New-Object Drawing.SolidBrush $script:cStroke; $g.FillPath($tb2, $tr); $tr.Dispose(); $tb2.Dispose()
    $fw = [math]::Max(0, [math]::Min($bw, [float]$script:StatusInfo.frac * $bw))
    if ($fw -ge 5) { $fr = New-RoundPath 18 92 $fw 5 2.5; $g.FillPath($ab, $fr); $fr.Dispose() }
    $ab.Dispose(); $tb.Dispose(); $mb.Dispose()
})
$sbGrid.Controls.Add($script:StatusCard, 0, 2)
$sbCard = New-Card $sbGrid 8; $sbCard.Margin = New-Object Windows.Forms.Padding(0, 0, 14, 0)
$root.Controls.Add($sbCard, 0, 0)

$script:Main = New-Object Windows.Forms.Panel
$script:Main.Dock = 'Fill'; $script:Main.BackColor = $cBg; $script:Main.Margin = New-Object Windows.Forms.Padding(0)
$root.Controls.Add($script:Main, 1, 0)

# ---- shared controls (created here, placed into views below) ----
$txtSearch = New-Object Windows.Forms.TextBox
$txtSearch.BorderStyle = 'None'; $txtSearch.BackColor = $cCard; $txtSearch.ForeColor = $cText; $txtSearch.Font = $fUI
$btnScan     = New-Btn 'Scan drives...' 130 $true
$btnAdd      = New-Btn 'Add a game' 120 $false
$btnProfiles = New-Btn 'Open' 90 $false
$btnUpdate   = New-Btn 'Manage components...' 190 $true
$btnBrowse   = New-Btn 'Browse Folder' 160 $true
$btnLog      = New-Btn 'Open full log' 130 $false; $btnLog.Height = 34
$lblCount = New-Lbl '' $fSmall $cMuted 0

# ================= HOME =================
$vHome = New-Object Windows.Forms.TableLayoutPanel
$vHome.ColumnCount = 1; $vHome.RowCount = 5
foreach ($h in 238, 46, 112, 46) { [void]$vHome.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', $h))) }
[void]$vHome.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
[void]$vHome.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))

$dz = New-Object Windows.Forms.Panel
$dz.BackColor = $cPanel; $dz.AllowDrop = $true
Set-DoubleBuffered $dz
$dz.add_Paint({
    param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'ClearTypeGridFit'
    $cx = [int]($s.Width / 2)
    $cb = New-Object Drawing.SolidBrush $script:cCard; $g.FillEllipse($cb, ($cx - 40), 18, 80, 80); $cb.Dispose()
    $pn = New-Object Drawing.Pen $script:cAccent, 1.8; $pn.LineJoin = 'Round'
    $fp = New-RoundPath ($cx - 18) 42 36 28 5; $g.DrawPath($pn, $fp); $fp.Dispose()
    $g.DrawLine($pn, ($cx - 18), 50, ($cx - 6), 50); $pn.Dispose()
    $sf = New-Object Drawing.StringFormat; $sf.Alignment = 'Center'
    $tb = New-Object Drawing.SolidBrush $script:cText; $mb = New-Object Drawing.SolidBrush $script:cMuted
    $g.DrawString('Drop game folder here', $script:fHead, $tb, (New-Object Drawing.RectangleF 0, 108, $s.Width, 30), $sf)
    $g.DrawString('or', $script:fSmall, $mb, (New-Object Drawing.RectangleF 0, 140, $s.Width, 20), $sf)
    $tb.Dispose(); $mb.Dispose(); $sf.Dispose()
})
$dz.add_Resize({ $btnBrowse.Left = [int](($dz.Width - $btnBrowse.Width) / 2); $this.Invalidate() })
$btnBrowse.Location = New-Object Drawing.Point(300, 166); $btnBrowse.Margin = New-Object Windows.Forms.Padding(0)
$dz.Controls.Add($btnBrowse)
$dzCard = New-Card $dz 8; $dzCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
$vHome.Controls.Add($dzCard, 0, 0)

$vHome.Controls.Add((New-SecHead 'Recent Games' $null), 0, 1)
$script:RecentFlow = New-Object Windows.Forms.FlowLayoutPanel
$script:RecentFlow.Dock = 'Fill'; $script:RecentFlow.WrapContents = $false; $script:RecentFlow.BackColor = $cBg; $script:RecentFlow.Margin = New-Object Windows.Forms.Padding(0)
$vHome.Controls.Add($script:RecentFlow, 0, 2)
$vHome.Controls.Add((New-SecHead 'Activity Log' $btnLog), 0, 3)
$txtLog = New-Object Windows.Forms.TextBox
$txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = 'Vertical'; $txtLog.BorderStyle = 'None'
$txtLog.BackColor = $cPanel; $txtLog.ForeColor = (C '#AEB8CC'); $txtLog.Font = New-Object Drawing.Font('Consolas', 9.5); $txtLog.Dock = 'Fill'
$logCard = New-Card $txtLog 14; $logCard.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 0)
$vHome.Controls.Add($logCard, 0, 4)
Add-View 'home' $vHome

# ================= GAMES =================
$vGames = New-Object Windows.Forms.TableLayoutPanel
$vGames.ColumnCount = 1; $vGames.RowCount = 2
[void]$vGames.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 58)))
[void]$vGames.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
[void]$vGames.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))

$gHead = New-Object Windows.Forms.TableLayoutPanel
$gHead.Dock = 'Fill'; $gHead.ColumnCount = 2; $gHead.RowCount = 1; $gHead.BackColor = $cBg; $gHead.Margin = New-Object Windows.Forms.Padding(0)
[void]$gHead.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
[void]$gHead.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
$gTitle = New-Object Windows.Forms.FlowLayoutPanel; $gTitle.Dock = 'Fill'; $gTitle.WrapContents = $false; $gTitle.BackColor = $cBg
$gl = New-Lbl 'Games' $fHead $cText 0; $gl.Margin = New-Object Windows.Forms.Padding(4, 12, 0, 0)
$lblCount.Margin = New-Object Windows.Forms.Padding(12, 19, 0, 0)
$gTitle.Controls.AddRange(@($gl, $lblCount))
$gHead.Controls.Add($gTitle, 0, 0)
$gTools = New-Object Windows.Forms.FlowLayoutPanel; $gTools.AutoSize = $true; $gTools.WrapContents = $false; $gTools.BackColor = $cBg; $gTools.Padding = New-Object Windows.Forms.Padding(0, 6, 0, 0)
$pill = New-Object Windows.Forms.Panel
$pill.Size = New-Object Drawing.Size(200, 38); $pill.BackColor = $cBg; $pill.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 0)
Set-DoubleBuffered $pill
$pill.add_Paint({ param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $path = New-RoundPath 0 0 ($s.Width - 1) ($s.Height - 1) 19
    $br = New-Object Drawing.SolidBrush $script:cCard; $g.FillPath($br, $path); $br.Dispose(); $path.Dispose() })
$txtSearch.Location = New-Object Drawing.Point(18, 10); $txtSearch.Width = 164
$pill.Controls.Add($txtSearch)
$gTools.Controls.AddRange(@($pill, $btnAdd, $btnScan))
$gHead.Controls.Add($gTools, 1, 0)
$vGames.Controls.Add($gHead, 0, 0)

$gBody = New-Object Windows.Forms.TableLayoutPanel
$gBody.Dock = 'Fill'; $gBody.ColumnCount = 2; $gBody.RowCount = 1; $gBody.BackColor = $cBg; $gBody.Margin = New-Object Windows.Forms.Padding(0)
[void]$gBody.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
[void]$gBody.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 420)))
[void]$gBody.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))

$list = New-Object Windows.Forms.ListView
$list.Dock = 'Fill'; $list.View = 'LargeIcon'; $list.BorderStyle = 'None'; $list.BackColor = $cBg; $list.ForeColor = $cText
$list.HideSelection = $false; $list.MultiSelect = $false; $list.Font = $fSmall; $list.Margin = New-Object Windows.Forms.Padding(0, 0, 12, 0)
$list.ShowGroups = $true
$list.add_HandleCreated({ Set-IconSpacing $this 176 268 })
Set-DoubleBuffered $list
$grpInstalled = New-Object Windows.Forms.ListViewGroup('Installed', 'Installed')
$grpReady     = New-Object Windows.Forms.ListViewGroup('Ready to install', 'Ready to install')
$grpNoProf    = New-Object Windows.Forms.ListViewGroup('Compatible - needs a profile', 'Compatible - needs a profile')
$grpRisk      = New-Object Windows.Forms.ListViewGroup('Multiplayer / anti-cheat - ban risk', 'Multiplayer / anti-cheat - ban risk')
$grpOther     = New-Object Windows.Forms.ListViewGroup('Not compatible / unknown', 'Not compatible / unknown')
[void]$list.Groups.AddRange(@($grpInstalled, $grpReady, $grpNoProf, $grpRisk, $grpOther))
$lblEmpty = New-Lbl "No games yet.`r`nClick 'Scan drives...' to find games, or 'Add a game' to pick one." $fUI $cMuted 0
$lblEmpty.Location = New-Object Drawing.Point(40, 60)
$list.Controls.Add($lblEmpty)
$gBody.Controls.Add($list, 0, 0)

# details card
$side = New-Object Windows.Forms.Panel
$side.Dock = 'Fill'; $side.BackColor = $cPanel; $side.Padding = New-Object Windows.Forms.Padding(20, 16, 14, 10); $side.Margin = New-Object Windows.Forms.Padding(0)
$flow = New-Object Windows.Forms.FlowLayoutPanel
$flow.Dock = 'Fill'; $flow.FlowDirection = 'TopDown'; $flow.WrapContents = $false; $flow.AutoScroll = $true; $flow.BackColor = $cPanel
$side.Controls.Add($flow)
$sCard = New-Card $side 8; $sCard.Margin = New-Object Windows.Forms.Padding(0)
$gBody.Controls.Add($sCard, 1, 0)

$W = 340
$lblName = New-Lbl 'Select a game' $fBig $cText $W
$lblState = New-Lbl '' $fBold $cMuted $W
$lblState.Margin = New-Object Windows.Forms.Padding(3, 2, 3, 12)
$flow.Controls.AddRange(@($lblName, $lblState))
$val = @{}
foreach ($k in 'Location', 'Executable', 'Graphics API', 'Architecture', 'Native DLSS', 'Online / anti-cheat', 'RenoDX HDR mod', 'Found via', 'Detected from') {
    $kl = New-Lbl $k.ToUpper() $fSmall $cMuted $W
    $kl.Margin = New-Object Windows.Forms.Padding(3, 6, 3, 0)
    $vl = New-Lbl '-' $fUI $cText $W
    $vl.Margin = New-Object Windows.Forms.Padding(3, 0, 3, 0)
    $val[$k] = $vl
    $flow.Controls.AddRange(@($kl, $vl))
}
$lblProf = New-Lbl 'PROFILE TO INSTALL' $fSmall $cMuted $W
$lblProf.Margin = New-Object Windows.Forms.Padding(3, 16, 3, 2)
$cmbProfile = New-Object Windows.Forms.ComboBox
$cmbProfile.DropDownStyle = 'DropDownList'; $cmbProfile.FlatStyle = 'Flat'; $cmbProfile.Width = $W; $cmbProfile.BackColor = $cCard; $cmbProfile.ForeColor = $cText
$lblHint = New-Lbl '' $fSmall $cMuted $W
$lblHint.Margin = New-Object Windows.Forms.Padding(3, 4, 3, 12)
$lblExtras = New-Lbl 'EXTRA ADD-ONS FOR THIS GAME' $fSmall $cMuted $W
$lblExtras.Margin = New-Object Windows.Forms.Padding(3, 4, 3, 2)
$clbExtras = New-Object Windows.Forms.CheckedListBox
$clbExtras.Width = $W; $clbExtras.Height = 84; $clbExtras.CheckOnClick = $true; $clbExtras.BorderStyle = 'None'
$clbExtras.BackColor = $cCard; $clbExtras.ForeColor = $cText; $clbExtras.IntegralHeight = $false
$lblExtrasHint = New-Lbl '' $fSmall $cMuted $W
$lblExtrasHint.Margin = New-Object Windows.Forms.Padding(3, 2, 3, 10)
$flow.Controls.AddRange(@($lblProf, $cmbProfile, $lblHint, $lblExtras, $clbExtras, $lblExtrasHint))
$btnModPage = New-Btn 'RenoDX mod page' 150 $false; $btnModPage.Height = 32; $btnModPage.Margin = New-Object Windows.Forms.Padding(3, 0, 0, 10)
$flow.Controls.Add($btnModPage)
$btnRisk = New-Btn 'Mark as safe' 150 $false; $btnRisk.Height = 32; $btnRisk.Margin = New-Object Windows.Forms.Padding(3, 0, 0, 10)
$flow.Controls.Add($btnRisk)

$btnRow = New-Object Windows.Forms.FlowLayoutPanel
$btnRow.AutoSize = $true; $btnRow.WrapContents = $false; $btnRow.BackColor = $cPanel; $btnRow.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 0)
$btnInstall   = New-Btn 'Install' 116 $true; $btnInstall.Margin = New-Object Windows.Forms.Padding(3, 0, 0, 0)
$btnUninstall = New-Btn 'Uninstall' 96 $false
$btnFolder    = New-Btn 'Folder' 84 $false
$btnRow.Controls.AddRange(@($btnInstall, $btnUninstall, $btnFolder))
$btnRemove = New-Btn 'Remove from list' 150 $false; $btnRemove.Margin = New-Object Windows.Forms.Padding(3, 10, 0, 0); $btnRemove.Height = 32
$flow.Controls.AddRange(@($btnRow, $btnRemove))
$vGames.Controls.Add($gBody, 0, 1)
Add-View 'games' $vGames

# ================= ADD-ONS =================
$vAddons = New-Object Windows.Forms.TableLayoutPanel
$vAddons.ColumnCount = 1; $vAddons.RowCount = 4
foreach ($h in 46, 54, 0) { [void]$vAddons.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', $h))) }
$vAddons.RowStyles[2] = New-Object Windows.Forms.RowStyle('Percent', 100)
[void]$vAddons.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 58)))
[void]$vAddons.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$vAddons.Controls.Add((New-SecHead 'Add-ons' $null), 0, 0)
$hintA = New-Lbl "RenoDX add-ons and the DLSS neural shader DLL in each profile, plus the per-game add-on library. Use 'Manage components' to swap add-ons, replace nvngx_dlssnr.dll, update ReShade and push the changes to installed games." $fSmall $cMuted 900
$hintA.Margin = New-Object Windows.Forms.Padding(4, 2, 0, 0)
$vAddons.Controls.Add($hintA, 0, 1)
$lvAddons = New-Object Windows.Forms.ListView
$lvAddons.View = 'Details'; $lvAddons.FullRowSelect = $true; $lvAddons.MultiSelect = $false; $lvAddons.BorderStyle = 'None'
$lvAddons.BackColor = $cPanel; $lvAddons.ForeColor = $cText; $lvAddons.Font = $fUI
foreach ($col in @(@('Location', 250), @('File', 240), @('Offered to', 140), @('Version', 120), @('Size', 70), @('Modified', 130))) { [void]$lvAddons.Columns.Add($col[0], $col[1]) }
$aCard = New-Card $lvAddons 14; $aCard.Margin = New-Object Windows.Forms.Padding(0)
$vAddons.Controls.Add($aCard, 0, 2)
$aBtns = New-Object Windows.Forms.FlowLayoutPanel; $aBtns.Dock = 'Fill'; $aBtns.BackColor = $cBg; $aBtns.Padding = New-Object Windows.Forms.Padding(0, 12, 0, 0)
$btnUpdate.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 0)
$aBtns.Controls.Add($btnUpdate)
$vAddons.Controls.Add($aBtns, 0, 3)
Add-View 'addons' $vAddons

# ================= HISTORY =================
$vHist = New-Object Windows.Forms.TableLayoutPanel
$vHist.ColumnCount = 1; $vHist.RowCount = 2
[void]$vHist.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 46)))
[void]$vHist.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
[void]$vHist.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$vHist.Controls.Add((New-SecHead 'History' $null), 0, 0)
$lvHist = New-Object Windows.Forms.ListView
$lvHist.View = 'Details'; $lvHist.FullRowSelect = $true; $lvHist.MultiSelect = $false; $lvHist.BorderStyle = 'None'
$lvHist.BackColor = $cPanel; $lvHist.ForeColor = $cText; $lvHist.Font = $fUI
foreach ($col in @(@('Game', 280), @('Profile', 190), @('Installed', 150), @('Folder', 520))) { [void]$lvHist.Columns.Add($col[0], $col[1]) }
$hCard = New-Card $lvHist 14; $hCard.Margin = New-Object Windows.Forms.Padding(0)
$vHist.Controls.Add($hCard, 0, 1)
Add-View 'history' $vHist

# ================= SETTINGS =================
$vSet = New-Object Windows.Forms.TableLayoutPanel
$vSet.ColumnCount = 1; $vSet.RowCount = 2
[void]$vSet.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 46)))
[void]$vSet.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
[void]$vSet.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$vSet.Controls.Add((New-SecHead 'Settings' $null), 0, 0)
$setFlow = New-Object Windows.Forms.FlowLayoutPanel
$setFlow.FlowDirection = 'TopDown'; $setFlow.WrapContents = $false; $setFlow.BackColor = $cPanel; $setFlow.AutoScroll = $true
$script:SetDesc = @{}
function New-SetRow([string]$key, [string]$title, $btn) {
    $r = New-Object Windows.Forms.Panel
    $r.Size = New-Object Drawing.Size(900, 94); $r.BackColor = $cPanel; $r.Margin = New-Object Windows.Forms.Padding(0)
    $t = New-Lbl $title $fBold $cText 0; $t.Location = New-Object Drawing.Point(4, 14); $t.BackColor = $cPanel
    $d = New-Lbl '' $fSmall $cMuted 640; $d.Location = New-Object Drawing.Point(4, 40); $d.BackColor = $cPanel
    $script:SetDesc[$key] = $d
    $r.Controls.AddRange(@($t, $d))
    if ($btn) { $btn.Margin = New-Object Windows.Forms.Padding(0); $btn.Anchor = 'Top,Right'; $btn.Location = New-Object Drawing.Point((900 - $btn.Width - 8), 18); $r.Controls.Add($btn) }
    $r.add_Paint({ param($s, $e) $pn = New-Object Drawing.Pen $script:cStroke; $e.Graphics.DrawLine($pn, 0, ($s.Height - 1), $s.Width, ($s.Height - 1)); $pn.Dispose() })
    return $r
}
$btnScan2 = New-Btn 'Scan drives...' 150 $false
$btnLog2  = New-Btn 'Open' 90 $false
$setFlow.Controls.AddRange(@((New-SetRow 'scan' 'Game scanning' $btnScan2), (New-SetRow 'profiles' 'Profiles folder' $btnProfiles),
                             (New-SetRow 'log' 'Activity log' $btnLog2), (New-SetRow 'reshade' 'ReShade' $null), (New-SetRow 'library' 'Game library' $null)))
$setFlow.add_Resize({ foreach ($c in @($setFlow.Controls)) { $c.Width = [math]::Max(300, $setFlow.ClientSize.Width - 4) } })
$sCard2 = New-Card $setFlow 14; $sCard2.Margin = New-Object Windows.Forms.Padding(0)
$vSet.Controls.Add($sCard2, 0, 1)
Add-View 'settings' $vSet

# ================= ABOUT =================
$vAbout = New-Object Windows.Forms.TableLayoutPanel
$vAbout.ColumnCount = 1; $vAbout.RowCount = 2
[void]$vAbout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Absolute', 46)))
[void]$vAbout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent', 100)))
[void]$vAbout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$vAbout.Controls.Add((New-SecHead 'About' $null), 0, 0)
$aboutPanel = New-Object Windows.Forms.FlowLayoutPanel
$aboutPanel.FlowDirection = 'TopDown'; $aboutPanel.WrapContents = $false; $aboutPanel.BackColor = $cPanel
$a1 = New-Lbl "DLSS 5 Deploy  $AppVersion" $fBig $cText 0; $a1.Margin = New-Object Windows.Forms.Padding(4, 6, 0, 10)
$a0 = New-Lbl "Created by Josh King" $fHead $cAccent 0; $a0.Margin = New-Object Windows.Forms.Padding(4, 0, 0, 14)
$a2 = New-Lbl "Installs ReShade, the RenoDX DLSS 5 add-on and the neural shader into your games, with backups and a clean uninstall. Games with no native DLSS (including 32-bit games) use the DLSS5-Feeder route: a small add-on inside the game plus a 64-bit helper process that runs DLSS 5 and hands the picture back.`r`n`r`nCredits: ReShade (crosire), RenoDX (clshortfuse), DLSS5-Feeder (jlrouzies-fr, MIT), dgVoodoo2, VORT shaders, LumeniteFX.`r`n`r`nFor single-player / offline use. Anti-cheat can ban accounts for injected DLLs - games with online play are flagged in the list." $fUI $cMuted 780
$a2.Margin = New-Object Windows.Forms.Padding(4, 0, 0, 0)
$aboutPanel.Controls.AddRange(@($a1, $a0, $a2))
$abCard = New-Card $aboutPanel 18; $abCard.Margin = New-Object Windows.Forms.Padding(0)
$vAbout.Controls.Add($abCard, 0, 1)
Add-View 'about' $vAbout

# ================= background work =================
# Long jobs (scan / install / uninstall) run in a separate runspace so the window never freezes.
function Invoke-WithProgress([string]$title, [string]$job, [hashtable]$jobArgs, [bool]$cancellable) {
    $shared = [hashtable]::Synchronized(@{ Msg = $title; Cancel = $false; Done = $false; Result = @(); Error = $null; Args = $jobArgs })
    $rs = [RunspaceFactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $ps = [PowerShell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddCommand((Join-Path $AppDir 'Worker.ps1')).AddParameter('appDir', $AppDir).AddParameter('shared', $shared).AddParameter('job', $job)
    $handle = $ps.BeginInvoke()

    $pf = New-Object Windows.Forms.Form; Set-DarkTitle $pf $true
    $pf.Text = 'DLSS 5 Deploy'; $pf.Size = New-Object Drawing.Size(520, 170); $pf.StartPosition = 'CenterParent'; $pf.ControlBox = $false
    $pf.FormBorderStyle = 'FixedDialog'; $pf.ShowInTaskbar = $false; $pf.BackColor = $cPanel; $pf.ForeColor = $cText; $pf.Font = $fUI
    $pl = New-Lbl $title $fUI $cText 470; $pl.Location = New-Object Drawing.Point(20, 18)
    $pb = New-Object Windows.Forms.ProgressBar; $pb.Style = 'Marquee'; $pb.MarqueeAnimationSpeed = 30
    $pb.Location = New-Object Drawing.Point(22, 62); $pb.Size = New-Object Drawing.Size(460, 14)
    $pc = New-Btn 'Cancel' 100 $false; $pc.Location = New-Object Drawing.Point(382, 90); $pc.Visible = $cancellable
    $pc.Add_Click({ $shared.Cancel = $true; $pc.Enabled = $false; $pl.Text = 'Cancelling...' }.GetNewClosure())
    $pf.Controls.AddRange(@($pl, $pb, $pc))
    $timer = New-Object Windows.Forms.Timer; $timer.Interval = 150
    $timer.Add_Tick({
        if (-not $shared.Cancel) { $pl.Text = [string]$shared.Msg }
        if ($shared.Done) { $pf.Close() }
    }.GetNewClosure())
    $timer.Start()
    $owner = [Windows.Forms.Form]::ActiveForm; if (-not $owner) { $owner = $form }   # e.g. the Update components dialog
    [void]$pf.ShowDialog($owner)
    $timer.Stop(); $timer.Dispose(); $pf.Dispose()
    try { [void]$ps.EndInvoke($handle) } catch { if (-not $shared.Error) { $shared.Error = $_.Exception.Message } }
    $ps.Dispose(); $rs.Dispose()
    if ($shared.Error) { Write-Log "ERROR: $($shared.Error)" }
    return $shared
}

# ================= behaviour =================
function Show-Log {
    try {
        if (Test-Path -LiteralPath $LogFile) {
            $txtLog.Text = (Get-Content -LiteralPath $LogFile -Tail 200 -Encoding UTF8) -join "`r`n"
            $txtLog.SelectionStart = $txtLog.TextLength; $txtLog.ScrollToCaret()
        }
    } catch { }
}

function Get-LibraryAddons {
    if (-not (Test-Path -LiteralPath $AddonLib)) { return @() }
    return @(Get-ChildItem -LiteralPath $AddonLib -File | Where-Object { $_.Name -match '\.addon(32|64)$' } | Sort-Object Name | ForEach-Object { $_.Name })
}

function Get-SuggestedExtras($g, $lib) {
    # Pre-tick library add-ons named after the game, e.g. renodx-stalker2.addon64 for "S.T.A.L.K.E.R. 2"
    $gameNorm = (($g.name + ' ' + [IO.Path]::GetFileNameWithoutExtension([string]$g.exe)).ToLower() -replace '[^a-z0-9]', '')
    $out = @()
    foreach ($a in $lib) {
        $tok = ([IO.Path]::GetFileNameWithoutExtension($a).ToLower() -replace '^renodx-?', '' -replace '[^a-z0-9]', '')
        if ($tok.Length -ge 4 -and $tok -notin @('dlss', 'dlss5', 'dlssfix', 'generic', 'ueextended', 'unrealengine', 'unityengine', 'unity', 'unreal') -and $gameNorm.Contains($tok)) {
            if (($g.bits -eq 32 -and $a -like '*.addon32') -or ($g.bits -ne 32 -and $a -like '*.addon64')) { $out += $a }
        }
    }
    return $out
}

function Get-CheckedExtras { return @($clbExtras.CheckedItems | ForEach-Object { [string]$_ }) }

function Show-ProfilePicker([string]$addonName) {
    $dlg = New-Object Windows.Forms.Form; Set-DarkTitle $dlg $true
    $dlg.Text = 'Put add-on in profiles'; $dlg.Size = New-Object Drawing.Size(460, 400); $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $cPanel; $dlg.ForeColor = $cText; $dlg.Font = $fUI
    $h = New-Lbl "Which profiles should use $addonName?" $fBold $cText 400; $h.Location = New-Object Drawing.Point(20, 16)
    $clb = New-Object Windows.Forms.CheckedListBox
    $clb.Location = New-Object Drawing.Point(22, 50); $clb.Size = New-Object Drawing.Size(400, 200); $clb.CheckOnClick = $true
    $clb.BackColor = $cCard; $clb.ForeColor = $cText; $clb.BorderStyle = 'None'
    $is32 = $addonName -like '*.addon32'
    foreach ($p in (Get-Profiles)) { [void]$clb.Items.Add($p, ($(if ($is32) { $p -like '*32bit' } else { $p -notlike '*32bit' }))) }
    $chk = New-Object Windows.Forms.CheckBox
    $chk.Text = 'Replace other RenoDX add-ons in these profiles (two RenoDX DLSS add-ons conflict)'; $chk.Checked = $true
    $chk.Location = New-Object Drawing.Point(22, 258); $chk.Size = New-Object Drawing.Size(400, 40); $chk.ForeColor = $cMuted; $chk.Font = $fSmall
    $ok = New-Btn 'OK' 100 $true; $ok.Location = New-Object Drawing.Point(212, 310); $ok.DialogResult = 'OK'
    $no = New-Btn 'Cancel' 100 $false; $no.Location = New-Object Drawing.Point(322, 310); $no.DialogResult = 'Cancel'
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $no
    $dlg.Controls.AddRange(@($h, $clb, $chk, $ok, $no))
    $res = $null
    if ($dlg.ShowDialog($form) -eq 'OK') { $res = @{ Profiles = @($clb.CheckedItems | ForEach-Object { [string]$_ }); Replace = $chk.Checked } }
    $dlg.Dispose()
    return $res
}

function Show-UpdateDialog {
    # Controls live in $script:ud so the button handlers (run while this dialog is open) can always reach them
    $script:ud = @{ Changed = $false }
    $dlg = New-Object Windows.Forms.Form; Set-DarkTitle $dlg $true
    $dlg.Text = 'Update components'; $dlg.Size = New-Object Drawing.Size(880, 640); $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'Sizable'; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $cPanel; $dlg.ForeColor = $cText; $dlg.Font = $fUI
    $h = New-Lbl 'RenoDX add-ons and DLSS neural shader' $fBig $cText 0; $h.Location = New-Object Drawing.Point(20, 14)
    $sub = New-Lbl "Profile add-ons go to every game that uses the profile (e.g. renodx-dlss). Library add-ons are game-specific (offered only to the matching game, e.g. renodx-stalker2) unless marked universal (offered to every game, e.g. renodx-dlssfix). 'Replace nvngx_dlssnr.dll' swaps the neural shader DLL in every profile at once." $fSmall $cMuted 760
    $sub.Location = New-Object Drawing.Point(22, 50)
    $lv = New-Object Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $false; $lv.BorderStyle = 'None'
    $lv.BackColor = $cCard; $lv.ForeColor = $cText; $lv.Location = New-Object Drawing.Point(22, 92); $lv.Size = New-Object Drawing.Size(820, 340)
    $lv.Anchor = 'Top,Bottom,Left,Right'
    foreach ($col in @(@('Location', 190), @('File', 190), @('Offered to', 150), @('Version', 110), @('Size', 60), @('Modified', 110))) { [void]$lv.Columns.Add($col[0], $col[1]) }
    $btns = New-Object Windows.Forms.FlowLayoutPanel
    $btns.Location = New-Object Drawing.Point(22, 445); $btns.Size = New-Object Drawing.Size(760, 44); $btns.Anchor = 'Bottom,Left,Right'; $btns.BackColor = $cPanel
    $bProf = New-Btn 'Put add-on in profiles...' 185 $true;  $bProf.Margin = New-Object Windows.Forms.Padding(0, 0, 6, 0)
    $bLib  = New-Btn 'Add to library...' 135 $false
    $bDll  = New-Btn 'Replace nvngx_dlssnr.dll...' 195 $false
    $bDel  = New-Btn 'Remove selected' 130 $false
    $bMods = New-Btn 'Refresh RenoDX mod list' 180 $false
    $bRS   = New-Btn 'Update ReShade...' 140 $false
    $bVg   = New-Btn 'Update dgVoodoo2...' 160 $false
    $bUni  = New-Btn 'Universal on/off' 140 $false
    $bClose= New-Btn 'Close' 80 $false; $bClose.DialogResult = 'Cancel'
    $btns.Size = New-Object Drawing.Size(820, 110); $btns.Location = New-Object Drawing.Point(22, 440)
    foreach ($x in @($bProf, $bLib, $bDll, $bDel, $bUni, $bMods, $bRS, $bVg, $bClose)) { $x.Margin = New-Object Windows.Forms.Padding(0, 0, 8, 8) }
    $btns.Controls.AddRange(@($bProf, $bLib, $bDll, $bDel, $bUni, $bMods, $bRS, $bVg, $bClose))
    $dlg.Controls.AddRange(@($h, $sub, $lv, $btns)); $dlg.CancelButton = $bClose
    $script:ud.List = $lv

    $script:ud.Fill = {
        $script:ud.List.Items.Clear()
        foreach ($r in (Get-ComponentList | Sort-Object Kind, Where, Name)) {
            $it = New-Object Windows.Forms.ListViewItem($r.Where)
            foreach ($v in @($r.Display, $r.Scope, $r.Version, "$($r.SizeMB) MB", $r.Modified)) { [void]$it.SubItems.Add([string]$v) }
            $it.Tag = $r
            [void]$script:ud.List.Items.Add($it)
        }
    }
    & $script:ud.Fill

    $bProf.Add_Click({
        $ofd = New-Object Windows.Forms.OpenFileDialog
        $ofd.Title = 'Choose a RenoDX add-on'; $ofd.Filter = 'RenoDX add-on (*.addon64;*.addon32)|*.addon64;*.addon32'
        if ($ofd.ShowDialog() -ne 'OK') { return }
        $pick = Show-ProfilePicker (Split-Path $ofd.FileName -Leaf)
        if (-not $pick -or $pick.Profiles.Count -eq 0) { return }
        try { Set-ProfileAddon $ofd.FileName $pick.Profiles $pick.Replace; $script:ud.Changed = $true }
        catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Update components', 'OK', 'Error') }
        & $script:ud.Fill
    })
    $bLib.Add_Click({
        $ofd = New-Object Windows.Forms.OpenFileDialog
        $ofd.Title = 'Add game-specific add-ons to the library'; $ofd.Multiselect = $true
        $ofd.Filter = 'RenoDX add-on (*.addon64;*.addon32)|*.addon64;*.addon32'
        if ($ofd.ShowDialog() -ne 'OK') { return }
        foreach ($f in $ofd.FileNames) {
            try { Add-LibraryAddon $f; $script:ud.Changed = $true }
            catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Update components', 'OK', 'Error') }
        }
        & $script:ud.Fill
    })
    $bDll.Add_Click({
        $ofd = New-Object Windows.Forms.OpenFileDialog
        $ofd.Title = 'Choose the new nvngx_dlssnr.dll'; $ofd.Filter = 'Neural shader DLL (*.dll)|*.dll'
        if ($ofd.ShowDialog() -ne 'OK') { return }
        if ((Split-Path $ofd.FileName -Leaf) -notlike 'nvngx_dlssnr*.dll') {
            $a = [Windows.Forms.MessageBox]::Show("That file isn't named nvngx_dlssnr.dll. Use it anyway? (It will be saved as nvngx_dlssnr.dll.)", 'Update components', 'YesNo', 'Warning')
            if ($a -ne 'Yes') { return }
        }
        try {
            $r = Invoke-WithProgress 'Copying nvngx_dlssnr.dll into the profiles...' 'neural' @{ File = $ofd.FileName } $false
            if ($r.Error) { throw $r.Error }
            $script:ud.Changed = $true
        } catch { [void][Windows.Forms.MessageBox]::Show("$_", 'Update components', 'OK', 'Error') }
        & $script:ud.Fill
    })
    $bDel.Add_Click({
        if ($script:ud.List.SelectedItems.Count -eq 0) { return }
        $r = $script:ud.List.SelectedItems[0].Tag
        $a = [Windows.Forms.MessageBox]::Show("Remove $($r.Display) from $($r.Where)$(if ($r.Count -gt 1) { " ($($r.Count) copies)" })?", 'Update components', 'YesNo', 'Question')
        if ($a -ne 'Yes') { return }
        foreach ($p in @($r.Paths)) { Remove-Component (Split-Path $p -Parent) (Split-Path $p -Leaf) }
        $script:ud.Changed = $true
        & $script:ud.Fill
    })

    $bUni.Add_Click({
        if ($script:ud.List.SelectedItems.Count -eq 0) { return }
        $r = $script:ud.List.SelectedItems[0].Tag
        if ($r.Kind -ne 'library') { [void][Windows.Forms.MessageBox]::Show('Only add-on library entries can be universal. Profile add-ons already go to every game using that profile.', 'Update components'); return }
        $now = ($r.Scope -eq 'universal')
        if (-not $now) {
            $a = [Windows.Forms.MessageBox]::Show("Offer $($r.Name) to every game?`n`nOnly do this for add-ons that are additive and don't replace the DLSS 5 or HDR add-ons (e.g. renodx-dlssfix). Game-specific RenoDX HDR mods should stay game-specific.", 'Universal add-on', 'YesNo', 'Question')
            if ($a -ne 'Yes') { return }
        }
        Set-AddonUniversal $r.Name (-not $now)
        & $script:ud.Fill
    })
    $bMods.Add_Click({
        $r = Invoke-WithProgress 'Downloading the RenoDX mod list...' 'modcatalog' @{} $false
        $script:ModCatalog = @(Get-ModCatalog)
        [void][Windows.Forms.MessageBox]::Show($(if ($r.Error) { "Could not refresh: $($r.Error)" } else { "RenoDX mod list: $($script:ModCatalog.Count) entries." }), 'Update components')
    })
    $bVg.Add_Click({
        $a = [Windows.Forms.MessageBox]::Show("Download the latest dgVoodoo2 from its official GitHub page?`n`nYES = download it`nNO = use a dgVoodoo2 folder you already extracted (it needs MS\x86 and MS\x64)`n`nIt is used for the DirectX 9 profiles (NoDLSS_DX9_32bit / NoDLSS_DX9_64bit): dgVoodoo2 translates DirectX 9 to DirectX 11 so DLSS can attach.", 'Update dgVoodoo2', 'YesNoCancel', 'Question')
        if ($a -eq 'Cancel') { return }
        $vgDir = ''
        if ($a -eq 'No') {
            $vgDir = Select-FolderPath 'dgVoodoo2 folder' 'Paste the path of the extracted dgVoodoo2 folder (the one that contains MS\x86 and MS\x64), or use Browse.'
            if (-not $vgDir) { return }
        }
        $r = Invoke-WithProgress 'Updating dgVoodoo2...' 'dgvoodoo' @{ Dir = $vgDir } $false
        if ($r.Error) { [void][Windows.Forms.MessageBox]::Show("dgVoodoo2 update failed:`n$($r.Error)", 'Update dgVoodoo2', 'OK', 'Error'); return }
        $res = @($r.Result)[0]
        $script:ud.Changed = $true
        [void][Windows.Forms.MessageBox]::Show("dgVoodoo2 ($($res.release)) installed.`nProfiles created: $(if ($res.created) { $res.created -join ', ' } else { 'none new' })`nProfiles refreshed: $(if ($res.refreshed) { $res.refreshed -join ', ' } else { 'none' })", 'Update dgVoodoo2')
        & $script:ud.Fill
    })
    $bRS.Add_Click({
        $a = [Windows.Forms.MessageBox]::Show("Download the latest ReShade (add-on build) from reshade.me?`n`nYES = download it`nNO = use a ReShade setup .exe or ReShade64/32.dll you already have", 'Update ReShade', 'YesNoCancel', 'Question')
        if ($a -eq 'Cancel') { return }
        $src = ''
        if ($a -eq 'No') {
            $ofd = New-Object Windows.Forms.OpenFileDialog
            $ofd.Title = 'ReShade setup (.exe) or ReShade DLL'; $ofd.Filter = 'ReShade setup or DLL (*.exe;*.dll)|*.exe;*.dll'
            if ($ofd.ShowDialog() -ne 'OK') { return }
            $src = $ofd.FileName
        }
        $mk = [Windows.Forms.MessageBox]::Show("Also create any missing profiles for 32-bit, DirectX 9 and OpenGL games?`n(ReShade + shaders only - DLSS add-ons are 64-bit DirectX 11/12.)", 'Update ReShade', 'YesNo', 'Question')
        $r = Invoke-WithProgress 'Updating ReShade...' 'reshade' @{ Src = $src; Create = ($mk -eq 'Yes') } $false
        if ($r.Error) { [void][Windows.Forms.MessageBox]::Show("ReShade update failed:`n$($r.Error)`n`nYou can download ReShade yourself and choose NO to pick the file.", 'Update ReShade', 'OK', 'Error'); return }
        $res = @($r.Result)[0]
        $script:ud.Changed = $true
        [void][Windows.Forms.MessageBox]::Show("ReShade $($res.version) installed into:`n$(($res.changed) -join "`n")$(if ($res.created) { "`n`nNew profiles: " + ($res.created -join ', ') })", 'Update ReShade')
        & $script:ud.Fill
    })

    [void]$dlg.ShowDialog($form)
    $dlg.Dispose()
    if (-not $script:ud.Changed) { return }
    $n = @(Get-Installs).Count
    if ($n -gt 0) {
        $a = [Windows.Forms.MessageBox]::Show("Update the $n installed game(s) now so they use the new files?`n`n(Close any running games first.)", 'Update components', 'YesNo', 'Question')
        if ($a -eq 'Yes') {
            $r = Invoke-WithProgress 'Updating installed games...' 'updateall' @{} $false
            $failed = @($r.Result | Where-Object { $_ })
            if ($r.Error) { $failed += $r.Error }
            if ($failed.Count) { [void][Windows.Forms.MessageBox]::Show("Some games could not be updated:`n`n$($failed -join "`n")", 'Update components', 'OK', 'Warning') }
            else { [void][Windows.Forms.MessageBox]::Show("All $n installed game(s) updated.", 'Update components') }
        }
    }
    Refresh-Gallery $(if ($script:Sel) { $script:Sel.dir } else { '' })
}

function Show-Details {
    $g = $script:Sel
    if (-not $g) {
        $lblName.Text = 'Select a game'; $lblState.Text = ''
        foreach ($k in @($val.Keys)) { $val[$k].Text = '-' }
        $cmbProfile.Items.Clear(); $lblHint.Text = ''
        $btnInstall.Enabled = $false; $btnUninstall.Enabled = $false; $btnFolder.Enabled = $false; $btnRemove.Enabled = $false
        $btnModPage.Enabled = $false; $btnRisk.Enabled = $false; $script:SelMod = $null; $clbExtras.Items.Clear(); $lblExtrasHint.Text = ''
        return
    }
    $inst = Get-Installs | Where-Object { (Format-Dir $_.gameDir) -ieq (Format-Dir $g.installDir) } | Select-Object -First 1
    $lblName.Text = $g.name
    $profiles = @(Get-Profiles)
    $cands = @(Get-ProfileCandidates $g)
    $best = Get-BestProfile $g $profiles
    # only offer profiles built for this game's 32/64-bit version - the other kind can't load at all
    $usable = @($profiles | Where-Object { -not $g.bits -or (Get-ProfileBits $_) -in @(0, [int]$g.bits) })
    $cmbProfile.Items.Clear()
    foreach ($p in $usable) { [void]$cmbProfile.Items.Add($p) }
    if ($inst -and $usable -contains $inst.profile) { $cmbProfile.SelectedItem = $inst.profile }
    elseif ($best -and $usable -contains $best) { $cmbProfile.SelectedItem = $best }
    elseif ($cmbProfile.Items.Count -gt 0) { $cmbProfile.SelectedIndex = 0 }
    $script:SelBest = $best

    if ($inst) { $lblState.Text = "Installed  ($($inst.profile))"; $lblState.ForeColor = $cGreen }
    elseif ($best -and $profiles -contains $best) { $lblState.Text = 'Compatible - ready to install'; $lblState.ForeColor = $cAccent }
    elseif ($best) { $lblState.Text = "Needs a '$best' profile"; $lblState.ForeColor = $cWarn }
    else { $lblState.Text = 'Not compatible / could not detect'; $lblState.ForeColor = $cMuted }

    $val['Location'].Text      = $g.installDir
    $val['Executable'].Text    = $(if ($g.exe) { Split-Path $g.exe -Leaf } else { 'not found' })
    $val['Graphics API'].Text  = $g.api
    $val['Architecture'].Text  = $(if ($g.bits) { "$($g.bits)-bit" } else { 'unknown' })
    $dd = @(Get-GameDlssDirs $g)
    $val['Native DLSS'].Text   = $(if (-not $g.dlss) { 'No' }
                                   elseif ($dd.Count) { 'Yes - loaded from ' + (($dd | ForEach-Object { Get-RelativePath $g.installDir $_ }) -join ', ') + ' (DLSS files are placed there too)' }
                                   else { 'Yes (' + (Split-Path $g.dlssPath -Leaf) + ')' })
    $rk = Get-GameRisk $g
    $val['Online / anti-cheat'].Text = $(if (-not $g.riskChecked) { 'Not checked yet - re-scan' }
        elseif ($rk.overridden) { 'Marked safe by you (' + ($rk.reasons -join '; ') + ')' }
        elseif ($rk.level -eq 'high') { 'BAN RISK - ' + ($rk.reasons -join '; ') }
        elseif ($rk.level -eq 'caution') { 'Online multiplayer - ' + ($rk.reasons -join '; ') }
        else { 'None detected' })
    $val['Online / anti-cheat'].ForeColor = $(if ($rk.level -eq 'high') { C '#E5484D' } elseif ($rk.level -eq 'caution') { $cWarn } else { $cText })
    $btnRisk.Text = $(if ($g.riskOverride) { 'Undo override' } elseif ($rk.level -ne 'none') { 'Mark as safe' } else { 'Mark as risky' })
    $btnRisk.Enabled = $true
    $mm = $null
    if ($script:ModCatalog.Count) { $mm = Find-RenoDXMod $g $script:ModCatalog }
    $script:SelMod = $mm
    $val['RenoDX HDR mod'].Text = $(if (-not $script:ModCatalog.Count) { 'Mod list not downloaded yet - run a scan or Update components > Refresh RenoDX mod list' }
        elseif (-not $mm) { 'None listed on the RenoDX wiki' }
        elseif ($mm.manual) { "Manual install needed: $($mm.entry.mod). $($mm.why)" }
        else { "$($mm.entry.mod)$(if ($mm.entry.kind -eq 'engine') { ' (engine-wide mod)' }) - $(if ($mm.entry.status -eq 'ok') { 'working' } elseif ($mm.entry.status -eq 'wip') { 'in progress' } else { 'listed' }) - $($mm.file)" })
    if ($mm -and $mm.entry.note) { $n = $mm.entry.note; if ($n.Length -gt 160) { $n = $n.Substring(0, 160) + '...' }; $val['RenoDX HDR mod'].Text += "`r`nNote: $n" }
    $btnModPage.Enabled = $true
    $val['Found via'].Text     = $g.source
    $val['Detected from'].Text = $(if ($g.evidence) { $g.evidence } else { 'not recorded - re-scan' })

    $hint = if ($best) { "Suggested: $best. Detection is a best guess - you can pick another $($g.bits)-bit profile." }
            else { 'No suggestion. Pick a profile manually only if you know the game works with it.' }
    if ($cands.Count -gt 1 -and $best -ne $cands[0] -and $cands[0] -notlike 'NoDLSS_DX9_*') {
        $hint += " (The DLSS profile '$($cands[0])' isn't set up - it needs the DLSS5-Feeder files, see payload\README.txt. Until then this installs ReShade + HDR mods without DLSS.)"
    }
    if ($g.bits -and $usable.Count -eq 0) { $hint = "No $($g.bits)-bit profile yet. Use Update components > Update ReShade to create the 32-bit / DX9 / OpenGL profiles." }
    if ($g.vulkan) { $hint += ' Install mode: Vulkan layer - set up automatically, no separate Vulkan profile is needed (dxgi.dll is skipped).' + $(if (-not $g.dlss) { ' DLSS5-Feeder is DirectX-only, so Vulkan games need native DLSS.' } else { '' }) }
    if ($best -like 'NoDLSS_DX9_*') { $hint += ' DirectX 9 game: dgVoodoo2 translates it to DirectX 11 so DLSS5-Feeder can attach (beta).' }
    if ($cands.Count -gt 1 -and $cands[0] -like 'NoDLSS_DX9_*' -and $best -ne $cands[0]) { $hint += ' The DX9 DLSS profile is not set up yet - use Update components > Update dgVoodoo2 to create it.' }
    if ($best -like 'NoDLSS_*') { $hint += ' No native DLSS: this uses DLSS5-Feeder (ReShade depth + estimated motion vectors). Turn on the effects and set up depth in the ReShade overlay in-game.' }
    if ($script:StreamlineFixed -and (@($script:StreamlineFixed | Where-Object { (Format-Dir $_) -ieq (Format-Dir $g.installDir) }).Count)) { $hint += ' This game feeds DLSS through NVIDIA Streamline: EnableHooks=1 was set automatically in its ReShade.ini - restart the game.' }
    $lblHint.Text = $hint + ' Single-player / offline games only - anti-cheat may flag ReShade.'

    # extra add-ons: universal ones (additive, safe with DLSS 5 / HDR) + this game's own mods + anything it already has
    $script:FillingExtras = $true
    $clbExtras.Items.Clear()
    $libAll = @(Get-LibraryAddons)
    $meta = Get-AddonMeta
    $named = @(Get-SuggestedExtras $g $libAll)                       # library add-ons named after this game
    # Pre-tick ONE game-specific HDR mod: the RenoDX wiki's pick wins, otherwise the first name match
    $pick = if ($mm -and $mm.file) { $mm.file } elseif ($named.Count) { $named[0] } else { '' }
    $sugg = @($pick) + $named | Where-Object { $_ } | Select-Object -Unique
    $sugg = @($sugg)
    $prev = @()
    if ($inst) { $m = Read-Json (Join-Path $g.installDir $ManifestName); if ($m) { $prev = @($m.extras | Where-Object { $_ }) } }
    elseif ($g.extrasChosen) { $prev = @($g.extras | Where-Object { $_ }) }
    $show = @(@($libAll | Where-Object { Test-UniversalAddon $_ $meta }) + $sugg + $prev | Where-Object { $_ } | Select-Object -Unique)
    $chosen = if ($inst -or $g.extrasChosen) { $prev } else { @($pick | Where-Object { $_ }) }
    foreach ($a in $show) { [void]$clbExtras.Items.Add($a, ($chosen -contains $a)) }
    $script:FillingExtras = $false
    $pending = if ($mm -and $mm.file -and -not (Test-Path -LiteralPath (Join-Path $AddonLib $mm.file))) { " $($mm.file) is downloaded from the RenoDX wiki link when you install." } else { '' }
    $lblExtrasHint.Text = $pending + $(if ($show.Count -eq 0) { "None for this game. Game-specific mods appear here when they match this game; universal add-ons (e.g. renodx-dlssfix) are added in Update components." }
                            elseif ($inst) { ' Changes apply when you click Update.' } else { ' Ticked add-ons are installed with this game only.' })

    $btnInstall.Text = $(if ($inst) { 'Update' } else { 'Install' })
    $btnInstall.Enabled = ($cmbProfile.Items.Count -gt 0) -and (Test-Path -LiteralPath $g.installDir)
    $btnUninstall.Enabled = [bool]$inst
    $btnFolder.Enabled = Test-Path -LiteralPath $g.installDir
    $btnRemove.Enabled = -not $inst
}

function Refresh-Gallery([string]$keepDir) {
    Sync-Registry
    $sl = @(Repair-StreamlineHooks)
    if ($sl.Count) { $script:StreamlineFixed = $sl }
    $installs = @(Get-Installs); $map = @{}
    foreach ($i in $installs) { $map[(Format-Dir $i.gameDir).ToLower()] = $i }

    # Adopt installs that aren't in the gallery yet (made before scanning, or in older versions)
    $changed = $false
    foreach ($i in $installs) {
        $d = Format-Dir $i.gameDir
        if (-not (Test-Path -LiteralPath $d)) { continue }
        if (-not (@($script:Games) | Where-Object { (Format-Dir $_.installDir) -ieq $d })) {
            $g = Analyze-Game (Get-FolderGameName $d) $d 'Manual' -Force
            if ($g) { $g = Repair-Game $g; $g.installDir = $d; $script:Games += $g; $changed = $true }
        }
    }
    if ($changed) { Save-Games $script:Games }

    $profiles = @(Get-Profiles)
    $q = $txtSearch.Text.Trim()
    $games = @($script:Games | Where-Object { -not $q -or $_.name -like "*$q*" } | Sort-Object name)

    $old = $list.LargeImageList
    $il = New-Object Windows.Forms.ImageList
    $il.ImageSize = New-Object Drawing.Size(140, 200); $il.ColorDepth = 'Depth32Bit'
    $list.BeginUpdate()
    $list.Items.Clear()
    $idx = 0; $selItem = $null
    foreach ($g in $games) {
        $st = Get-State $g $map $profiles
        $risky = ((Get-GameRisk $g).level -ne 'none')
        $il.Images.Add((Get-Tile $g $st $risky))
        $it = New-Object Windows.Forms.ListViewItem($g.name, $idx)
        $it.Tag = $g
        $it.Group = if ($st -eq 'installed') { $grpInstalled } elseif ($risky) { $grpRisk } else { switch ($st) { 'ready' { $grpReady } 'noprofile' { $grpNoProf } default { $grpOther } } }
        [void]$list.Items.Add($it)
        if ($keepDir -and $g.dir -ieq $keepDir) { $selItem = $it }
        $idx++
    }
    $list.LargeImageList = $il
    Set-IconSpacing $list 176 268
    $list.EndUpdate()
    if ($old) { $old.Dispose() }
    $lblEmpty.Visible = ($games.Count -eq 0)
    $lblCount.Text = "$(@($script:Games).Count) games  |  $($installs.Count) installed"
    Update-Status
    if ($script:Views.ContainsKey('home') -and $script:Views['home'].Visible) { Fill-Home }
    if ($selItem) { $selItem.Selected = $true; $selItem.EnsureVisible() } else { $script:Sel = $null; Show-Details }
    Show-Log
}

function Show-ScanDialog {
    $s = Get-Settings
    $dlg = New-Object Windows.Forms.Form; Set-DarkTitle $dlg $true
    $dlg.Text = 'Scan for games'; $dlg.Size = New-Object Drawing.Size(500, 530); $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $cPanel; $dlg.ForeColor = $cText; $dlg.Font = $fUI
    $h = New-Lbl 'Where should I look?' $fBig $cText 0; $h.Location = New-Object Drawing.Point(20, 16)
    $sub = New-Lbl "Tick the drives to scan - Steam, Epic and GOG libraries on them are found automatically. 'Add folder' adds a custom game library; unticked folders are forgotten." $fSmall $cMuted 440
    $sub.Location = New-Object Drawing.Point(22, 52)
    $clb = New-Object Windows.Forms.CheckedListBox
    $clb.Location = New-Object Drawing.Point(22, 100); $clb.Size = New-Object Drawing.Size(440, 195); $clb.CheckOnClick = $true
    $clb.BackColor = $cCard; $clb.ForeColor = $cText; $clb.BorderStyle = 'None'; $clb.Font = $fUI
    $paths = New-Object Collections.ArrayList
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -eq 'Fixed' -and $d.IsReady) {
            $label = if ($d.VolumeLabel) { $d.VolumeLabel } else { 'Local Disk' }
            $free = [math]::Round($d.AvailableFreeSpace / 1GB)
            [void]$paths.Add($d.Name)
            $on = ($null -eq $s.drives) -or ($s.drives -contains $d.Name)
            [void]$clb.Items.Add("$($d.Name)   $label   ($free GB free)", $on)
        }
    }
    foreach ($c in $s.customRoots) { [void]$paths.Add($c); [void]$clb.Items.Add("Folder: $c", $true) }
    $chk = New-Object Windows.Forms.CheckBox
    $chk.Text = 'Download cover art from Steam (sends game names to store.steampowered.com)'; $chk.Checked = [bool]$s.fetchArt
    $chk.Location = New-Object Drawing.Point(22, 302); $chk.Size = New-Object Drawing.Size(440, 30); $chk.ForeColor = $cMuted; $chk.Font = $fSmall
    $chkMods = New-Object Windows.Forms.CheckBox
    $chkMods.Text = 'Match RenoDX HDR mods (downloads the mod list from the RenoDX GitHub wiki)'; $chkMods.Checked = [bool]$s.matchMods
    $chkMods.Location = New-Object Drawing.Point(22, 336); $chkMods.Size = New-Object Drawing.Size(440, 30); $chkMods.ForeColor = $cMuted; $chkMods.Font = $fSmall
    $chkStore = New-Object Windows.Forms.CheckBox
    $chkStore.Text = 'Check the Steam store for multiplayer / anti-cheat (sends game IDs to store.steampowered.com)'; $chkStore.Checked = [bool]$s.checkStore
    $chkStore.Location = New-Object Drawing.Point(22, 366); $chkStore.Size = New-Object Drawing.Size(440, 30); $chkStore.ForeColor = $cMuted; $chkStore.Font = $fSmall
    $bAdd = New-Btn 'Add folder...' 120 $false; $bAdd.Location = New-Object Drawing.Point(22, 402)
    $bGo  = New-Btn 'Start scan' 120 $true;   $bGo.Location = New-Object Drawing.Point(222, 442)
    $bNo  = New-Btn 'Cancel' 100 $false;      $bNo.Location = New-Object Drawing.Point(362, 442)
    $bGo.DialogResult = 'OK'; $bNo.DialogResult = 'Cancel'
    $dlg.AcceptButton = $bGo; $dlg.CancelButton = $bNo
    $bAdd.Add_Click({
        $p = Select-FolderPath 'Add a folder to scan' 'Paste the path of a folder that CONTAINS your game folders (e.g. D:\Games), or of a single game folder.'
        if ($p) { [void]$paths.Add($p); [void]$clb.Items.Add("Folder: $p", $true) }
    }.GetNewClosure())
    $dlg.Controls.AddRange(@($h, $sub, $clb, $chk, $chkMods, $chkStore, $bAdd, $bGo, $bNo))
    $ok = ($dlg.ShowDialog($form) -eq 'OK')
    $drives = @(); $custom = @()
    for ($i = 0; $i -lt $paths.Count; $i++) {
        if (-not $clb.GetItemChecked($i)) { continue }
        if ($paths[$i] -match '^[A-Za-z]:\\$') { $drives += $paths[$i] } else { $custom += $paths[$i] }
    }
    $fetch = [bool]$chk.Checked; $mods = [bool]$chkMods.Checked; $store = [bool]$chkStore.Checked
    $dlg.Dispose()
    if (-not $ok) { return $null }
    Save-Settings ([pscustomobject]@{ drives = $drives; customRoots = $custom; fetchArt = $fetch; matchMods = $mods; checkStore = $store })
    return @{ Drives = $drives; Custom = $custom; FetchArt = $fetch; Mods = $mods; Store = $store }
}

function Start-ScanUI {
    $sel = Show-ScanDialog
    if (-not $sel) { return }
    if ($sel.Drives.Count -eq 0 -and $sel.Custom.Count -eq 0) { [void][Windows.Forms.MessageBox]::Show('Nothing selected to scan.', 'DLSS 5 Deploy'); return }

    $r = Invoke-WithProgress 'Starting scan...' 'scan' @{ Drives = [string[]]$sel.Drives; Custom = [string[]]$sel.Custom; Fetch = [bool]$sel.FetchArt; Mods = [bool]$sel.Mods; Store = [bool]$sel.Store } $true
    $script:ModCatalog = @(Get-ModCatalog)
    $res = @($r.Result | Where-Object { $_ } | ForEach-Object { Repair-Game $_ })
    # keep choices made in the app (risk override, extra add-ons) when a game is re-scanned
    foreach ($n in $res) {
        $o = @($script:Games | Where-Object { (Format-Dir $_.dir) -ieq (Format-Dir $n.dir) }) | Select-Object -First 1
        if ($o) { $n.riskOverride = [string]$o.riskOverride; if ($o.extrasChosen) { $n.extras = @($o.extras); $n.extrasChosen = $true } }
    }

    # Merge: new results replace old entries for the scanned locations; manual entries stay unless a scan found the same game
    $resDirs = @{}; $resInst = @{}
    foreach ($g in $res) { $resDirs[(Format-Dir $g.dir).ToLower()] = $true; $resInst[(Format-Dir $g.installDir).ToLower()] = $true }
    $scanned = @($sel.Drives) + @($sel.Custom)
    $wasCancelled = [bool]$r.Cancel
    $manual = @($script:Games | Where-Object {
        $_.source -eq 'Manual' -and -not $resDirs.ContainsKey((Format-Dir $_.dir).ToLower()) -and -not $resInst.ContainsKey((Format-Dir $_.installDir).ToLower())
    })
    $keepOld = @($script:Games | Where-Object {
        $_.source -ne 'Manual' -and -not $resDirs.ContainsKey((Format-Dir $_.dir).ToLower()) -and
        ($wasCancelled -or -not (Test-UnderRoot $_.dir $scanned))
    })
    $script:Games = @($res) + $manual + $keepOld
    Save-Games $script:Games
    Refresh-Gallery ''
}

# ================= views =================
function Show-View([string]$name) {
    foreach ($k in @($script:Views.Keys)) { if ($k -ne $name) { $script:Views[$k].Visible = $false } }
    $script:Views[$name].Visible = $true
    foreach ($k in @($script:NavBtns.Keys)) { $script:NavBtns[$k].Tag.active = ($k -eq $name); $script:NavBtns[$k].Invalidate() }
    switch ($name) { 'home' { Fill-Home } 'history' { Fill-History } 'addons' { Fill-Addons } 'settings' { Fill-Settings } }
}

function Update-Status {
    $n = @($script:Games).Count; $i = @(Get-Installs).Count
    $script:StatusInfo.sub = "$i of $n games installed"
    $script:StatusInfo.frac = $(if ($n) { [double]$i / $n } else { 0.0 })
    $script:StatusCard.Invalidate()
}

function Open-Game([string]$dir) {
    Show-View 'games'
    foreach ($it in $list.Items) { if ([string]$it.Tag.dir -ieq $dir) { $it.Selected = $true; $it.EnsureVisible(); break } }
}

function Fill-Home {
    $fl = $script:RecentFlow
    $fl.SuspendLayout()
    foreach ($c in @($fl.Controls)) { $fl.Controls.Remove($c); $c.Dispose() }
    $installs = @(Get-Installs)
    $map = @{}; foreach ($i in $installs) { $map[(Format-Dir $i.gameDir).ToLower()] = $true }
    $profiles = @(Get-Profiles)
    $ordered = New-Object Collections.ArrayList
    $dated = @($installs | ForEach-Object {
        $w = [datetime]::MinValue
        try { $w = (Get-Item -LiteralPath (Join-Path $_.gameDir $ManifestName) -ErrorAction Stop).LastWriteTime } catch { }
        [pscustomobject]@{ Dir = $_.gameDir; When = $w }
    } | Sort-Object When -Descending)
    foreach ($d in $dated) {
        $g = @($script:Games | Where-Object { (Format-Dir $_.installDir) -ieq (Format-Dir $d.Dir) }) | Select-Object -First 1
        if ($g) { [void]$ordered.Add($g) }
    }
    foreach ($g in @($script:Games | Select-Object -Last 8)) { if (-not $ordered.Contains($g)) { [void]$ordered.Add($g) } }
    $n = 0
    foreach ($g in $ordered) {
        if ($n -ge 4) { break }
        $n++
        $st = Get-State $g $map $profiles
        $risky = ((Get-GameRisk $g).level -ne 'none')
        $c = New-Object Windows.Forms.Panel
        $c.Size = New-Object Drawing.Size(280, 92); $c.BackColor = $cBg; $c.Margin = New-Object Windows.Forms.Padding(0, 0, 14, 0)
        $c.Cursor = [Windows.Forms.Cursors]::Hand; $c.Tag = [string]$g.dir
        Set-DoubleBuffered $c
        $c.add_Paint({ param($s, $e)
            $gr = $e.Graphics; $gr.SmoothingMode = 'AntiAlias'
            $path = New-RoundPath 0 0 ($s.Width - 1) ($s.Height - 1) 16
            $br = New-Object Drawing.SolidBrush $script:cPanel; $gr.FillPath($br, $path); $br.Dispose(); $path.Dispose() })
        $pb = New-Object Windows.Forms.PictureBox
        $pb.Size = New-Object Drawing.Size(52, 74); $pb.Location = New-Object Drawing.Point(12, 9); $pb.SizeMode = 'Zoom'; $pb.BackColor = $cPanel
        $pb.Image = Get-Tile $g $st $risky
        $nl = New-Object Windows.Forms.Label
        $nl.AutoSize = $false; $nl.AutoEllipsis = $true; $nl.Size = New-Object Drawing.Size(196, 24); $nl.Location = New-Object Drawing.Point(74, 18)
        $nl.Font = $fBold; $nl.ForeColor = $cText; $nl.BackColor = $cPanel; $nl.Text = [string]$g.name
        $sl = New-Object Windows.Forms.Label
        $sl.AutoSize = $false; $sl.Size = New-Object Drawing.Size(196, 20); $sl.Location = New-Object Drawing.Point(74, 46); $sl.Font = $fSmall; $sl.BackColor = $cPanel
        switch ($st) {
            'installed' { $sl.Text = 'Installed'; $sl.ForeColor = $cGreen }
            'ready'     { $sl.Text = 'Ready to install'; $sl.ForeColor = $cAccent }
            'noprofile' { $sl.Text = 'Needs a profile'; $sl.ForeColor = $cWarn }
            default     { $sl.Text = 'Not compatible / unknown'; $sl.ForeColor = $cMuted }
        }
        foreach ($x in @($pb, $nl, $sl)) { $x.Tag = [string]$g.dir; $x.Cursor = [Windows.Forms.Cursors]::Hand; $x.Add_Click({ Open-Game ([string]$this.Tag) }); $c.Controls.Add($x) }
        $c.Add_Click({ Open-Game ([string]$this.Tag) })
        $fl.Controls.Add($c)
    }
    if ($n -eq 0) {
        $e = New-Lbl "No games yet - drop a game folder above, or use Games > Scan drives." $fUI $cMuted 0
        $e.Margin = New-Object Windows.Forms.Padding(4, 10, 0, 0)
        $fl.Controls.Add($e)
    }
    $fl.ResumeLayout()
    Show-Log
}

function Fill-History {
    $lvHist.Items.Clear()
    $rows = @(Get-Installs | ForEach-Object {
        $gi = $_
        $g = @($script:Games | Where-Object { (Format-Dir $_.installDir) -ieq (Format-Dir $gi.gameDir) }) | Select-Object -First 1
        $w = $null
        try { $w = (Get-Item -LiteralPath (Join-Path $gi.gameDir $ManifestName) -ErrorAction Stop).LastWriteTime } catch { }
        [pscustomobject]@{ Name = $(if ($g) { $g.name } else { Split-Path $gi.gameDir -Leaf }); Profile = [string]$gi.profile; When = $w; Dir = [string]$gi.gameDir; GameDir = $(if ($g) { [string]$g.dir } else { '' }) }
    } | Sort-Object { if ($_.When) { $_.When } else { [datetime]::MinValue } } -Descending)
    foreach ($r in $rows) {
        $it = New-Object Windows.Forms.ListViewItem($r.Name)
        foreach ($v in @($r.Profile, $(if ($r.When) { $r.When.ToString('yyyy-MM-dd HH:mm') } else { '' }), $r.Dir)) { [void]$it.SubItems.Add([string]$v) }
        $it.Tag = $r.GameDir
        [void]$lvHist.Items.Add($it)
    }
    if ($rows.Count -eq 0) { $it = New-Object Windows.Forms.ListViewItem('Nothing installed yet.'); $it.ForeColor = $cMuted; [void]$lvHist.Items.Add($it) }
}

function Fill-Addons {
    $lvAddons.Items.Clear()
    foreach ($r in (Get-ComponentList | Sort-Object Kind, Where, Name)) {
        $it = New-Object Windows.Forms.ListViewItem($r.Where)
        foreach ($v in @($r.Display, $r.Scope, $r.Version, "$($r.SizeMB) MB", $r.Modified)) { [void]$it.SubItems.Add([string]$v) }
        [void]$lvAddons.Items.Add($it)
    }
}

function Fill-Settings {
    $s = Get-Settings
    $cr = @($s.customRoots | Where-Object { $_ })
    $dr = $(if ($s.drives) { (@($s.drives) -join ', ') } else { 'all fixed drives' })
    $script:SetDesc['scan'].Text = "Drives: $dr$(if ($cr.Count) { '   Folders: ' + ($cr -join ', ') })`r`nCover art: $(if ($s.fetchArt) { 'on' } else { 'off' })   RenoDX mod matching: $(if ($s.matchMods) { 'on' } else { 'off' })   Steam store check: $(if ($s.checkStore) { 'on' } else { 'off' })"
    $script:SetDesc['profiles'].Text = "$Payload`r`nProfiles: $((@(Get-Profiles)) -join ', ')"
    $script:SetDesc['log'].Text = $LogFile
    $rsDll = Join-Path $VkSource 'ReShade64.dll'
    $script:SetDesc['reshade'].Text = "Version in the profiles: $(if (Test-Path -LiteralPath $rsDll) { Get-FileVersionText $rsDll } else { 'not found' })`r`nUpdate it from Add-ons > Manage components > Update ReShade."
    $script:SetDesc['library'].Text = "$(@($script:Games).Count) games in the list, $(@(Get-Installs).Count) installed."
}

function Resolve-FolderInput([string]$text) {
    $t = ([string]$text).Trim().Trim('"').Trim("'").Trim()
    if (-not $t) { return $null }
    $t = [Environment]::ExpandEnvironmentVariables($t)
    try {
        if (Test-Path -LiteralPath $t -PathType Container) { return (Get-Item -LiteralPath $t).FullName }
        if (Test-Path -LiteralPath $t -PathType Leaf) { return (Split-Path (Get-Item -LiteralPath $t).FullName -Parent) }
    } catch { }
    return $null
}

function Select-FolderPath([string]$title, [string]$hint) {
    # A small dialog with an address bar (paste a full path) plus a Browse button
    $dlg = New-Object Windows.Forms.Form; Set-DarkTitle $dlg $true
    $dlg.Text = $title; $dlg.Size = New-Object Drawing.Size(640, 250); $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $cPanel; $dlg.ForeColor = $cText; $dlg.Font = $fUI; $dlg.AllowDrop = $true
    $h = New-Lbl $title $fBig $cText 0; $h.Location = New-Object Drawing.Point(20, 16)
    $sub = New-Lbl $hint $fSmall $cMuted 580; $sub.Location = New-Object Drawing.Point(22, 52)
    $box = New-Object Windows.Forms.TextBox
    $box.Location = New-Object Drawing.Point(22, 96); $box.Size = New-Object Drawing.Size(480, 28)
    $box.BackColor = $cCard; $box.ForeColor = $cText; $box.BorderStyle = 'FixedSingle'; $box.Font = $fUI; $box.AllowDrop = $true
    $bBrowse = New-Btn 'Browse...' 100 $false; $bBrowse.Location = New-Object Drawing.Point(512, 91)
    $msg = New-Lbl '' $fSmall $cWarn 580; $msg.Location = New-Object Drawing.Point(22, 132)
    $bOk = New-Btn 'OK' 100 $true; $bOk.Location = New-Object Drawing.Point(402, 162)
    $bNo = New-Btn 'Cancel' 100 $false; $bNo.Location = New-Object Drawing.Point(512, 162)
    $bNo.DialogResult = 'Cancel'; $dlg.CancelButton = $bNo; $dlg.AcceptButton = $bOk
    # start with a path from the clipboard when it is a real folder
    try { $clip = Resolve-FolderInput ([Windows.Forms.Clipboard]::GetText()); if ($clip) { $box.Text = $clip } } catch { }
    $drop = { param($s, $e) $p = @($e.Data.GetData([Windows.Forms.DataFormats]::FileDrop)) | Select-Object -First 1; if ($p) { $r = Resolve-FolderInput ([string]$p); if ($r) { $box.Text = $r } } }.GetNewClosure()
    $enter = { param($s, $e) if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = 'Copy' } }
    $dlg.add_DragEnter($enter); $dlg.add_DragDrop($drop); $box.add_DragEnter($enter); $box.add_DragDrop($drop)
    $bBrowse.Add_Click({
        $fb = New-Object Windows.Forms.FolderBrowserDialog
        $fb.Description = $hint
        $start = Resolve-FolderInput $box.Text
        if ($start) { $fb.SelectedPath = $start }
        if ($fb.ShowDialog() -eq 'OK') { $box.Text = $fb.SelectedPath }
    }.GetNewClosure())
    $bOk.Add_Click({
        $r = Resolve-FolderInput $box.Text
        if ($r) { $dlg.Tag = $r; $dlg.DialogResult = 'OK' } else { $msg.Text = 'That folder was not found - check the path.' }
    }.GetNewClosure())
    $dlg.Controls.AddRange(@($h, $sub, $box, $bBrowse, $msg, $bOk, $bNo))
    $dlg.add_Shown({ $box.Focus(); $box.SelectAll() }.GetNewClosure())
    $res = $null
    if ($dlg.ShowDialog($form) -eq 'OK') { $res = [string]$dlg.Tag }
    $dlg.Dispose()
    return $res
}

function Add-GameFolder([string]$dir) {
    $r = Invoke-WithProgress "Analysing $(Split-Path $dir -Leaf)..." 'addgame' @{ Dir = $dir; Fetch = [bool](Get-Settings).fetchArt } $false
    $g = @($r.Result | Where-Object { $_ }) | Select-Object -First 1
    if (-not $g) { [void][Windows.Forms.MessageBox]::Show("Could not analyse that folder.`n$($r.Error)", 'DLSS 5 Deploy'); return }
    $g = Repair-Game $g
    $script:Games = @($script:Games | Where-Object { (Format-Dir $_.dir) -ine (Format-Dir $g.dir) }) + $g
    Save-Games $script:Games
    Show-View 'games'
    Refresh-Gallery $g.dir
}

function Pick-GameFolder {
    $p = Select-FolderPath 'Add a game' 'Paste the full path to the game folder (or drag the folder onto this window), or use Browse.'
    if ($p) { Add-GameFolder $p }
}

# ================= events =================
$list.Add_SelectedIndexChanged({
    if ($list.SelectedItems.Count -gt 0) { $script:Sel = $list.SelectedItems[0].Tag } else { $script:Sel = $null }
    Show-Details
})

# Debounce search so the gallery isn't rebuilt on every keystroke
$searchTimer = New-Object Windows.Forms.Timer; $searchTimer.Interval = 250
$searchTimer.Add_Tick({ $searchTimer.Stop(); Refresh-Gallery $(if ($script:Sel) { $script:Sel.dir } else { '' }) })
$txtSearch.Add_TextChanged({ $searchTimer.Stop(); $searchTimer.Start() })

$btnScan.Add_Click({ Start-ScanUI })
$btnUpdate.Add_Click({ Show-UpdateDialog; Fill-Addons })
$btnRisk.Add_Click({
    $g = $script:Sel; if (-not $g) { return }
    $rk = Get-GameRisk $g
    if ($g.riskOverride) { $g.riskOverride = '' }
    elseif ($rk.level -ne 'none') {
        $a = [Windows.Forms.MessageBox]::Show("Mark $($g.name) as safe?`n`nOnly do this if you play it offline / single-player. Anti-cheat can still ban you if you go online with these files installed.", 'Mark as safe', 'YesNo', 'Warning', 'Button2')
        if ($a -ne 'Yes') { return }
        $g.riskOverride = 'safe'
    } else { $g.riskOverride = 'risky' }
    Save-Games $script:Games
    Refresh-Gallery $g.dir
})
$btnModPage.Add_Click({
    $u = if ($script:SelMod) { $script:SelMod.link } else { $ModsWiki }
    if ($script:SelMod -and -not $script:SelMod.manual -and $script:SelMod.entry.kind -ne 'external') { $u = $ModsWiki }
    Start-Process $u
})
$clbExtras.Add_ItemCheck({
    param($s, $e)
    if ($script:FillingExtras -or -not $script:Sel) { return }
    # ItemCheck fires before the change - work out the new set and remember it for this game
    $name = [string]$clbExtras.Items[$e.Index]
    $set = @(Get-CheckedExtras | Where-Object { $_ -ne $name })
    if ($e.NewValue -eq 'Checked') { $set += $name }
    $script:Sel.extras = @($set); $script:Sel.extrasChosen = $true
    Save-Games $script:Games
})

$btnAdd.Add_Click({ Pick-GameFolder })
$btnBrowse.Add_Click({ Pick-GameFolder })
$dropEnter = { param($s, $e) if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = 'Copy' } }
$dropDo = {
    param($s, $e)
    $items = @($e.Data.GetData([Windows.Forms.DataFormats]::FileDrop)) | Where-Object { $_ }
    if (-not $items) { return }
    $script:DropPaths = @($items | ForEach-Object { Resolve-FolderInput ([string]$_) } | Where-Object { $_ })
    if (-not $script:DropPaths) { return }
    [void]$form.BeginInvoke([Action]{ foreach ($d in $script:DropPaths) { Add-GameFolder $d } })
}
function Enable-DropTarget($c) {
    if ($c -is [Windows.Forms.TextBox]) { return }
    $c.AllowDrop = $true; $c.add_DragEnter($dropEnter); $c.add_DragDrop($dropDo)
    foreach ($k in $c.Controls) { Enable-DropTarget $k }
}
Enable-DropTarget $form
$lvHist.Add_DoubleClick({ if ($lvHist.SelectedItems.Count -gt 0 -and $lvHist.SelectedItems[0].Tag) { Open-Game ([string]$lvHist.SelectedItems[0].Tag) } })
$btnScan2.Add_Click({ Start-ScanUI; Fill-Settings })
$btnLog2.Add_Click({ if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe "`"$LogFile`"" } })

$btnProfiles.Add_Click({
    if (-not (Test-Path -LiteralPath $Payload)) { New-Item -ItemType Directory -Path $Payload -Force | Out-Null }
    Start-Process explorer.exe "`"$Payload`""
})

$btnInstall.Add_Click({
    $g = $script:Sel; if (-not $g) { return }
    $prof = [string]$cmbProfile.SelectedItem
    if (-not $prof) { [void][Windows.Forms.MessageBox]::Show('No profile available in the payload folder.', 'DLSS 5 Deploy'); return }
    $pb = Get-ProfileBits $prof
    if ($g.bits -and $pb -and $pb -ne [int]$g.bits) {
        [void][Windows.Forms.MessageBox]::Show("'$prof' is a $pb-bit profile, but $($g.name) is a $($g.bits)-bit game - its DLLs can't load.`n`nCreate the $($g.bits)-bit profiles with Update components > Update ReShade.", 'Wrong profile', 'OK', 'Error')
        return
    }
    $best = $script:SelBest
    if (-not $best) {
        $a = [Windows.Forms.MessageBox]::Show("No compatible profile was detected for $($g.name).`n`nInstall '$prof' anyway?", 'Unknown compatibility', 'YesNo', 'Warning')
        if ($a -ne 'Yes') { return }
    } elseif ($prof -ne $best) {
        $a = [Windows.Forms.MessageBox]::Show("The detected best match for $($g.name) is '$best', but you chose '$prof'.`n`nInstall anyway?", 'Different profile', 'YesNo', 'Warning')
        if ($a -ne 'Yes') { return }
    }
    $meta = Get-AddonMeta
    $specific = @(Get-CheckedExtras | Where-Object { -not (Test-UniversalAddon $_ $meta) })
    if ($specific.Count -gt 1) {
        $a = [Windows.Forms.MessageBox]::Show("You ticked $($specific.Count) game-specific add-ons:`n$($specific -join "`n")`n`nThese are usually separate RenoDX HDR mods for the same game and will conflict if loaded together. Install them all anyway?", 'Possible conflict', 'YesNo', 'Warning', 'Button2')
        if ($a -ne 'Yes') { return }
    }
    $rk = Get-GameRisk $g
    if ($rk.level -ne 'none') {
        $a = [Windows.Forms.MessageBox]::Show("$($g.name) has $(if ($rk.level -eq 'high') { 'anti-cheat protection' } else { 'online multiplayer' }):`n$($rk.reasons -join "`n")`n`nReShade, RenoDX and swapped DLLs can be detected by anti-cheat and get your account BANNED. Only use them in offline / single-player modes, and remove them (Uninstall) before playing online.`n`nInstall anyway?",
            'Ban risk', 'YesNo', 'Warning', 'Button2')
        if ($a -ne 'Yes') { return }
    }
    $mm = $script:SelMod
    if ($mm -and $mm.manual) {
        $a = [Windows.Forms.MessageBox]::Show("Manual installation needed for the RenoDX HDR mod:`n$($mm.entry.mod)`n`n$($mm.why)`n$(if ($mm.entry.note) { 'Wiki note: ' + $mm.entry.note + "`n" })`nLink: $($mm.link)`n`nYES = open that page and continue installing the rest`nNO = continue without the HDR mod`nCANCEL = stop",
            'Manual intervention needed', 'YesNoCancel', 'Information')
        if ($a -eq 'Cancel') { return }
        if ($a -eq 'Yes') { Start-Process $mm.link }
    }
    $r = Invoke-WithProgress "Installing $prof to $($g.name)..." 'install' @{ Dir = $g.installDir; Profile = $prof; DlssDirs = [string[]]@(Get-GameDlssDirs $g); Extras = [string[]]@(Get-CheckedExtras)
                                                                       ModUrl = $(if ($mm) { $mm.url } else { '' }); ModFile = $(if ($mm) { $mm.file } else { '' })
                                                                       VulkanExe = $(if ($g.vulkan) { [string]$g.exe } else { '' }) } $false
    if ($r.Error) {
        [void][Windows.Forms.MessageBox]::Show("Install failed:`n$($r.Error)`n`nIf the game is running, close it and try again. Anything already copied is tracked and can be uninstalled.", 'Install failed', 'OK', 'Error')
    }
    Refresh-Gallery $g.dir
})

$btnUninstall.Add_Click({
    $g = $script:Sel; if (-not $g) { return }
    $a = [Windows.Forms.MessageBox]::Show("Remove DLSS 5 Deploy files from:`n$($g.installDir)`n`nOriginal files that were replaced will be restored.", 'Confirm uninstall', 'YesNo', 'Question')
    if ($a -ne 'Yes') { return }
    $r = Invoke-WithProgress "Uninstalling from $($g.name)..." 'uninstall' @{ Dir = $g.installDir } $false
    if ($r.Error) { [void][Windows.Forms.MessageBox]::Show("Uninstall incomplete:`n$($r.Error)", 'Uninstall', 'OK', 'Warning') }
    Refresh-Gallery $g.dir
})

$btnFolder.Add_Click({ if ($script:Sel -and (Test-Path -LiteralPath $script:Sel.installDir)) { Start-Process explorer.exe "`"$($script:Sel.installDir)`"" } })

$btnRemove.Add_Click({
    if (-not $script:Sel) { return }
    $d = $script:Sel.dir
    $script:Games = @($script:Games | Where-Object { $_.dir -ine $d }); Save-Games $script:Games
    Refresh-Gallery ''
})

$btnLog.Add_Click({ if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe "`"$LogFile`"" } })

$form.Add_Shown({ Refresh-Gallery ''; Show-View 'home' })
[void]$form.ShowDialog()
