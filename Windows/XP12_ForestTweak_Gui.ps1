<#
  XP12 Forest Tweak  -  Windows window
  Version 1.7.1 (2026-12-15)   https://github.com/E11i0t09/xp12-forest-tweak

  The window for XP12_ForestTweak.ps1. All the work is done by the functions of XP12_ForestTweak.ps1
  (the same as in the console menu); this file only shows them in a window:
  - the tool runs in a second PowerShell runspace, so the window stays usable while it works
  - its text output goes to the log of the window, its progress to the progress bar, and its
    questions ([Y/n]) become dialogs
  - update check at start; "Update now" downloads the new version from GitHub, checks its SHA-256
    against the checksum GitHub publishes, and installs it (Setup: runs the new setup silently;
    ZIP without installation: replaces the own files, old ones are kept until it worked)

  Start: Start_ForestTweak.bat or the shortcut "Forest Tweak". Console menu: Start_ForestTweak_Console.bat
  The console window behind it is hidden as soon as the window shows (it comes back after a start error).
  (c) E11i0t09. Free community project, not for sale. License: CC BY-NC-SA 4.0 with additional permission (free use also for companies and flight schools), see the LICENSE file.
#>
param([string]$XPlane = '', [switch]$UninstallRestore)

$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
$Core = Join-Path $Here 'XP12_ForestTweak.ps1'
$GuiVersion = '1.7.1'
$Repo = 'E11i0t09/xp12-forest-tweak'
$Dot = [string][char]0xB7; $Bul = [string][char]0x2022      # middle dot and bullet (the file stays plain ASCII)
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

function Show-Fatal([string]$msg) { [void][System.Windows.MessageBox]::Show($msg, 'XP12 Forest Tweak', 'OK', 'Error') }
if (-not (Test-Path -LiteralPath $Core)) { Show-Fatal 'XP12_ForestTweak.ps1 was not found next to this file. Please unzip or install the tool again.'; exit 1 }

# ---------------------------------------------------------------- shared state window <-> worker
$sync = [hashtable]::Synchronized(@{
    Log = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    Ask = $null; Answer = $null; Prog = $null; Mute = $false; AutoYes = $false
    Part = ''; Capture = $null; CapPart = ''
})

# runs in the worker before the tool is loaded: Write-Host / Read-Host / Write-Progress of the tool go to the window
$WorkerBoot = @'
function global:Write-Host {
    param([Parameter(Position = 0, ValueFromRemainingArguments = $true)][object[]]$Object, [object]$ForegroundColor,
          [object]$BackgroundColor, [switch]$NoNewline, [object]$Separator = ' ')
    $t = (@($Object) | ForEach-Object { "$_" }) -join $Separator
    if ($null -ne $sync.Capture) {
        $t = $sync.CapPart + $t
        if ($NoNewline) { $sync.CapPart = $t } else { $sync.CapPart = ''; [void]$sync.Capture.Add($t) }
        return
    }
    if ($sync.Mute) { return }
    $t = $sync.Part + $t
    if ($NoNewline) { $sync.Part = $t } else { $sync.Part = ''; $sync.Log.Enqueue($t) }
}
function global:Read-Host {
    param([Parameter(Position = 0)][object]$Prompt)
    if ($sync.AutoYes) { return 'y' }
    $sync.Answer = $null; $sync.Ask = [string]$Prompt
    while ($null -eq $sync.Answer) { Start-Sleep -Milliseconds 100 }
    $a = [string]$sync.Answer; $sync.Answer = $null; $sync.Ask = $null
    return $a
}
function global:Write-Progress {
    param([Parameter(Position = 0)][string]$Activity, [Parameter(Position = 1)][string]$Status, [int]$PercentComplete = -1,
          [int]$SecondsRemaining = -1, [switch]$Completed, [int]$Id = 0, [string]$CurrentOperation)
    if ($sync.Mute) { return }
    if ($Completed) { $sync.Prog = $null } else { $sync.Prog = @{ A = $Activity; S = $Status; P = $PercentComplete; R = $SecondsRemaining } }
}
function global:Get-GuiState {
    $off = Test-SwitchedOff $xp
    $st = $script:StCache
    if (-not $st) { $st = Get-ForestState $xp $targets; $script:StCache = $st }
    $ho = Get-HedgeOverview $xp
    $ki = Get-KnickInfo $xp
    $det = Get-HmDetect $xp
    $hasSh = [bool]($ho.Files.Count -or $det.Pro.Count -or $det.Free.Count)
    $hchoice = if ($hasSh -or (Test-HmMaps)) { Get-HedgeChoice $xp $ho.Overall } else { 'default' }
    $info = Get-HmInfo $xp
    $curC = @(); if ($info) { $curC = @($info.Countries) }
    $pc = @(); $proAll = 0
    if ($det.Pro.Count) {
        $opts = Get-ProCountries $xp      # returns its list as one object (,$opts): take it apart here
        $pc = @(foreach ($o in $opts) { [pscustomobject]@{ Key = $o[0]; Name = $o[1]; Tiles = $o[2] } })
        $proAll = (Get-HmProTiles $xp).Count
    }
    $ver = Get-XPVersion $xp
    $maps = @(foreach ($f in $HmFiles) { if (Get-HmFile $f[1]) { $f[0] } })      # official hedge maps shipped with the tool
    # hedge tiles the applied settings want but that are not built yet (e.g. a new hedge map came with an update)
    $hnew = 0
    if ($ki.On -and $info -and (Test-HmCurrent $info.Version) -and $info.Choice -ne 'default') {
        try {
            $pw = Get-HmWant $xp $info.Choice $info.Countries; $ch = Get-HmChanged $xp
            foreach ($t in $pw) { if (-not $info.Tiles.ContainsKey($t) -or $ch.Contains($t)) { $hnew++ } }      # 1.7: also tiles of changed map files
        } catch { $hnew = 0 }
    }
    $old = $ki.On -and (($info -and -not (Test-HmCurrent $info.Version)) -or -not (Test-HmCurrent (Get-KnickLibVersion $xp)))
    $sync.Capture = New-Object System.Collections.ArrayList; $sync.CapPart = ''
    try { Show-Status $xp $targets } finally { $lines = @($sync.Capture); $sync.Capture = $null }
    $fsx = Get-ForestSource $xp @($targets | Where-Object { (Rel $xp $_) -match '^Custom Scenery' })
    [pscustomobject]@{
        Version = $Version; XP = $xp; XPVer = $ver[1]; TestedXP = $TestedXP; Off = $off; TweakDir = (Get-TweakDir $xp)
        X = $st.X; H = $st.H; N = $st.N; NOrig = $st.NOrig; NReset = $st.NReset; NOld = $st.NOld; Files = $st.Files
        HasSh = $hasSh; Hedges = $hchoice; HedgeFiles = $ho.Files.Count; Countries = $curC; KnicksOn = $ki.On; OverlayOld = [bool]$old
        Pro = @($det.Pro); Free = @($det.Free); Both = @($det.Both); ProCountries = $pc; ProAll = $proAll
        GF = @($gf | ForEach-Object { Split-Path -Leaf $_ }); UseGF = $global:useGf
        Hint = $(if ($off) { '' } else { Get-HedgeHint $xp }); Veg = (Get-VegSlider $xp); Status = $lines
        ProOff = @($det.ProOff); FsCur = $fsx.Current; FsConts = @($fsx.Conts.Keys | ForEach-Object { [pscustomobject]@{ C = [string]$_; V = [string]$fsx.Conts[$_] } })
        MinFac = $MinFac; MinHeight = $MinHeight; Maps = $maps; HedgeNew = $hnew; NewMaps = @($(if ($hnew) { Get-HmNewMaps $xp } else { @() }))
    }
}
function global:Set-GuiTargets([bool]$use) {
    if ($use -ne $global:useGf) { $global:useGf = $use; $global:targets = @(Get-Targets $xp $gf $use); $script:StCache = $null }
}
'@

$iss = [initialsessionstate]::CreateDefault()
try { $iss.ExecutionPolicy = 'Bypass' } catch { }
$rs = [runspacefactory]::CreateRunspace($iss)
$rs.ThreadOptions = 'ReuseThread'
$rs.Open()
$rs.SessionStateProxy.SetVariable('sync', $sync)
$rs.SessionStateProxy.SetVariable('FdtLib', $true)
$rs.SessionStateProxy.SetVariable('CorePath', $Core)
$rs.SessionStateProxy.SetVariable('XPArg', $XPlane)


# ---------------------------------------------------------------- window layout (1.7: fixed 1100 x 660, fits 1366x768 and 1920x1080 at 150 %)
# Rows: header (name, version, hints) / main (steps left, page, summary right) / bar (Restore original, Discard, Apply).
# Rule: all option tiles of a group have the same size (UniformGrid + fixed Height), switches have a fixed size.
$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="XP12 Forest Tweak" Width="1100" Height="660" ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="13" Background="{DynamicResource Bg}" Foreground="{DynamicResource Txt}" UseLayoutRounding="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Bg" Color="#14181C"/><SolidColorBrush x:Key="Panel" Color="#1B2127"/><SolidColorBrush x:Key="Panel2" Color="#222A31"/>
    <SolidColorBrush x:Key="Bar" Color="#101316"/><SolidColorBrush x:Key="Line" Color="#2E3943"/><SolidColorBrush x:Key="Txt" Color="#E6EBEF"/>
    <SolidColorBrush x:Key="Mut" Color="#8F9BA6"/><SolidColorBrush x:Key="Acc" Color="#5FB36A"/><SolidColorBrush x:Key="Acc2" Color="#1F3324"/>
    <SolidColorBrush x:Key="AccStrong" Color="#3D8F4A"/><SolidColorBrush x:Key="Blue" Color="#3A6FA8"/><SolidColorBrush x:Key="Bd" Color="#3A444D"/>
    <SolidColorBrush x:Key="Btn" Color="#222A31"/><SolidColorBrush x:Key="WarnTxt" Color="#E0A84A"/><SolidColorBrush x:Key="Grey" Color="#3A444D"/>
    <SolidColorBrush x:Key="LogBg" Color="#101316"/><SolidColorBrush x:Key="LogTxt" Color="#D0D0D0"/><SolidColorBrush x:Key="BoxBg" Color="#101316"/>
    <SolidColorBrush x:Key="InfoBg" Color="#1F3040"/><SolidColorBrush x:Key="InfoBd" Color="#3D6A94"/>

    <Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style>
    <Style x:Key="H2" TargetType="TextBlock"><Setter Property="FontSize" Value="17"/><Setter Property="FontWeight" Value="SemiBold"/></Style>
    <Style x:Key="H2s" TargetType="TextBlock"><Setter Property="FontSize" Value="12"/><Setter Property="Foreground" Value="{DynamicResource Mut}"/><Setter Property="Margin" Value="10,5,0,0"/></Style>
    <Style x:Key="H3" TargetType="TextBlock"><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,8"/></Style>
    <Style x:Key="Small" TargetType="TextBlock"><Setter Property="FontSize" Value="11.5"/><Setter Property="Foreground" Value="{DynamicResource Mut}"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
    <Style x:Key="Card" TargetType="Border"><Setter Property="Background" Value="{DynamicResource Panel}"/><Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/><Setter Property="Padding" Value="14,11"/><Setter Property="Margin" Value="0,0,0,10"/></Style>

    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Txt}"/><Setter Property="Background" Value="{DynamicResource Btn}"/><Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
      <Setter Property="Padding" Value="16,7"/><Setter Property="Margin" Value="8,0,0,0"/><Setter Property="MinWidth" Value="90"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Acc}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pri" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{DynamicResource AccStrong}"/><Setter Property="BorderBrush" Value="{DynamicResource Acc}"/><Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="26,7"/>
    </Style>
    <Style x:Key="Ghost" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}"><Setter Property="Background" Value="Transparent"/></Style>
    <Style x:Key="Mini" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,2"/><Setter Property="MinWidth" Value="0"/><Setter Property="FontSize" Value="12"/><Setter Property="Margin" Value="6,0,0,0"/></Style>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="{DynamicResource Mut}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border Background="Transparent" Padding="{TemplateBinding Padding}"><ContentPresenter/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Txt}"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- option tile: all tiles of a group the same size (UniformGrid, fixed height) -->
    <Style x:Key="Tile" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{DynamicResource Txt}"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="Height" Value="50"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" Background="{DynamicResource Panel2}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="6" Padding="10,4">
          <ContentPresenter VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="{DynamicResource Acc2}"/><Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Acc}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Acc}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- switch: fixed 34 x 18, never shrinks -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Txt}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <DockPanel Background="Transparent" LastChildFill="True">
          <Grid DockPanel.Dock="Left" Width="34" Height="18" Margin="0,0,10,0" VerticalAlignment="Center">
            <Border x:Name="t" CornerRadius="9" Background="{DynamicResource Grey}"/>
            <Ellipse x:Name="k" Width="14" Height="14" Fill="White" HorizontalAlignment="Left" Margin="2,0,0,0"/></Grid>
          <ContentPresenter VerticalAlignment="Center"/></DockPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="t" Property="Background" Value="{DynamicResource AccStrong}"/>
            <Setter TargetName="k" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="k" Property="Margin" Value="0,0,2,0"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{DynamicResource Txt}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="b" Width="14" Height="14" CornerRadius="3" BorderThickness="1.4" BorderBrush="{DynamicResource Mut}" Background="{DynamicResource Panel}" Margin="0,0,6,0" VerticalAlignment="Center">
            <Path x:Name="p" Data="M2.5,7 L5.5,10 L11,3.5" Stroke="White" StrokeThickness="1.8" Visibility="Collapsed"/></Border>
          <ContentPresenter VerticalAlignment="Center"/></StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="{DynamicResource AccStrong}"/>
            <Setter TargetName="b" Property="BorderBrush" Value="{DynamicResource Acc}"/><Setter TargetName="p" Property="Visibility" Value="Visible"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- step in the navigation: number in a circle + name + small line -->
    <Style x:Key="Step" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{DynamicResource Mut}"/><Setter Property="Margin" Value="0,0,0,4"/><Setter Property="Cursor" Value="Hand"/><Setter Property="GroupName" Value="nav"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" CornerRadius="6" Padding="10,8" Background="Transparent">
          <DockPanel><Border x:Name="c" DockPanel.Dock="Left" Width="24" Height="24" CornerRadius="12" Background="{DynamicResource Grey}" Margin="0,0,10,0" VerticalAlignment="Center">
            <TextBlock Text="{TemplateBinding Tag}" Foreground="White" FontSize="12" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ContentPresenter VerticalAlignment="Center"/></DockPanel></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="{DynamicResource Panel2}"/>
            <Setter TargetName="c" Property="Background" Value="{DynamicResource AccStrong}"/><Setter Property="Foreground" Value="{DynamicResource Txt}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Txt}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Tool" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{DynamicResource Mut}"/><Setter Property="FontSize" Value="12.5"/><Setter Property="Cursor" Value="Hand"/><Setter Property="GroupName" Value="nav"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="b" CornerRadius="6" Padding="10,6" Background="Transparent"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="{DynamicResource Panel2}"/><Setter Property="Foreground" Value="{DynamicResource Txt}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Txt}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox"><Setter Property="Background" Value="{DynamicResource BoxBg}"/><Setter Property="Foreground" Value="{DynamicResource Txt}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Line}"/><Setter Property="Padding" Value="3,1"/><Setter Property="CaretBrush" Value="{DynamicResource Txt}"/></Style>
    <Style x:Key="Log" TargetType="TextBox"><Setter Property="Background" Value="{DynamicResource LogBg}"/><Setter Property="Foreground" Value="{DynamicResource LogTxt}"/>
      <Setter Property="FontFamily" Value="Consolas"/><Setter Property="FontSize" Value="12"/><Setter Property="IsReadOnly" Value="True"/><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="10,8,6,8"/><Setter Property="VerticalScrollBarVisibility" Value="Auto"/><Setter Property="HorizontalScrollBarVisibility" Value="Disabled"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
    <!-- dark scroll bars (the Windows ones are light grey) -->
    <Style TargetType="ScrollBar"><Setter Property="Background" Value="Transparent"/><Setter Property="Width" Value="10"/><Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Border Background="{TemplateBinding Background}"><Track x:Name="PART_Track" IsDirectionReversed="True">
          <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="#4A5661" CornerRadius="4" Margin="2"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
        </Track></Border></ControlTemplate></Setter.Value></Setter>
      <Style.Triggers><Trigger Property="Orientation" Value="Horizontal"><Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="10"/><Setter Property="MinHeight" Value="10"/>
        <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
          <Border Background="{TemplateBinding Background}"><Track x:Name="PART_Track" IsDirectionReversed="False">
            <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="#4A5661" CornerRadius="4" Margin="2"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
          </Track></Border></ControlTemplate></Setter.Value></Setter></Trigger></Style.Triggers></Style>
    <Style x:Key="Badge" TargetType="Border"><Setter Property="Background" Value="{DynamicResource Panel2}"/><Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="6"/><Setter Property="Padding" Value="10,2,4,2"/><Setter Property="Margin" Value="8,0,0,0"/><Setter Property="VerticalAlignment" Value="Center"/></Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="38"/><RowDefinition Height="*"/><RowDefinition Height="58"/></Grid.RowDefinitions>

    <!-- header (1.7: name and version only in the window title): hints (update, reset files, quick switch, hedges out of date) -->
    <Border Background="{DynamicResource Bar}" BorderBrush="{DynamicResource Line}" BorderThickness="0,0,0,1" Padding="14,0,10,0">
      <DockPanel LastChildFill="False">
        <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed">
          <TextBlock Text="XP12 Forest Tweak" FontWeight="SemiBold" FontSize="13.5"/>
          <TextBlock x:Name="VerText" Foreground="{DynamicResource Mut}" Margin="8,1,0,0"/></StackPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <Border x:Name="BnOff" Style="{StaticResource Badge}" Visibility="Collapsed"><StackPanel Orientation="Horizontal">
            <TextBlock x:Name="TxOff" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource WarnTxt}" Text="Original forests on (Quick switch)"/>
            <Button x:Name="BtOffBack" Style="{StaticResource Mini}" Content="Switch back"/></StackPanel></Border>
          <Border x:Name="BnReset" Style="{StaticResource Badge}" Visibility="Collapsed"><StackPanel Orientation="Horizontal">
            <TextBlock x:Name="TxReset" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource WarnTxt}"/>
            <Button x:Name="BtReset" Style="{StaticResource Mini}" Content="Apply again"/></StackPanel></Border>
          <Border x:Name="BnRe" Style="{StaticResource Badge}" Visibility="Collapsed"><StackPanel Orientation="Horizontal">
            <TextBlock x:Name="TxRe" VerticalAlignment="Center" FontSize="12"/>
            <Button x:Name="BtReApply" Style="{StaticResource Mini}" Content="Apply again"/>
            <Button x:Name="BtReLater" Style="{StaticResource Mini}" Content="Later"/></StackPanel></Border>
          <Border x:Name="BnMaps" Style="{StaticResource Badge}" Visibility="Collapsed"><StackPanel Orientation="Horizontal">
            <TextBlock x:Name="TxMaps" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource Acc}"/>
            <Button x:Name="BtMaps" Style="{StaticResource Mini}" Content="Build now"/>
            <Button x:Name="BtMapsLater" Style="{StaticResource Mini}" Content="Later"/></StackPanel></Border>
          <Border x:Name="BnHint" Style="{StaticResource Badge}" Visibility="Collapsed"><StackPanel Orientation="Horizontal">
            <TextBlock x:Name="TxHint" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource WarnTxt}"/>
            <Button x:Name="BtHint" Style="{StaticResource Mini}" Content="Bring up to date"/></StackPanel></Border>
          <Border x:Name="BnUpd" Style="{StaticResource Badge}" Visibility="Collapsed"><StackPanel Orientation="Horizontal">
            <TextBlock x:Name="TxUpd" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource Acc}"/>
            <Button x:Name="BtUpdNow" Style="{StaticResource Mini}" Content="Update now"/>
            <Button x:Name="BtUpdLater" Style="{StaticResource Mini}" Content="Later"/></StackPanel></Border>
          <TextBlock x:Name="TxOk" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource Acc}" Margin="10,0,0,0"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <Grid Grid.Row="1">
      <Grid.ColumnDefinitions><ColumnDefinition Width="196"/><ColumnDefinition Width="*"/><ColumnDefinition Width="252"/></Grid.ColumnDefinitions>

      <!-- steps and tools -->
      <Border Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Line}" BorderThickness="0,0,1,0" Padding="10,12">
        <DockPanel x:Name="NavPanel">
          <StackPanel DockPanel.Dock="Bottom">
            <RadioButton x:Name="NavSw" Style="{StaticResource Tool}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#x21C4;" Width="22" TextAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="Quick switch"/></StackPanel></RadioButton>
            <RadioButton x:Name="NavPf" Style="{StaticResource Tool}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#x2691;" Width="22" TextAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="Profiles"/></StackPanel></RadioButton>
            <RadioButton x:Name="NavChk" Style="{StaticResource Tool}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#x2692;" Width="22" TextAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="Check &amp; repair"/></StackPanel></RadioButton>
            <RadioButton x:Name="NavLog" Style="{StaticResource Tool}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#x2630;" Width="22" TextAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="Log / help"/></StackPanel></RadioButton>
          </StackPanel>
          <StackPanel>
            <RadioButton x:Name="NavRec" Style="{StaticResource Step}" Tag="&#x2605;" IsChecked="True">
              <StackPanel><TextBlock Text="Recommended" FontSize="13.5"/><TextBlock Style="{StaticResource Small}" Text="one click setup"/></StackPanel></RadioButton>
            <Border BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" Margin="6,4,6,8"/>
            <RadioButton x:Name="NavS1" Style="{StaticResource Step}" Tag="1">
              <StackPanel><TextBlock Text="Forests" FontSize="13.5"/><TextBlock Style="{StaticResource Small}" Text="density, height, source"/></StackPanel></RadioButton>
            <RadioButton x:Name="NavS2" Style="{StaticResource Step}" Tag="2">
              <StackPanel><TextBlock Text="Hedges &amp; trees" FontSize="13.5"/><TextBlock Style="{StaticResource Small}" Text="countries on the map"/></StackPanel></RadioButton>
            <RadioButton x:Name="NavS3" Style="{StaticResource Step}" Tag="3">
              <StackPanel><TextBlock Text="Review &amp; apply" FontSize="13.5"/><TextBlock Style="{StaticResource Small}" Text="what changes"/></StackPanel></RadioButton>
          </StackPanel>
        </DockPanel>
      </Border>

      <!-- pages -->
      <Grid Grid.Column="1" Margin="18,14,18,4">
        <!-- license (first start of the ZIP version; the setup asks for it itself) -->
        <DockPanel x:Name="PgLic" Visibility="Collapsed">
          <TextBlock DockPanel.Dock="Top" Style="{StaticResource H2}" Text="License" Margin="0,0,0,8"/>
          <CheckBox x:Name="CbLic" DockPanel.Dock="Bottom" Margin="0,10,0,0" Content="I have read the license and accept it"/>
          <TextBox x:Name="LicBox" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" FontSize="12.5" Padding="8"/>
        </DockPanel>

        <!-- loading -->
        <Grid x:Name="PgLoad">
          <StackPanel VerticalAlignment="Center" Margin="40,0">
            <TextBlock Style="{StaticResource H2}" Text="Looking at your X-Plane ..." HorizontalAlignment="Center" Margin="0,0,0,10"/>
            <ProgressBar x:Name="LoadBar" Height="8" IsIndeterminate="True" Margin="0,6" Foreground="{DynamicResource Acc}" Background="{DynamicResource Line}" BorderThickness="0"/>
            <TextBlock x:Name="LoadText" Style="{StaticResource Small}" HorizontalAlignment="Center" Text="reading the forest files"/>
          </StackPanel>
        </Grid>

        <!-- start: recommended setup -->
        <StackPanel x:Name="PgRec" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" Margin="0,0,0,12"><TextBlock Style="{StaticResource H2}" Text="Recommended setup"/>
            <TextBlock Style="{StaticResource H2s}" Text="one click - or go through steps 1 to 3"/></StackPanel>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock Style="{StaticResource H3}" Text="Apply recommended will set"/>
            <Grid x:Name="RecGrid"><Grid.ColumnDefinitions><ColumnDefinition Width="160"/><ColumnDefinition/></Grid.ColumnDefinitions></Grid>
            <TextBlock x:Name="RecPlan" Style="{StaticResource Small}" Margin="0,8,0,0"/></StackPanel></Border>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock Style="{StaticResource H3}" Text="Good to know"/>
            <TextBlock x:Name="RecNote" Style="{StaticResource Small}" FontSize="12"/></StackPanel></Border>
        </StackPanel>

        <!-- step 1: forests -->
        <StackPanel x:Name="PgS1" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" Margin="0,0,0,12"><TextBlock Style="{StaticResource H2}" Text="1 &#xB7; Forests"/>
            <TextBlock Style="{StaticResource H2s}" Text="how dense and how tall the forests are"/></StackPanel>
          <Border Style="{StaticResource Card}"><StackPanel>
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource H3}" Text="Forest density"/><TextBlock Style="{StaticResource Small}" Margin="8,1,0,0" Text="more trees = more GPU load"/></StackPanel>
            <UniformGrid Columns="5" Margin="0,0,-6,0">
              <RadioButton x:Name="D10" Style="{StaticResource Tile}" GroupName="d"><StackPanel><TextBlock FontWeight="SemiBold" Text="As X-Plane"/><TextBlock Style="{StaticResource Small}" Text="original"/></StackPanel></RadioButton>
              <RadioButton x:Name="D08" Style="{StaticResource Tile}" GroupName="d"><StackPanel><TextBlock FontWeight="SemiBold" Text="Natural"/><TextBlock Style="{StaticResource Small}" Text="about 1.5x trees"/></StackPanel></RadioButton>
              <RadioButton x:Name="D07" Style="{StaticResource Tile}" GroupName="d"><StackPanel><TextBlock FontWeight="SemiBold" Text="Dense &#x2605;"/><TextBlock Style="{StaticResource Small}" Text="about 2x trees"/></StackPanel></RadioButton>
              <RadioButton x:Name="D06" Style="{StaticResource Tile}" GroupName="d"><StackPanel><TextBlock FontWeight="SemiBold" Text="Very dense"/><TextBlock Style="{StaticResource Small}" Text="about 2.8x trees"/></StackPanel></RadioButton>
              <RadioButton x:Name="DOwn" Style="{StaticResource Tile}" GroupName="d" ToolTip="Own tree spacing, 1.0 = as X-Plane"><StackPanel><TextBlock FontWeight="SemiBold" Text="Custom"/>
                <TextBox x:Name="DVal" Width="56" Height="22" Margin="0,2,0,0" HorizontalAlignment="Left" Text="0.65" VerticalContentAlignment="Center"/></StackPanel></RadioButton>
            </UniformGrid></StackPanel></Border>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock Style="{StaticResource H3}" Text="Tree height"/>
            <UniformGrid Columns="5" Margin="0,0,-6,0">
              <RadioButton x:Name="H10" Style="{StaticResource Tile}" GroupName="h"><TextBlock FontWeight="SemiBold" Text="Original"/></RadioButton>
              <RadioButton x:Name="H08" Style="{StaticResource Tile}" GroupName="h"><TextBlock FontWeight="SemiBold" Text="20 % smaller"/></RadioButton>
              <RadioButton x:Name="H07" Style="{StaticResource Tile}" GroupName="h"><TextBlock FontWeight="SemiBold" Text="30 % smaller &#x2605;"/></RadioButton>
              <RadioButton x:Name="H06" Style="{StaticResource Tile}" GroupName="h"><TextBlock FontWeight="SemiBold" Text="40 % smaller"/></RadioButton>
              <RadioButton x:Name="HOwn" Style="{StaticResource Tile}" GroupName="h" ToolTip="Own height factor, 1.0 = original"><StackPanel><TextBlock FontWeight="SemiBold" Text="Custom"/>
                <TextBox x:Name="HVal" Width="56" Height="22" Margin="0,2,0,0" HorizontalAlignment="Left" Text="0.75" VerticalContentAlignment="Center"/></StackPanel></RadioButton>
            </UniformGrid></StackPanel></Border>
          <Border Style="{StaticResource Card}"><StackPanel>
            <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource H3}" Text="Where forests come from"/><TextBlock x:Name="FsSub" Style="{StaticResource Small}" Margin="8,1,0,0" Text="click a continent"/></StackPanel>
            <DockPanel x:Name="FsMapRow">
              <Canvas x:Name="WorldMap" Width="330" Height="150" DockPanel.Dock="Left" ClipToBounds="True"/>
              <StackPanel Margin="14,0,0,0">
                <StackPanel Orientation="Horizontal" Margin="0,0,0,4"><Rectangle Width="11" Height="11" Fill="{DynamicResource AccStrong}" Margin="0,0,6,0"/><TextBlock FontSize="12" Text="simHeaven"/></StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,0,0,4"><Rectangle Width="11" Height="11" Fill="{DynamicResource Blue}" Margin="0,0,6,0"/><TextBlock FontSize="12" Text="Global Forests v2"/></StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,0,0,8"><Rectangle Width="11" Height="11" Fill="{DynamicResource Grey}" Margin="0,0,6,0"/><TextBlock FontSize="12" Text="Global Forests v2 only"/></StackPanel>
                <TextBlock x:Name="FsInfo" Style="{StaticResource Small}"/>
              </StackPanel></DockPanel>
            <TextBlock x:Name="FsLine" Visibility="Collapsed"/>
          </StackPanel></Border>
        </StackPanel>

        <!-- step 2: hedges and trees -->
        <StackPanel x:Name="PgS2" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" Margin="0,0,0,12"><TextBlock Style="{StaticResource H2}" Text="2 &#xB7; Hedges &amp; trees"/>
            <TextBlock Style="{StaticResource H2s}" Text="real hedges, tree rows and field copses"/></StackPanel>
          <DockPanel>
            <Border Style="{StaticResource Card}" DockPanel.Dock="Left" Width="362" Margin="0,0,10,0"><StackPanel>
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource H3}" Text="Countries"/><TextBlock Style="{StaticResource Small}" Margin="8,1,0,0" Text="click to switch on or off"/></StackPanel>
              <Canvas x:Name="EuMap" Width="330" Height="290" ClipToBounds="True"/>
              <TextBlock x:Name="EuInfo" Style="{StaticResource Small}" Height="64" Margin="0,6,0,4"/>
              <WrapPanel>
                <StackPanel Orientation="Horizontal" Margin="0,0,10,0"><Rectangle Width="11" Height="11" Fill="{DynamicResource AccStrong}" Margin="0,0,5,0"/><TextBlock FontSize="11.5" Foreground="{DynamicResource Mut}" Text="official maps"/></StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,0,10,0"><Rectangle x:Name="LegOsm" Width="11" Height="11" Margin="0,0,5,0"/><TextBlock FontSize="11.5" Foreground="{DynamicResource Mut}" Text="OpenStreetMap"/></StackPanel>
                <StackPanel Orientation="Horizontal" Margin="0,0,10,0"><Rectangle x:Name="LegOff" Width="11" Height="11" Margin="0,0,5,0"/><TextBlock FontSize="11.5" Foreground="{DynamicResource Mut}" Text="off"/></StackPanel>
                <StackPanel Orientation="Horizontal"><Rectangle Width="11" Height="11" Fill="{DynamicResource Grey}" Margin="0,0,5,0"/><TextBlock FontSize="11.5" Foreground="{DynamicResource Mut}" Text="no hedges"/></StackPanel>
              </WrapPanel></StackPanel></Border>
            <Border x:Name="HedgeCard" Style="{StaticResource Card}" VerticalAlignment="Top"><StackPanel>
              <TextBlock Style="{StaticResource H3}" Text="Hedges &amp; Knicks"/>
              <CheckBox x:Name="SwHedge" Style="{StaticResource Switch}"><TextBlock x:Name="SwHedgeTxt" FontWeight="SemiBold" Text="On"/></CheckBox>
              <TextBlock x:Name="HedgeDesc" Style="{StaticResource Small}" Margin="0,8,0,0" FontSize="12"
                Text="Full 3D hedges, 4-5 m, seasonal, plus tree rows, alleys, field copses and single trees in the green countries. Knick look (bushes with single tall trees) in northern Germany and Denmark."/>
              <TextBlock x:Name="HedgeSrc" Style="{StaticResource Small}" Margin="0,8,0,0"/>
              <StackPanel x:Name="StreetRow" Visibility="Collapsed">
                <Border BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" Margin="0,10,0,8"/>
                <CheckBox x:Name="SwStreet" Style="{StaticResource Switch}"><TextBlock FontWeight="SemiBold" Text="Trees in towns"/></CheckBox>
                <TextBlock Style="{StaticResource Small}" Margin="0,6,0,0" Text="Single trees, groups of trees and small woods inside towns and villages, from official tree maps (England and Wales). Off: only in the countryside."/></StackPanel>
            </StackPanel></Border>
          </DockPanel>
        </StackPanel>

        <!-- step 3: review -->
        <StackPanel x:Name="PgS3" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" Margin="0,0,0,12"><TextBlock Style="{StaticResource H2}" Text="3 &#xB7; Review &amp; apply"/>
            <TextBlock Style="{StaticResource H2s}" Text="nothing is changed until you press Apply"/></StackPanel>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock Style="{StaticResource H3}" Text="What will happen"/>
            <StackPanel x:Name="ChgList"/>
            <TextBlock x:Name="Preview" Style="{StaticResource Small}" Margin="0,8,0,0" FontSize="12"/></StackPanel></Border>
          <UniformGrid Columns="2">
            <Border Style="{StaticResource Card}" Margin="0,0,5,10"><StackPanel>
              <TextBlock Style="{StaticResource H3}" Text="Before"/>
              <TextBlock Style="{StaticResource Small}" FontSize="12" Text="Quit X-Plane first. A backup of every changed file is made automatically."/></StackPanel></Border>
            <Border Style="{StaticResource Card}" Margin="5,0,0,10"><StackPanel>
              <TextBlock Style="{StaticResource H3}" Text="After"/>
              <TextBlock Style="{StaticResource Small}" FontSize="12" Text="Start X-Plane - nothing else to do. Changed your mind? &#x201C;Restore original&#x201D; brings back the original forests and hedges."/></StackPanel></Border>
          </UniformGrid>
        </StackPanel>

        <!-- status details -->
        <DockPanel x:Name="PgSta" Visibility="Collapsed">
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Style="{StaticResource H2}" Text="Status"/>
            <TextBlock Style="{StaticResource H2s}" Text="everything the tool found in your X-Plane"/></StackPanel>
          <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
            <Button x:Name="BtStaRef" Content="Refresh" Margin="0"/>
            <Button x:Name="BtStaLog" Content="Open tool.log"/>
            <Button x:Name="BtStaXp" Content="Open X-Plane folder"/>
            <Button x:Name="BtStaUpd" Content="Check for update"/></WrapPanel>
          <Border Style="{StaticResource Card}" Margin="0"><ScrollViewer VerticalScrollBarVisibility="Auto">
            <Grid x:Name="StaGrid"><Grid.ColumnDefinitions><ColumnDefinition Width="170"/><ColumnDefinition/></Grid.ColumnDefinitions></Grid></ScrollViewer></Border>
        </DockPanel>

        <!-- quick switch / check & repair -->
        <StackPanel x:Name="PgAct" Visibility="Collapsed">
          <TextBlock x:Name="ActTitle" Style="{StaticResource H2}" Margin="0,0,0,12"/>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock x:Name="ActText" FontSize="12.5"/><TextBlock x:Name="ActState" Margin="0,10,0,0" FontWeight="SemiBold"/>
            <Button x:Name="BtAct" Style="{StaticResource Pri}" HorizontalAlignment="Left" Margin="0,12,0,0"/></StackPanel></Border>
        </StackPanel>

        <!-- 1.7.1: profiles - saved settings of steps 1 and 2 (<X-Plane>\ForestDensityTweak\profiles.json) -->
        <StackPanel x:Name="PgPf" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" Margin="0,0,0,12"><TextBlock Style="{StaticResource H2}" Text="Profiles"/>
            <TextBlock Style="{StaticResource H2s}" Text="save and load your settings"/></StackPanel>
          <Border Style="{StaticResource Card}"><StackPanel>
            <ListBox x:Name="PfList" Height="260" Background="{DynamicResource BoxBg}" BorderBrush="{DynamicResource Line}" BorderThickness="1"
                     Foreground="{DynamicResource Txt}" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemContainerStyle><Style TargetType="ListBoxItem"><Setter Property="Cursor" Value="Hand"/>
                <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                  <Border x:Name="b" Padding="10,6" Background="Transparent" BorderBrush="{DynamicResource Line}" BorderThickness="0,0,0,1"><ContentPresenter/></Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="{DynamicResource Panel2}"/></Trigger>
                    <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="{DynamicResource Acc2}"/></Trigger>
                  </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style></ListBox.ItemContainerStyle>
            </ListBox>
            <WrapPanel Margin="0,10,0,0">
              <Button x:Name="BtPfLoad" Style="{StaticResource Pri}" Content="Load" Margin="0"/>
              <Button x:Name="BtPfSave" Content="Save current as&#x2026;"/>
              <Button x:Name="BtPfDel" Content="Delete"/></WrapPanel>
            <TextBlock Style="{StaticResource Small}" Margin="0,8,0,0" Text="Load fills in steps 1&#x2013;2; nothing changes before Apply."/>
            <TextBlock x:Name="PfMsg" Style="{StaticResource Small}" Foreground="{DynamicResource Acc}" Margin="0,4,0,0"/>
          </StackPanel></Border>
        </StackPanel>

        <!-- log / help -->
        <DockPanel x:Name="PgLog" Visibility="Collapsed">
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,10"><TextBlock Style="{StaticResource H2}" Text="Log / help"/></StackPanel>
          <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
            <Button x:Name="BtLogCon" Content="Console version" Margin="0"/>
            <Button x:Name="BtLogTool" Content="Open tool.log"/>
            <Button x:Name="BtLogRd" Content="README"/>
            <Button x:Name="BtLogGh" Content="GitHub page"/></WrapPanel>
          <TextBox x:Name="LogBox" Style="{StaticResource Log}"/>
        </DockPanel>

        <!-- working -->
        <DockPanel x:Name="PgBusy" Visibility="Collapsed">
          <StackPanel DockPanel.Dock="Top">
            <TextBlock x:Name="BusyTitle" Style="{StaticResource H2}" Margin="0,0,0,8"/>
            <TextBlock x:Name="BusyStatus"/>
            <ProgressBar x:Name="BusyBar" Height="8" Margin="0,8" Foreground="{DynamicResource Acc}" Background="{DynamicResource Line}" BorderThickness="0"/>
            <TextBlock x:Name="BusyHint" Style="{StaticResource Small}" Margin="0,0,0,8"/>
          </StackPanel>
          <DockPanel DockPanel.Dock="Bottom" Margin="0,8,0,0" LastChildFill="False">
            <Button x:Name="BtBusyBack" DockPanel.Dock="Right" Style="{StaticResource Pri}" Content="Close" Visibility="Collapsed"/>
            <Button x:Name="BtBusyCancel" DockPanel.Dock="Right" Content="Cancel" IsEnabled="False"/>
            <TextBlock x:Name="BusyDone" DockPanel.Dock="Left" VerticalAlignment="Center" FontWeight="SemiBold"/>
            <!-- questions of the tool during a job: here in the window, no popup -->
            <StackPanel x:Name="AskRow" DockPanel.Dock="Left" Orientation="Horizontal" Visibility="Collapsed">
              <TextBlock x:Name="AskQ" VerticalAlignment="Center" FontWeight="SemiBold" Foreground="{DynamicResource WarnTxt}" MaxWidth="380" TextWrapping="Wrap"/>
              <Button x:Name="AskYes" Style="{StaticResource Pri}" Content="Yes" Margin="12,0,0,0"/>
              <Button x:Name="AskNo" Content="No"/></StackPanel>
          </DockPanel>
          <TextBox x:Name="BusyLog" Style="{StaticResource Log}"/>
        </DockPanel>

        <!-- update -->
        <StackPanel x:Name="PgUpd" Visibility="Collapsed">
          <TextBlock x:Name="UpdTitle" Style="{StaticResource H2}" Margin="0,0,0,12"/>
          <Border Style="{StaticResource Card}"><StackPanel>
            <Grid x:Name="UpdGrid"><Grid.ColumnDefinitions><ColumnDefinition Width="110"/><ColumnDefinition/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <TextBlock x:Name="U1a" Text="... Download"/><TextBlock x:Name="U1b" Grid.Column="1" FontWeight="SemiBold"/>
              <TextBlock x:Name="U2a" Grid.Row="1" Text="... Check"/><TextBlock x:Name="U2b" Grid.Row="1" Grid.Column="1" FontWeight="SemiBold"/>
              <TextBlock x:Name="U3a" Grid.Row="2" Text="... Install"/><TextBlock x:Name="U3b" Grid.Row="2" Grid.Column="1" FontWeight="SemiBold"/></Grid>
            <ProgressBar x:Name="UpdBar" Height="8" Margin="0,8" Foreground="{DynamicResource Acc}" Background="{DynamicResource Line}" BorderThickness="0" Maximum="100"/>
            <TextBlock Style="{StaticResource Small}" Text="Your settings and backups are kept. X-Plane is not changed by the update."/></StackPanel></Border>
          <Border Style="{StaticResource Card}"><StackPanel>
            <TextBlock x:Name="UpdNewT" Style="{StaticResource H3}"/>
            <TextBlock x:Name="UpdNew" FontSize="12.5" MaxHeight="150"/></StackPanel></Border>
          <Border x:Name="UpdErr" Style="{StaticResource Card}" BorderBrush="{DynamicResource WarnTxt}" Visibility="Collapsed"><DockPanel>
            <Button x:Name="BtUpdPage" DockPanel.Dock="Right" Content="Open the download page"/>
            <TextBlock x:Name="UpdErrT" VerticalAlignment="Center"/></DockPanel></Border>
          <Button x:Name="BtUpdCancel" HorizontalAlignment="Right" Content="Cancel"/>
        </StackPanel>
      </Grid>

      <!-- summary on every page -->
      <Border Grid.Column="2" Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Line}" BorderThickness="1,0,0,0" Padding="14,12">
        <DockPanel>
          <TextBlock x:Name="SideFoot" DockPanel.Dock="Bottom" Style="{StaticResource Small}"/>
          <StackPanel>
            <TextBlock Text="NOW IN YOUR X-PLANE" FontSize="11.5" FontWeight="SemiBold" Foreground="{DynamicResource Mut}" Margin="0,0,0,6"/>
            <StackPanel x:Name="SideNow"/>
            <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
              <TextBlock x:Name="SideXp" Style="{StaticResource Small}" MaxWidth="160" TextTrimming="CharacterEllipsis" TextWrapping="NoWrap"/>
              <Button x:Name="BtDetails" Style="{StaticResource Link}" Content="Details..." Margin="8,0,0,0" Foreground="{DynamicResource Acc}"/></StackPanel>
            <TextBlock Text="APPLY WILL CHANGE" FontSize="11.5" FontWeight="SemiBold" Foreground="{DynamicResource Mut}" Margin="0,16,0,6"/>
            <StackPanel x:Name="SideChg"/>
            <TextBlock x:Name="SidePlan" Style="{StaticResource Small}" Margin="0,6,0,0"/>
          </StackPanel>
        </DockPanel>
      </Border>
    </Grid>

    <!-- bar: always visible -->
    <Border Grid.Row="2" Background="{DynamicResource Bar}" BorderBrush="{DynamicResource Line}" BorderThickness="0,1,0,0" Padding="16,0">
      <DockPanel LastChildFill="True">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtRestore" Style="{StaticResource Ghost}" Content="Restore original"/>
          <Button x:Name="BtDiscard" Style="{StaticResource Ghost}" Content="Discard changes"/>
          <Button x:Name="BtCust" Style="{StaticResource Ghost}" Content="Customize..." Visibility="Collapsed"/>
          <Button x:Name="BtLicNo" Style="{StaticResource Ghost}" Content="Quit" Visibility="Collapsed"/>
          <Button x:Name="BtLicOk" Style="{StaticResource Pri}" Content="Continue" Visibility="Collapsed" IsEnabled="False"/>
          <Button x:Name="BtApply" Style="{StaticResource Pri}" Content="Apply"/>
        </StackPanel>
        <TextBlock x:Name="BarMsg" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource Mut}" TextTrimming="CharacterEllipsis" TextWrapping="NoWrap"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@
$AskXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="XP12 Forest Tweak" Width="620" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13.5" ShowInTaskbar="False">
  <StackPanel Margin="18,14">
    <TextBox x:Name="Ctx" FontFamily="Consolas" FontSize="12" IsReadOnly="True" BorderThickness="0" Padding="8" MaxHeight="300"
             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Margin="0,0,0,12"/>
    <TextBlock x:Name="Q" TextWrapping="Wrap" FontWeight="SemiBold" Margin="0,0,0,10"/>
    <TextBox x:Name="In" Visibility="Collapsed" Margin="0,0,0,10" Padding="3,2"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
      <Button x:Name="No" Content="No" MinWidth="90" Padding="14,4" Margin="0,0,8,0" IsCancel="True"/>
      <Button x:Name="Yes" Content="Yes" MinWidth="90" Padding="14,4" IsDefault="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

# ---------------------------------------------------------------- map outlines (Natural Earth, public domain, made with natural earth: naturalearthdata.com)
# eu: countries and German states in a conic projection, 330 x 290; world: land, equirectangular, x = ax*lon + bx, y = ay*lat + by
$MapJson = @'
{"eu":{"W":330,"H":290,"c":[{"k":"JE","n":"Jersey","p":"M81,201L81,202L80.5,202L80.5,201.5L80,201.5L79,201.5L79.5,200.5L80.5,201Z"},{"k":"GG","n":"Guernsey","p":"M77.5,197L77,198L76.5,197.5L76.5,197L77.5,197Z"},{"k":"IM","n":"Isle of Man","p":"M74,133.5L72,135L71.5,134.5L71,134.5L70.5,134.5L71,134L72,132.5L72.5,132.5L73.5,131L74.5,130.5L74.5,131L74.5,132.5L74,133Z"},{"k":"GB","n":"England and Wales","p":"M92,183.5L92,183L90,182.5L89.5,183L88.5,183L88,183.5L88.5,183.5L90,185L91,184.5L91.5,184ZM109.5,177L109.5,176.5L108,176L108.5,177L109.5,177ZM80.5,169.5L83,168L83.5,168L82,169L80.5,171L78,172L77.5,173L77,174.5L77,174L74.5,174L71.5,172.5L67.5,172.5L67.5,173L67,173L67.5,174L66,175L64.5,174.5L63.5,177.5L62,178.5L61.5,179.5L60.5,179.5L61,180.5L60,180L60,179.5L59.5,180L59,181L58,181.5L58,182L55,183.5L54.5,183L53,183.5L52.5,185L53.5,185L54,184.5L54.5,184L56,185L56.5,187L58,186L58,185.5L57.5,185.5L58,185L58.5,184L58.5,185L59,184.5L60.5,184L61,183L61.5,183L63,183.5L64.5,183L65.5,184L66,183.5L65.5,183.5L66,183L65,183L65.5,183L66,182L66.5,182L66,182.5L66,183L66.5,183.5L66.5,184L66.5,184.5L67.5,184.5L68.5,186L70,186L70,185L71,184.5L71.5,184L71,183.5L72,183.5L72,182.5L72.5,181.5L72.5,180.5L73,181.5L74,181L77.5,180.5L79,181.5L80.5,183L80.5,184L80.5,183.5L80.5,183L81,182.5L83.5,183.5L84.5,183.5L85,183L85,182.5L84,182L85,182.5L85.5,182L87,182L88,182.5L88.5,182L90.5,182L89.5,180L91.5,182.5L92,182L91.5,181.5L92.5,181.5L92,182.5L93,181.5L93.5,182L94,182.5L93.5,183L94.5,183.5L95,183L99,183L103,184.5L104,183.5L106.5,183.5L107.5,182.5L109.5,183L109.5,182L110,181.5L113,180.5L113.5,179.5L113,178L113.5,178L114,177.5L110,177.5L108,177L108,176.5L107,176.5L107,176L108,176L108,175.5L106.5,175L105.5,175.5L106,175L107.5,174.5L108.5,175L110,174L110,173L110,172L108.5,172.5L109.5,172L110.5,171L111.5,172L112,172L113,171.5L113,171L112.5,170.5L113.5,170L111.5,169.5L113,170L113.5,169.5L112.5,168.5L113,169.5L114,170L115,168.5L116,168.5L116.5,166L118,163.5L118,161.5L117.5,159.5L114.5,157L112.5,156L112.5,156.5L110,156L109,156L108.5,156.5L107.5,158.5L107,158L106.5,158L105.5,156.5L104.5,156.5L106,155L107.5,154L108,153.5L107.5,149.5L107,149L104.5,146.5L104,145.5L102,145.5L101.5,145L100.5,145L101,144.5L102,145L104,145L105,146.5L106,146.5L107,147L106.5,147.5L107,147.5L107,146.5L105,143L105,141.5L105.5,140.5L106,140.5L105,139.5L105,138.5L104,138L103,135L99,132L99,132.5L98.5,132.5L99,132L99,131.5L98.5,130.5L98,128L97.5,125L97.5,119.5L96.5,119L96.5,118.5L96,118.5L95,116L93,118L92.5,118L93,120.5L91.5,121.5L91,121L90,122L89.5,122.5L89.5,123L86.5,125L86,124.5L85.5,125.5L86,125.5L85,125.5L86,126L85,126L84.5,125.5L83.5,126L84,126L83,126L80,130.5L81.5,133L81.5,134L82,135.5L82.5,135L83,134.5L82,136.5L83,137L84,135L84,136L84.5,136L86,135L85.5,136L85.5,137L84.5,138L84.5,138.5L85,138L84.5,139L83,139.5L83,141L83,141.5L84,141.5L82,143.5L83,146.5L83.5,147L84,147L84.5,147L84,147.5L83,147.5L82,145.5L81,146L81.5,147.5L81.5,148L79.5,146L77.5,146.5L76.5,146.5L75.5,145.5L75.5,146L73,146.5L71.5,148L71.5,147.5L71,148.5L69,149.5L67.5,151L68.5,151L69,151.5L69.5,151L70.5,150.5L73,150.5L72.5,151L72.5,151.5L72,152L72.5,153L73,153L72.5,153.5L72,154.5L72,155.5L73,155.5L72,155.5L71.5,157.5L69.5,159.5L67.5,160L66.5,160L66,160L65,160.5L64.5,161L63,160.5L62.5,161L61,161.5L60.5,162L61.5,162L62,162.5L62,163.5L60.5,164L61,164.5L61.5,164.5L63.5,164.5L63.5,164L64,164L63.5,164L64,165L61.5,165L62,166L63,166.5L63.5,166L64.5,166L65.5,165L67,165.5L67.5,165L67,165L67.5,165L68,164.5L68,165.5L67.5,165.5L68,166L70,166.5L69.5,167L68.5,167L68,167L68,168L68.5,168L69,168L70,168.5L70.5,168.5L70.5,167.5L71.5,167.5L72,169.5L72.5,170L73.5,171L76.5,171.5L76.5,171L78.5,170L79.5,170ZM74,145.5L73.5,145.5L73,145.5L72,143.5L71.5,143.5L70.5,143.5L70,145L70.5,146.5L70.5,147L71,146.5L71,147.5L72.5,147L72.5,146.5L73.5,146.5Z"},{"k":"XS","n":"Scotland","p":"M95,116L94.5,114.5L93,114L92,113L91.5,113L91.5,112.5L91,112L90,111.5L88.5,113L87.5,113L86,112L83.5,111L82.5,109.5L83.5,110.5L86,111.5L87.5,111L87.5,110.5L89,109.5L90.5,110L91.5,110L92,109L91.5,108.5L90.5,108L91,107L90,106.5L87.5,107.5L87,107.5L87,107L87.5,107L89,106.5L91.5,106.5L93,105.5L94,103.5L96,101.5L96.5,100.5L97.5,99L97.5,98.5L98.5,96.5L100.5,94.5L100.5,93L99.5,91.5L98.5,91.5L98,91.5L97,91L96,91.5L93,90.5L92,90.5L89.5,89.5L89,89.5L88.5,90L88,90L88,90.5L88,90L86.5,90.5L84.5,90.5L85,91L83.5,91.5L83,91L83.5,91L83.5,90.5L84,90.5L84.5,90.5L85.5,89L84.5,89.5L84,89L82,90L82.5,89.5L83.5,89L84.5,89L85,88.5L85.5,88.5L85.5,89L87.5,87.5L86.5,87.5L86,87L85.5,87.5L84.5,86.5L83.5,86.5L83.5,85.5L84,86.5L86,87L86,86.5L85.5,85.5L86,86L87.5,84.5L90,83.5L91,82.5L92.5,82L94,80.5L93.5,79.5L94.5,78L93.5,77.5L92.5,77.5L92,77L92,77.5L92,78L91,78L90.5,77.5L88.5,78L87.5,77.5L87,78L86,77.5L86,78L85.5,77.5L84,78.5L84.5,78L84.5,77L84,77L83.5,77.5L82.5,78.5L83,77L82.5,76L82.5,77L82,77L82,76L81,75.5L80.5,76.5L80,77L80.5,78L80,78L80.5,78.5L79.5,78L79,79L80,80.5L80.5,80.5L80,80.5L80.5,81L79.5,80L78,80L77.5,80L77.5,81L78,81.5L77.5,82.5L76.5,82L76.5,82.5L78,84L77.5,84.5L78.5,85L78.5,85.5L77,84L76.5,84L77.5,85.5L76.5,84.5L75.5,85L75,83.5L74.5,84L75,85L74.5,85.5L74.5,84.5L74,84L73.5,84.5L73,86L74,86.5L73,86.5L73,87L73.5,88.5L74,88.5L74.5,89L73.5,88.5L73.5,89L72.5,88L72,89L72,89.5L72.5,89.5L72,91L73,91L73.5,90.5L73.5,91L74,91L74.5,90.5L74,91L73.5,91L73,91L72.5,91.5L73.5,92L74.5,92L74,92L74.5,93L73.5,92L73,92.5L72.5,93.5L73,94.5L74,94.5L73,94.5L72.5,94L72,94L71.5,94.5L72,95L72.5,95.5L73,95.5L72,96L71.5,95L71,95.5L70.5,96L70.5,96.5L70,96.5L71,97L71,97.5L71.5,97L70.5,97.5L71,98L70,98L70,98.5L69.5,98L67.5,98L67.5,98.5L67.5,99L68,98.5L69.5,99.5L70.5,99L71.5,99.5L72,99.5L71.5,99.5L70.5,99L69.5,99.5L70,100L69,99.5L68.5,99.5L69.5,101L70,101L70,101.5L70.5,102L75.5,98.5L74,100L74.5,100L76,100L73.5,100.5L72.5,102L73,102L74,102L73,102L72.5,102L72,102.5L72.5,102.5L72.5,103L74,103L75,102L73.5,103.5L72,103L71,104L72,104L71,104L71,104.5L70.5,105.5L71,105.5L70.5,105.5L70,106.5L71,106L70.5,107L70.5,107.5L70,107.5L68.5,109L69.5,108L70,108L68.5,109.5L69,110L69.5,109.5L68.5,110.5L68.5,111L69,111.5L70.5,110.5L68,112.5L67.5,115.5L66.5,116L66.5,117L67.5,117.5L68.5,117L68,116L69.5,114L69.5,113L70,112.5L71,111.5L70.5,109.5L71,108.5L71.5,108.5L71.5,108L73.5,107L74,106.5L75.5,106L73.5,107.5L73,107.5L71.5,109L71.5,110.5L72,111.5L72,110.5L72.5,109.5L72.5,110L73,110.5L73,109L73.5,111L74,111L74.5,110L74.5,109.5L75,107.5L75.5,108L76.5,107L75,109L75,110L75.5,110L75.5,108.5L76,110.5L77.5,111L75.5,110.5L74.5,110.5L74.5,113L74,113.5L74.5,114.5L75,115L75,116L75.5,116.5L73.5,118.5L73,119.5L71.5,120.5L71,122L71,123.5L70.5,123L70.5,121.5L70,122L70,123L71,126L71,127L71.5,127.5L71,125L72,124L73.5,126L74,127L75,127.5L75.5,127L75.5,126L75,125L75.5,124.5L76,125.5L77,125L76.5,126L77,126.5L77.5,126.5L77.5,126L77.5,126.5L78,127L79.5,126.5L79.5,126L79.5,125.5L79.5,126L81.5,126L82,124.5L82,125L85.5,125.5L86,124.5L86.5,125L87.5,123.5L88.5,123.5L90,122L91,121L91.5,121.5L93,120.5L92.5,118L93,118ZM72,115.5L72,115L72,113.5L71,112.5L70,113.5L70,115.5L71,116.5L71.5,116.5L72,116.5L72,115.5ZM73,113L73,111L72.5,110L72.5,110.5L72.5,112ZM65.5,112L65.5,108.5L64.5,109L64,109.5L64,108.5L63,109L62.5,111L62.5,111.5L64,110L64.5,110.5L63.5,111L64,112L63.5,112L63.5,113L64,112.5L65,112.5ZM69.5,106.5L67,108L67.5,108.5L66,109L66,110L66,110.5L66.5,110.5L67,110L69.5,107ZM63,99.5L61.5,99.5L61.5,100.5L62,100.5L62,100L63,100ZM70.5,103.5L70.5,102.5L70,101.5L68.5,101L68.5,99.5L67.5,99.5L67,99.5L66.5,99.5L66.5,100L66,100L67,101L67.5,101.5L68,101.5L68,102L67,102L66.5,102.5L67,103L68,103L66,103L66,103.5L65.5,103L65,103.5L65.5,104L66,104L67,104L68.5,103.5L68.5,104L69,104L70,103.5L69.5,103.5L70,103ZM65.5,98.5L64.5,98.5L63.5,99L63.5,99.5L65,99ZM60,93L60,92L59,93L59.5,93.5ZM67.5,93.5L66.5,94L67,95L67.5,95L68,94.5ZM62.5,89L61.5,88L62,88.5L62.5,88.5L61.5,87.5L61,87.5L61,88.5L60.5,89.5L60.5,91.5L61.5,91.5L61.5,91L61,91L61.5,91L61.5,90L61,89.5L61.5,90ZM63,87L62,86.5L61.5,87L62,87.5L62.5,87.5L62.5,87ZM70.5,89.5L70.5,90.5L71,90.5L71,89.5L71.5,88.5L71,88.5L71,89ZM64.5,85L63.5,84.5L63,84.5L62.5,84.5L63,84L62,84.5L62,84L61.5,84L61,85L62.5,86L62,86L62.5,86.5L63.5,86.5L63.5,86L62.5,86L63.5,86L64,85.5L63.5,85.5L63.5,85L64,85.5ZM66.5,89.5L67.5,89L67,89.5L67.5,89L67.5,90L68,90L68.5,90.5L68,90L67.5,90L67.5,91L68,91.5L67.5,91.5L68,92L68.5,92L68,92.5L69,92L69.5,92.5L69.5,93L70,92.5L70,92L70.5,93L71.5,93L70,93.5L69.5,94.5L70.5,94.5L71.5,93.5L71.5,93L72.5,93L73,92L72,92L71,92L70.5,91.5L70,91.5L70.5,91L69.5,91L70,90.5L70,89.5L69.5,89.5L70,88.5L70.5,87L69.5,85.5L69,86L69,88.5L68.5,87.5L68,88L68.5,87.5L68,87.5L67,86L67,87L67.5,87.5L67,87.5L67,88.5L66.5,87.5L66,88L65.5,88L66,89ZM66,83.5L66.5,83L67,83.5L67,83L67,82.5L67,82L68,82.5L67.5,81L68,80.5L69,80.5L68.5,80.5L68,81L68,82L68,82.5L68,81.5L68.5,82.5L69,82.5L68.5,82L69,82L69.5,82L69,81L70,81.5L70.5,81L70,81L70.5,81L70,80L69,80.5L68.5,80L70.5,80L70.5,79L71.5,79.5L72,79L72.5,78.5L71.5,79L71,78.5L72.5,77.5L72.5,77L73,76.5L72.5,75.5L70,76.5L69,76.5L68,77L68.5,78.5L68,79L68,78.5L67.5,78.5L67,79.5L67,78L66.5,77.5L66,78L66.5,78L65.5,78L65.5,79L65.5,79.5L66,79.5L65.5,80L66.5,80L65,80.5L67,81.5L66.5,82L66,82L66,82.5L65.5,82.5L65,83L64.5,82.5L65,84ZM93.5,75.5L94,75.5L93.5,74.5L93,74L92.5,74L92.5,74.5L93,76L94,76ZM97,74L96.5,74.5L97,74L96,74L96.5,73.5L95.5,73.5L95,73.5L94.5,73.5L95,73L95.5,72.5L95.5,72L94.5,71.5L93.5,71.5L93,73.5L93.5,74L94,72.5L94,74.5L94.5,74.5L95.5,74L95.5,75L96.5,75.5L97.5,74.5ZM96,72L96,71L95,71L95,71.5ZM100,70L99,70.5L99.5,70L98.5,70L99,70.5L98,71L98,71.5L98.5,71L99,71L99.5,71L99.5,70.5L100,70.5ZM96,69L96,70L96.5,70L97,70.5L97,69.5L96.5,69.5L96.5,69ZM111.5,57L110.5,57.5L110.5,57L110.5,56L110,56.5L110,57L109.5,57L110,56L109.5,56L110,54.5L110,54L110,55L109.5,54.5L109,55.5L109.5,56L109,56L108.5,55L108,56L109,56L108.5,56.5L109,56L109,57.5L109.5,57.5L110,58L109.5,58L109,58.5L109,58L108.5,58.5L108.5,58L108,58.5L107.5,58L107,58.5L107.5,59.5L108,59.5L108,59L108.5,59.5L108,60L108,60.5L108.5,59.5L109,59.5L108.5,59L109,60L109.5,59.5L109,60L109.5,60L109.5,61L108,63.5L108.5,64.5L109,62.5L109.5,63L109.5,62L110,62L109.5,61L110.5,61L110,60L110,60.5L110.5,59.5L110,60L110,59.5L110,59L110.5,59.5L111,59L110.5,59L111,58.5L110.5,58L111,58L111,57.5ZM112,54.5L112.5,53.5L112,53.5L112,53L111.5,54.5L111,54.5L111,56.5L111.5,56L111.5,56.5L112,55.5L111.5,55L112,55L112,54ZM112.5,54L113.5,54L113.5,53.5L114,52.5L113.5,52L113.5,52.5L113,52.5L113.5,52L113,52.5Z"},{"k":"XN","n":"Northern Ireland","p":"M55,117.5L53.5,118L52,121.5L51,121L50,121.5L49.5,121L49,121L49.5,122L50,122.5L50,123L48.5,123.5L48,123L47,123.5L46.5,123.5L47.5,126L48,126.5L48,127.5L49,128L49.5,129L50,129.5L51,129L51,129.5L51.5,129.5L51.5,129L52,129L52,129.5L52.5,129L53,128.5L53.5,128.5L53,127.5L53,127L54.5,126.5L55.5,127.5L55.5,128.5L56,129.5L56,130L56.5,130L57,130.5L56,131.5L56.5,132L58.5,132L58.5,131.5L60,132L60.5,133L62,132.5L63,131L64,131L64.5,131L65.5,130L65.5,129.5L64.5,129.5L65,128.5L65,127.5L65.5,127.5L64.5,127L65,126.5L66,127.5L65.5,129L65.5,130L66,130L66.5,128L66,125.5L65,125L63.5,126L63.5,125.5L64,125L65,124.5L65.5,124L65.5,123L65,123L65.5,124L65,123.5L64.5,121.5L64,121L64.5,120L63.5,119.5L64,118.5L64,118L63,117.5L61,116.5L59,117L57.5,116.5L56.5,118L56.5,118.5Z"},{"k":"UA","n":"Ukraine","p":"M330,204L328.5,205.5L328.5,206L328,206L327,206.5L326,207L326,208.5L326,209L325.5,210L323,211L321.5,212L319.5,212.5L317.5,214.5L316.5,215.5L316,216L315,216L314.5,215.5L312.5,214.5L312,214L311,214L310,214L309.5,214.5L308.5,215L307.5,214.5L307,214.5L307,215L304,215L304,214.5L303.5,214.5L301.5,215L299.5,214.5L299,214.5L298.5,215.5L297.5,216.5L297,216.5L296.5,216L296.5,215.5L296.5,215L296,215L295.5,214.5L295,215L294,214.5L293.5,214L292.5,213.5L292,213.5L291.5,213L291,212.5L291,212L290.5,211.5L289.5,212L289.5,209.5L290.5,208L290.5,207L290.5,205.5L291,204.5L291.5,203.5L291.5,203L291.5,202.5L292,202.5L293,202.5L294,203L294,202.5L294,202L293.5,201.5L292.5,201L292.5,200.5L292.5,200L292.5,199.5L292.5,198.5L291.5,197L291.5,196.5L291.5,195.5L293,193L293.5,192L294,191L295.5,188.5L296,187L297,186L298,184.5L298,184L300.5,183L300.5,182.5L300.5,181.5L301,181L301,180L300,179L299.5,178.5L299.5,178L299.5,177.5L300,177.5L300.5,177L300,177L299,176L298.5,175.5L297.5,174L296,172.5L295.5,172L295.5,171.5L295.5,170.5L295,170L294.5,169L294.5,168L294.5,167.5L295,167.5L295.5,167.5L296.5,167.5L297,168L297.5,167.5L298.5,166.5L299.5,165L299.5,164L299.5,163.5L300.5,163L301.5,163L302,163L303.5,162.5L304.5,162L305,161.5L306.5,161L309,161L311,160.5L312,160.5L315,160.5L316,160.5L316.5,160.5L317.5,160.5L319,160.5L320.5,160.5L321.5,160L322,160L323.5,161.5L324,162L324,161.5L325,161.5L326,161L327,161.5L327,162.5L327.5,162.5L328,161.5L328,161L328.5,161L329.5,161L330,160.5L330,204Z"},{"k":"CH","n":"Switzerland","p":"M179.5,232.5L180,232.5L180.5,233L180.5,234L179.5,235.5L179.5,237L179.5,238.5L180,238.5L180.5,238.5L181.5,238.5L182.5,239.5L183,240L184,240.5L185,241L185.5,241L187,239.5L187.5,239.5L188,240.5L188,241L187.5,242.5L187.5,243.5L188,244.5L188,245L187,245L186.5,245L185.5,244L185,244.5L184.5,244.5L184.5,245L184.5,246.5L184.5,247L185,247.5L185,248.5L185.5,249L185,249.5L184.5,249.5L183.5,248L183.5,247.5L183,247.5L182,248L180.5,248.5L180,248.5L179.5,248.5L179,248L179,246.5L178.5,246L177.5,246L177,246L177,247L177,248.5L176.5,249.5L175.5,251L175,251.5L175,252L174.5,252.5L175,253.5L175,254.5L174.5,254.5L174,254L173.5,253.5L172.5,252.5L173,251.5L171.5,251L171,250L170,249L169.5,248.5L169.5,247L169.5,246.5L169,246.5L168.5,247L168,247.5L166.5,248.5L166.5,249L167,249.5L167,250L165.5,251.5L165.5,252L164,253L163.5,253L162,252.5L161.5,252.5L160.5,252.5L159.5,253L157.5,253.5L157,253L156.5,253L156.5,252.5L156,251.5L155.5,251L155,250.5L154.5,250L154.5,249.5L155,248L154.5,247.5L154.5,247L154.5,246.5L153,246L151.5,246L150.5,246.5L149.5,247.5L150,248L149,249L148,249.5L147.5,249.5L147,249.5L147,248.5L147.5,248.5L148.5,248L148.5,247L148.5,246.5L148,246L148,245.5L148.5,244.5L149,244L149,243.5L150.5,242.5L151.5,241.5L151.5,240.5L152,239.5L152,239L153.5,238.5L154,238L155.5,236.5L156.5,235L157,234.5L157,234L156.5,234L156.5,233.5L157,232.5L157.5,232L158.5,232.5L159,233L159.5,233L160,233L161,233L161.5,232L161.5,231.5L162.5,231L163.5,231.5L165.5,231.5L167,231.5L168,231L169,231L170,231.5L170,231L170.5,231L171,231L171,230.5L170,230.5L170,230L170,229.5L170.5,229L171.5,229L172.5,230L173,230L173,229.5L173.5,230L174,230.5L176,230.5L176.5,230.5L178,231.5Z","c":[167.7,241.6]},{"k":"SE","n":"Sweden","p":"M247.5,92.5L247,93L247,94L246.5,94L246,94.5L246,97.5L247,98.5L246.5,98.5L246.5,99L246,99.5L246,100.5L245,101.5L244.5,102L244,103L243.5,104.5L243,105L242.5,105.5L242.5,104L243,103L242.5,102.5L242,101.5L241.5,101L242,100L241.5,98.5L241.5,97L242,96.5L242.5,95.5L243,94L244,93L245,92.5L245.5,93L246,92L246,91.5L246.5,92ZM231.5,115L231.5,115.5L231,115.5L230.5,114.5L230.5,112.5L230.5,111L231.5,107L232.5,106.5L233,104L233,103L233.5,102L233.5,101L234,100.5L234.5,101L234,101.5L234,102.5L233.5,105.5L233,107.5L233,108ZM248.5,0L249,1L249.5,2L250.5,3L250.5,4.5L249.5,5.5L248,7.5L247.5,11.5L247,12.5L245.5,13L245.5,14L244.5,15L243,16L242,17L242,18L241.5,18L241,17.5L240.5,17.5L240.5,18.5L240,18L239.5,18.5L239.5,20L238.5,21.5L237,21.5L237,22L237.5,22L237,22L236.5,22L236,22.5L235.5,23.5L235.5,24L235,24.5L234.5,24.5L234.5,25L235.5,25.5L235.5,26.5L234,27.5L234,28L233,28L233,27.5L232.5,27.5L232,27.5L232.5,28.5L232.5,29.5L232.5,30L233,30.5L232.5,31L232,32L231.5,32L231,33L230.5,33L230,32.5L229.5,32.5L229.5,33.5L230,34.5L230.5,35.5L231.5,36L231,36L230.5,37L230.5,38.5L230.5,39.5L230,41L230.5,42.5L231,43L230,43L229.5,43.5L229,45L229,46L229.5,46.5L229.5,47.5L230,48.5L229.5,48.5L230,49L230,50.5L230.5,52.5L230.5,53L231,55.5L231,56.5L232,57L232.5,57L233,57L233.5,57.5L234,58L234.5,58L235,57.5L235.5,57.5L236,58.5L237.5,59.5L238,60L239,60.5L240,61.5L240,62.5L240.5,63L242,63.5L242.5,64.5L243,65L243.5,66.5L243.5,67.5L243,68L242,69L241.5,70.5L240.5,71.5L240,71.5L239.5,72L239,72.5L237.5,73.5L237.5,74L238.5,74L239,73.5L239.5,73L240,73L240.5,73L241,72.5L241.5,72.5L242,73.5L241,74L240.5,74L240.5,75.5L240.5,76L240,76.5L239,77.5L238,78L237,79L236,79.5L235,80.5L234,81.5L232.5,82.5L232,83.5L229.5,83.5L227.5,84L226.5,84L227.5,84L228,84.5L228.5,84.5L230,84.5L230.5,84.5L231.5,85.5L231,86L230,86.5L230.5,88.5L231,89.5L230.5,90L231,93.5L230,93.5L230,95.5L230.5,97L230.5,98L231,99L231,100L230,102L230,103L230.5,103.5L230.5,104.5L230.5,106.5L230,108L230,109.5L229,111L228.5,112.5L228,116L227.5,117L226.5,117.5L226,117L225,116.5L224.5,117L223,117.5L221,117L219,117.5L218.5,118L219,119L218,119.5L217.5,119L217,119.5L216.5,120L215.5,121.5L215,122L215,123.5L215.5,124.5L216.5,126L215,128L214.5,128L212.5,127.5L209,129L205.5,128L206,127L206,126.5L206,125.5L206,124.5L206,123.5L205.5,123L205,122L203,118.5L202.5,117L202,116.5L202.5,116.5L203.5,117.5L204,117L204.5,117L204,116L203.5,115.5L203.5,114.5L204,114.5L204.5,114.5L205,113.5L205,112L204,112L203.5,111.5L202.5,109.5L201.5,108.5L199.5,104.5L198.5,101.5L198,102L197.5,100.5L197.5,99.5L197,98.5L196,98L196,97.5L196,94.5L195,94.5L194,93L194,90L193,89.5L192.5,89.5L192.5,89L192.5,88L192.5,85.5L192,83L192,82L192,81.5L192,80.5L192,80L192.5,80L193.5,80.5L194,82.5L194.5,82.5L195,82L195.5,81L196,79L196,77L195.5,75.5L195,73.5L196,72L196.5,70.5L197,69.5L197.5,69L198.5,69L199,68L200,67L200.5,66.5L200.5,64.5L200.5,63.5L200.5,63L201,61.5L200.5,60.5L200,58.5L199,56L198.5,54.5L199,54L200,54L201,54L201.5,53.5L201.5,53L201.5,52L202,51.5L202,50.5L202.5,49.5L201.5,48.5L200.5,47L199.5,47L198.5,46L197.5,45L198,41.5L198,39L198,38.5L198,37.5L197,33.5L197,32.5L197,31.5L197,30L197,29L197,28.5L197.5,28L197,27L197,26.5L196,24L197,21.5L197,20L197.5,19L199,16.5L199.5,15L200,15L200.5,14.5L201.5,13.5L202.5,13L203.5,13L205.5,13.5L207,14L207.5,13.5L208,12.5L208,11.5L208,10.5L208,9L207.5,8L206.5,7L205,6.5L206.5,3.5L207.5,1.5L208,0L248.5,0ZM248,91.5L248,92L247.5,92L247,91.5L247.5,90.5L248.5,90.5L249,90.5ZM241,77.5L241,77.5L240.5,77.5L241,77L241,76.5L241.5,76.5ZM241.5,71.5L241.5,72L241.5,71.5L241.5,71L241.5,70.5L242,70.5L242,71.5Z","c":[217,66.8]},{"k":"ES","n":"Spain","p":"M92.5,290L93,289L93,288.5L93.5,288.5L94,288.5L96,289.5L96.5,290L92.5,290ZM20.5,290L20.5,289.5L20.5,288.5L20.5,288L20.5,287.5L19.5,287.5L19,287L18.5,286.5L18,287L16.5,286.5L15.5,286L15.5,285.5L15,285.5L14.5,286.5L13.5,287L12.5,287L11.5,286.5L10.5,286L10,286L9.5,285.5L7.5,285.5L7.5,285L6.5,285.5L5.5,285.5L5,285.5L5,285L4.5,284L5,284L6,283L6,282.5L5.5,282L5.5,281.5L5.5,281L5,281L4.5,281L2,281L1.5,281L0.5,281.5L0,282L0,279L0.5,278.5L1.5,278L1,278L0.5,277.5L0.5,277L1,277L1.5,276L1,276L1,275.5L1.5,274L1.5,273.5L1.5,273L0,273.5L0,272L1,271L1,270.5L0,270.5L0,265L1,265L1.5,265L3.5,264L5,264.5L6.5,265L7.5,264.5L8.5,264.5L9.5,264L9.5,263.5L9.5,263L10,262.5L11,262L12.5,261.5L14,261.5L15.5,261.5L16.5,262L17.5,262L18.5,263L19.5,264.5L21,265.5L22.5,265.5L25.5,266L26.5,266.5L29,266.5L30.5,267L32.5,267L34,268L37.5,269L39.5,270.5L44.5,272.5L46.5,273L49.5,273L51,272.5L52,273L53.5,273L54,273L55,274L58.5,276L59.5,275L60.5,275L62.5,276L65,277.5L66.5,278L68.5,278L70,277.5L70.5,277.5L70.5,278.5L71,279L72,279.5L72.5,279.5L73,280L74,280.5L73.5,281.5L73,282L72.5,282.5L73,282.5L73,283L73.5,283L74,282.5L74.5,282.5L74.5,283L75.5,283.5L77.5,285L78.5,285L79.5,285.5L81,287.5L82,287.5L82.5,287.5L83.5,287.5L84,287.5L84.5,288L85,288.5L85.5,289.5L86,289.5L88.5,289.5L89,290L89.5,290L90,290L20.5,290Z","c":[50,271.2]},{"k":"SK","n":"Slovakia","p":"M291.5,202.5L291.5,203.5L291,204.5L290.5,205.5L290.5,207L290.5,208L289.5,209.5L289.5,212L286.5,213L286,213L285.5,213L285.5,212.5L285,212.5L285,212L284.5,211.5L284,211L283.5,211L283,211L281.5,211.5L280,212L279.5,212L278.5,211.5L276.5,212L275,212.5L275,213L274,215.5L272.5,217L271,218L270.5,218.5L270,218L269,217.5L268,217.5L267.5,217.5L267,218.5L267,219L265.5,220L262.5,220.5L261.5,221.5L261,222.5L261.5,223L261,224L259,224.5L256,225L254,225L252.5,225.5L251.5,225L250,224L248.5,223L248,223L248,222.5L247,222.5L247,223L246.5,222.5L246,222L245,220.5L244,218L244,217.5L244,216.5L244.5,216L244.5,215.5L244.5,215L244.5,214L245,212.5L245.5,212L246,211.5L247,211.5L248.5,211.5L250,211.5L251,210.5L251.5,210L252,209.5L252,209L252.5,209L253.5,208.5L253.5,208L253.5,207.5L253.5,206.5L253.5,206L254,205.5L255.5,204.5L255.5,204L256,203.5L256.5,203L257,202.5L257.5,202L258,202L258.5,202L259,201.5L260,201.5L260.5,202L260.5,203L262,202.5L263,201L264,200L264,199.5L264.5,200L265,201L266,201.5L266,202L266.5,202L267,202L267.5,202.5L267.5,203L268,203.5L267.5,204.5L268,204.5L268.5,204.5L269,204L270,204.5L270.5,203L271,202.5L271.5,202L272,201.5L272.5,201.5L273,201.5L273,201L273.5,201L274,201L274.5,201L275.5,201L276,201.5L277,201.5L277.5,201.5L278,201L278.5,200L279,200L279.5,199.5L280.5,199.5L283,199.5L284,199.5L285.5,200L286,200.5L286.5,201L287,201.5L288.5,202L291,202.5Z"},{"k":"SI","n":"Slovenia","p":"M243,243L242.5,243L241.5,243L241,243L240.5,243.5L241,245L240.5,245L239.5,245L239,245L238.5,246L238,246.5L237.5,247L237,247L236,247.5L235.5,248L235,248.5L235,249L236,249.5L236,250.5L236,251.5L236,252L235.5,252.5L234,253L232.5,254.5L233.5,255.5L233,256.5L233.5,257.5L232.5,258L231.5,258L230,257.5L229.5,257.5L229,258L228.5,258L228,257.5L227,256.5L226.5,256L226.5,255.5L226,255.5L226,256L225.5,256.5L225,257.5L224.5,258L223.5,258L222.5,258L222,258.5L221,258.5L220.5,258.5L220,259L217.5,258.5L217,258L217.5,257.5L218.5,257L219,257L219.5,257L220,256.5L219.5,255.5L218.5,254.5L217.5,254.5L217,254L217,252L216,252L216,251.5L216,251L216.5,250.5L217,250L217,249.5L217,249L216.5,249L216,249L215.5,248.5L215,249L215,248.5L215,248L215,247.5L215.5,247L216.5,246L217,245.5L217.5,245.5L217.5,244.5L218,244.5L219,244.5L219.5,245L220.5,245L221,245.5L223,245.5L224,245.5L224.5,245.5L225,245.5L225.5,246L225.5,245.5L226,245.5L226.5,245L227,244.5L227.5,244L228,243.5L228.5,243L229,243L229.5,242.5L231,242L233,242L234,242L235,241L236,241L238,241L238,239.5L238.5,239L239,238.5L240.5,238.5L241,239.5L241,240.5L241.5,240.5L241.5,241.5L242,242L243,243Z"},{"k":"RS","n":"Serbia","p":"M298,290L298.5,288.5L298.5,287.5L298.5,287L297.5,287L295,286.5L295,285.5L294,285L293,285L293,284.5L292,283.5L291,283L290,282.5L289.5,282L289,282L288.5,281.5L288.5,281L288,281L287.5,281.5L286.5,282.5L287,283.5L287,284L285.5,285.5L285.5,286L286,286.5L284.5,287.5L284.5,287L284.5,286.5L283.5,286L282.5,285.5L280.5,284.5L279.5,284.5L278.5,284.5L277.5,284L277,283.5L276.5,283.5L275,281.5L273.5,281L272.5,280.5L272.5,280L272.5,279.5L273,278.5L273.5,278.5L274,278.5L274.5,279L275,279L275,278.5L275,277.5L275,277L273.5,275L272.5,274L272,273.5L272.5,273.5L273,273.5L274,273.5L275,273L275,272.5L275,272L273.5,271L272.5,270L271.5,269.5L270.5,269.5L270.5,269L270,268.5L270,268L270,267L270.5,266.5L271,265.5L271.5,264L271.5,263L271.5,262L271.5,261.5L271,261.5L270.5,261L269.5,261.5L268.5,262L268,261.5L268.5,261.5L269,261.5L269,260.5L268.5,258.5L269,258.5L269,258L269,257.5L269.5,258L270.5,258L271.5,257.5L271.5,257L271,257L270.5,256.5L270,256.5L268.5,256L267.5,255L267.5,254.5L267.5,254L268,253.5L267.5,253.5L266.5,253L266.5,252.5L266.5,252L266,250.5L265,249.5L265.5,249L265.5,248.5L266,248L266.5,248L267,247.5L267,247L268,247.5L268.5,247L269,247L269.5,246.5L270,246L270.5,245.5L271,244.5L271.5,244.5L272.5,244.5L274,244.5L274.5,244L276.5,244L277,244L277.5,244.5L278,245L279,246L279.5,246.5L280.5,246.5L281,247L282,248L282.5,248.5L283,248.5L283,248.5L283.5,249.5L283.5,250.5L283.5,251.5L283.5,252L284,252L284.5,252.5L285.5,253L286,253.5L287,254L287.5,254L288,254.5L289.5,254.5L290,254.5L290.5,255L291,255.5L290.5,255.5L290.5,256L290.5,257L290,257.5L290.5,258L291,258L291.5,258L292,258.5L291.5,258.5L291,259L290.5,259L290,259L290.5,259.5L292,260L292.5,260L293,260.5L294,261L296,261L297,261L298,262L298.5,261.5L300,260L301,259.5L302.5,260L303.5,260.5L303.5,261L302.5,261L302,261.5L301.5,262L301.5,263L302,263.5L303,264L303.5,264L304,264.5L304,265.5L303.5,266.5L303.5,267.5L302.5,268.5L302,268.5L302,269L302,270.5L302,271.5L302.5,272.5L303,273L303.5,274L304,275L304.5,275.5L306,276L307,276.5L307.5,277L308,278L309,278.5L309,279.5L309,280L308.5,281L308,281.5L307.5,283L306,283L305.5,283.5L305,284.5L305.5,285.5L305.5,286.5L306,287.5L306.5,288.5L306.5,289L306,290L298,290Z"},{"k":"SM","n":"San Marino","p":"M207.5,280L207,280L207,279.5L207.5,279L208,278.5L208,279Z"},{"k":"RU","n":"Russia","p":"M330,102.5L329.5,102.5L329,103L328.5,103.5L328.5,104L328,104L327.5,104.5L326.5,105.5L326,105L325.5,104.5L325.5,104L325.5,103L325,102.5L324.5,102.5L322.5,102L322,102.5L321,103.5L320.5,103.5L320,103L319.5,102.5L319,102L317.5,102.5L317,103L315.5,102L315.5,101.5L315.5,100.5L315.5,100L315,99L314,97.5L314,97L313,96.5L313,96L312.5,95.5L312,95L311.5,94L311,93.5L310,94L310,92.5L309.5,91.5L309.5,90.5L310,90L310,89.5L310,88.5L309.5,88L308.5,87.5L307,87L307,86L306.5,86L305.5,86L305.5,85.5L305.5,85L305.5,84L306,83L306,82.5L306,82L307.5,81.5L307.5,81L307.5,80.5L307,80.5L306.5,80L306,79L305,78L304.5,77L304,76L304,75.5L304,74.5L304,74L302.5,70.5L302,69.5L302,69L302.5,68.5L303,67.5L303.5,65.5L303.5,64L303.5,62.5L304,62.5L304.5,62L304.5,61.5L305,61L305,60.5L304,60L304,59L303.5,57.5L303,56.5L303,56L303.5,55.5L304.5,56.5L305,56.5L305.5,56L305.5,55L306,54L306.5,54.5L307.5,54.5L308,54L308.5,54L309,53.5L309,52.5L309,52L309.5,51L313,51L316,51L316,50.5L316,50L315,49.5L314.5,49.5L313.5,48.5L312.5,47.5L311.5,48L310,48.5L308,49L306,47.5L305,47.5L303.5,46L303.5,45.5L304.5,46L304.5,45L304,44L303.5,44L303,43.5L301,45.5L299,46.5L300.5,43.5L301.5,41L302,40.5L302.5,40L303,39L303,38.5L304.5,36.5L305.5,34.5L306.5,32L307,31.5L307.5,30.5L308,28L308.5,27L309.5,24L310,22.5L310.5,21.5L312,18.5L313,16L313,14.5L313,13L313,11.5L313,10L313,9.5L312,8.5L311.5,8L310.5,7.5L310,6.5L308.5,6L306,5L304.5,4L301.5,2.5L301,2L301,1.5L302,0.5L302.5,0L330,0ZM265.5,124L265,125.5L263.5,128.5L264.5,128.5L265,128.5L266,129L267,129L268,128.5L268,126L268,124L268.5,124L269,123.5L269.5,124L270.5,124.5L271.5,124.5L273,125.5L274.5,125.5L275,125.5L276.5,125L278,125L279,126L279.5,126.5L280.5,127.5L280,130.5L280,131L280.5,132L281,133L281,134L276.5,134.5L272.5,135L269,135.5L265,135.5L262,136L259.5,136L257.5,136.5L257,136L258,135L258.5,133.5L259,132L259,131L259,130L260,129L262,129L263,128L264,126.5L265,125L265.5,124Z"},{"k":"RO","n":"Romania","p":"M330,267.5L328.5,268L325,268L321.5,268L319.5,268.5L317,269L313,268.5L310,269L307,270L306.5,269.5L306.5,268.5L306.5,268L307.5,267.5L307.5,267L307.5,266.5L306.5,266L305,265.5L304,265L304,264.5L303.5,264L303,264L302,263.5L301.5,263L301.5,262L302,261.5L302.5,261L303.5,261L303.5,260.5L302.5,260L301,259.5L300,260L298.5,261.5L298,262L297,261L296,261L294,261L293,260.5L292.5,260L292,260L290.5,259.5L290,259L290.5,259L291,259L291.5,258.5L292,258.5L291.5,258L291,258L290.5,258L290,257.5L290,257L290.5,257L290.5,256L290.5,255.5L291,255.5L291,255L290.5,255L290,254.5L289.5,254.5L288,254.5L287.5,254L287,254L286,253.5L285.5,253L284.5,252.5L284,252L283.5,252L283.5,251.5L283.5,251L283.5,250.5L283.5,249.5L283,248.5L283,248.5L282.5,248.5L282,248L281,247L280.5,246.5L279.5,246.5L279,246L278,245L277.5,244.5L278,244L280,243L281,243.5L281.5,243.5L281.5,243L282,242.5L282,242L282.5,241.5L284.5,241.5L285,241L285.5,240.5L285.5,240L285.5,239.5L286,239L286,238.5L286,238L286,237L286.5,236.5L286.5,236L287,235.5L287.5,235L287.5,234L287.5,233.5L288,232.5L288.5,231L288.5,230.5L288.5,230L289,229.5L289.5,228.5L289.5,226.5L290,226L290.5,225.5L290.5,225L290.5,223.5L290.5,223L291,222.5L291.5,222L292,221L292.5,220.5L293,220L293.5,219.5L294,219.5L295,219.5L295.5,219L297,217L297,216.5L297.5,216.5L298.5,215.5L298.5,215L299,214.5L299.5,214.5L301.5,215L303.5,214.5L304,214.5L304,215L307,215L307,214.5L307.5,214.5L308.5,215L309.5,214.5L310,214L311,214L312,214L312.5,214.5L314.5,215.5L315,216L316,216L316.5,215.5L317.5,214.5L319.5,212.5L321.5,212L323,211L325.5,210L326,209L326,208.5L326,207L327,206.5L328,206L328.5,206L329.5,205.5L330,205.5L330,267.5Z"},{"k":"PT","n":"Portugal","p":"M0,282L0.5,281.5L1.5,281L2,281L4.5,281L5,281L5.5,281.5L5.5,282L6,282.5L6,283L5,284L4.5,284L5,285.5L5.5,285.5L6.5,285.5L7.5,285.5L9.5,285.5L10,286L10.5,286L11.5,286.5L12.5,287L13.5,287L14.5,286.5L14.5,286L15,285.5L15.5,285.5L15.5,286L16.5,286.5L18,287L18.5,286.5L19,287L19.5,287.5L20.5,287.5L20.5,288.5L20.5,289.5L20.5,290L0,290Z"},{"k":"PL","n":"Poland","p":"M294.5,169L295,170L295.5,170.5L295.5,171.5L295.5,172L296,172.5L297.5,174L298.5,175.5L299,176L300,177L300.5,177L300,177.5L299.5,177.5L299.5,178.5L300,179L301,180L301,181L300.5,181.5L300.5,182.5L300.5,183L298,184.5L297,186L296,187L295.5,188.5L294,191L293.5,192L293,193L291.5,195.5L291.5,196.5L291.5,197L292.5,198.5L292.5,199.5L292.5,200.5L292.5,201L293.5,201.5L294,202.5L294,203L293,202.5L292,202.5L291.5,202.5L291,202.5L288.5,202L287,201.5L286.5,201L286,200.5L285.5,200L284,199.5L283,199.5L280.5,199.5L279.5,199.5L279,200L278.5,200L278,201L277.5,201.5L277,201.5L276,201.5L275.5,201L274.5,201L274,201L273.5,201L273,201.5L272.5,201.5L272,201.5L271.5,202L271,202.5L270.5,203L270,204.5L269,204L268.5,204.5L268,204.5L267.5,204.5L267.5,204L268,203.5L267.5,203L267.5,202.5L267,202L266.5,202L266,202L266,201.5L265,201L264.5,200L264,199.5L264,200L263,201L262,202.5L260.5,203L260.5,202L260,201.5L259,201.5L259,201L259,200L257,198.5L256.5,198L256.5,197.5L256.5,197L256,196.5L254.5,196.5L254,197L254,196.5L253,196L252.5,196L252,195.5L251.5,195.5L251.5,196L250.5,196.5L250,196.5L249.5,196L249,195.5L248.5,195L248,194.5L248,194L248.5,193.5L249,193L248.5,192.5L248.5,192L248,192.5L247.5,193L246.5,193L246,193L244,191.5L242.5,191.5L241.5,191.5L242,192.5L242.5,193.5L242,194L241.5,194.5L241,195L240.5,195.5L240,196L239.5,195.5L238.5,194L237,193L237,192.5L236.5,192.5L236,192L236,191.5L236.5,191L237,191L237,190.5L237.5,190L237.5,189.5L237,189L236,189L234.5,189.5L234,189.5L233.5,189.5L233.5,189L233,189L232.5,188.5L231.5,188L231,188L229.5,187.5L228.5,187.5L228,187L227.5,186.5L227.5,185.5L226.5,185L225,185L225.5,186L225,186.5L224.5,187L224,187L224.5,185L225,184L225,182L224.5,180L224.5,179.5L224,179L222.5,178.5L222.5,178L222.5,177L222.5,176.5L222,176L221.5,175L221.5,174.5L222,173.5L222,172.5L222,171.5L222.5,171L222,170.5L221.5,170L222,169.5L221.5,169L221,168.5L220.5,168L220.5,167.5L220.5,166.5L221,165.5L220,164L217.5,162L216.5,161L216.5,160L217,159.5L218,159L218.5,158L218.5,156.5L218.5,155.5L217.5,152L217.5,151L217,150L217,149.5L219,150.5L219.5,150.5L219.5,150L219.5,149L219.5,148.5L217.5,148L216.5,148L216.5,147L217,147L218,147L220.5,145.5L224.5,144L229,142L230.5,141.5L231.5,141.5L231.5,140.5L232,140L232.5,139L234,137.5L236.5,137L237,136L239,134.5L243,133L245,132.5L247,132.5L248.5,133L250.5,134.5L250,134.5L248.5,133.5L248,133.5L249.5,136.5L250,137.5L251.5,138L252.5,138L255.5,137.5L257,136.5L257,136L257.5,136.5L259.5,136L262,136L265,135.5L269,135.5L272.5,135L276.5,134.5L281,134L281.5,133L282,133L283,133.5L283.5,134L284,134L284.5,134L285.5,134.5L286,135L287,135.5L287.5,136.5L287.5,137.5L287.5,138L289.5,142.5L291.5,146.5L292.5,148.5L293,149.5L293.5,151L294,152.5L294,153.5L293.5,154L291,156L290.5,156.5L290,158L289.5,159.5L289.5,160.5L290.5,160.5L292,161.5L293,161.5L293.5,162.5L294,163.5L293.5,164.5L294,165.5L294,166L293.5,167L294,168Z","c":[260.6,168.3]},{"k":"NO","n":"Norway","p":"M208,0L207.5,1.5L206.5,3.5L205,6.5L206.5,7L207.5,8L208,9L208,10.5L208,11.5L208,12.5L207.5,13.5L207,14L205.5,13.5L203.5,13L202.5,13L201.5,13.5L200.5,14.5L200,15L199.5,15L199,16.5L197.5,19L197,20L197,21.5L196,24L197,26.5L197,27L197.5,28L197,28.5L197,29L197,30L197,31.5L197,32.5L197,33.5L198,37.5L198,38.5L198,39L198,41.5L197.5,45L198.5,46L199.5,47L200.5,47L201.5,48.5L202.5,49.5L202,50.5L202,51.5L201.5,52L201.5,53.5L201,54L200,54L199,54L198.5,54.5L199,56L200,58.5L200.5,60.5L201,61.5L200.5,63.5L200.5,64.5L200.5,66.5L200,67L199,68L198.5,69L197.5,69L197,69.5L196.5,70.5L196,72L195,73.5L195.5,75.5L196,77L196,79L195.5,81L195,82L194.5,82.5L194,82.5L193.5,80.5L193,80L191.5,79.5L190.5,79L189.5,79L189,77.5L188.5,76L188,75.5L188,73L188,72L188,71L187.5,72L188,73.5L187.5,74L186.5,74.5L186.5,75L187,75.5L187,76L187,77.5L185.5,80.5L185,81L184.5,81L183.5,81.5L183,82L182.5,81L181.5,79.5L181,79.5L181.5,80.5L182,81L181.5,81.5L181.5,82L181,82L179,83L180,84L179.5,84.5L178.5,84.5L178.5,85.5L176.5,87L173.5,90.5L172,91.5L171,92.5L170.5,92.5L169,93L166,94L164.5,93.5L163,93.5L162.5,93L162.5,92.5L162.5,92L162,92L161.5,92L161.5,93L161,93L160,92.5L160,92L160.5,91.5L161,91L160.5,90.5L159.5,90.5L159,90.5L156.5,88.5L156,88L154.5,86.5L153.5,85.5L153,84L153.5,82.5L153.5,80.5L154,80L155.5,81L157.5,82L158,81.5L159,80.5L157.5,81L157,80.5L156,79.5L156,79L156.5,78.5L156.5,78L156.5,77.5L156.5,76.5L157.5,75.5L158.5,75L159,74L160,73.5L160,73L159,73.5L158,74L157,75L156,75.5L155,76L154.5,76L154,76.5L153.5,77.5L152.5,78L151,78L151,77L151.5,74L152,72.5L152.5,71.5L153,71.5L153.5,71L154,71L154.5,71L155.5,71.5L156.5,70.5L157,70.5L159,69.5L158.5,69.5L157.5,69.5L157,69.5L156,70L155.5,69.5L155.5,69L156,68.5L157.5,67L158,66L158.5,65.5L158.5,65L158.5,64L160,62.5L161,62L161.5,62.5L161,64.5L161,65.5L162,62.5L162.5,62L163,61.5L164,61L164.5,61L163,61L160,62L158.5,62.5L158.5,63.5L157.5,64.5L157,65L156.5,66.5L156,67L155.5,67L154.5,68.5L154,69.5L153,70L152.5,71L152,71L151.5,71.5L151.5,70.5L151.5,69L152,68L152.5,67L152,66.5L152.5,66L153.5,66L154,66L155.5,65.5L155.5,65L155,65L153.5,65L153,64.5L152.5,63L152,61L152.5,60.5L155,59L155.5,58L154.5,59L153,59.5L152,58.5L152,57.5L151.5,55.5L152,54.5L152,53L152.5,52.5L153,53L153.5,53L155,53L158,52.5L160,53L161,53L162,52.5L163.5,52.5L164,53L164.5,53.5L164.5,54.5L165,55L165,54L165,53L168,52L168.5,51.5L167.5,51.5L167,50.5L167.5,49L167.5,48.5L167,49.5L166.5,50.5L166.5,51.5L166.5,52L166,52L164.5,52L163.5,51.5L162.5,51.5L162.5,51L162.5,50.5L162,50.5L162,51L161.5,52L160.5,52.5L159,52L156,52L154.5,52.5L154,52.5L152.5,51L152,50.5L152,48.5L152,48L153.5,47.5L154,47.5L154.5,47.5L154,47L153.5,46.5L153,45.5L152.5,45L152,44L152,43L152,42L152.5,41.5L153.5,42L155.5,42L157.5,43L159,43.5L161.5,43.5L163.5,42.5L163,42.5L161.5,43L159.5,42.5L157,41.5L155.5,41L154.5,41.5L153.5,41L153.5,40L153.5,38.5L154.5,38.5L155,38.5L155.5,37.5L156,37.5L156.5,36.5L157.5,35.5L158,35.5L158.5,35L159,35.5L159.5,35.5L159.5,36L160.5,36L163,35.5L163.5,34.5L162,35L161,35.5L160,35.5L160,35L160.5,34.5L161,34L161,33L161.5,32.5L162,32.5L163,32.5L164,32.5L165.5,32.5L167,33L168.5,34L169,34L169.5,33.5L168.5,33L168.5,32.5L169,32L170.5,31.5L172.5,31.5L172,31L168,31.5L167,31L166.5,31L165.5,31.5L164,31.5L164.5,30.5L165,29L165.5,28.5L166,28L168,27.5L169,26.5L169.5,26.5L170,26.5L171,26.5L172.5,26.5L173,28L173.5,28.5L175.5,30L175.5,29.5L174,27.5L173.5,27L173,26L173,25L173.5,24L175.5,24L175.5,23.5L176,22.5L175.5,22.5L175,22.5L174.5,22L174,21.5L174.5,21L175.5,20L176,19.5L177,19.5L179,20.5L178.5,21.5L178.5,22L179,22L180,20.5L181,20L181.5,20L182,19.5L183,21L183.5,21.5L184,23L184.5,22.5L185,22L186,22L187.5,22L188,22L188.5,22L188,21L188,20.5L188.5,19.5L189.5,18.5L190.5,18.5L191,18L192,17L191.5,16.5L191,16L191.5,15.5L192.5,14.5L192.5,14L191.5,14L191,14L190.5,15L189.5,15.5L189.5,16L190,16.5L189.5,17.5L186,20.5L184.5,21L183.5,21L183.5,20.5L183,20L182.5,18.5L182,18.5L181.5,19L181.5,18.5L181.5,17.5L182,16.5L183,16L183.5,15L184,13.5L185.5,12L187,9L189,8L189.5,7L190,6.5L191,5.5L191.5,5.5L192.5,4.5L193.5,3.5L193,3.5L192,4L191.5,4.5L191.5,3.5L191.5,2.5L192.5,1.5L194.5,0L208,0ZM151.5,52.5L151,52.5L150.5,52.5L151,51L151.5,51.5ZM151.5,63L151.5,64.5L151,64L151,63.5L150.5,63L151,62.5L151,61.5L151,61L151.5,61.5ZM175,19L174,19L174,18.5L174.5,18L176.5,17.5L176.5,17L177,17.5L177,18.5L176.5,18.5ZM172.5,23.5L172,23.5L171.5,23L171,22.5L171.5,22L172.5,21.5L173,22L173,23ZM191,3L190.5,3.5L190,3L188.5,3.5L188,3L188.5,2L190,1.5L190.5,1.5L191,2.5Z","c":[177.5,54.7]},{"k":"NL","n":"Netherlands","p":"M150.5,189L150,189L149,188.5L148.5,188.5L148,188.5L148,188L148,187.5L148,187L148.5,186.5L149,186L148.5,186L149,185.5L149.5,184.5L149.5,184L149.5,183.5L149,183.5L148,183L147.5,182L147,182L147,181.5L146.5,181.5L145.5,182L144.5,181.5L143.5,180.5L143.5,180L143.5,179L143,179.5L142.5,179.5L141.5,179.5L141.5,179L141.5,178.5L141,178.5L140,179.5L139.5,179.5L139,179L139,178.5L138.5,178.5L138,179L138,180L137,180L136.5,179.5L136,179.5L135,178.5L133.5,179L132.5,178.5L131.5,178L131,178L130.5,177L131,176.5L131.5,176.5L133,176.5L134,177L136,178.5L136.5,178.5L137,178.5L137,178L136.5,178L135.5,177.5L135,176.5L136.5,176.5L136,175.5L135,174L135,173.5L135.5,172.5L136,171.5L136.5,171.5L137,170.5L138.5,169L139.5,167.5L140.5,166L141.5,161L142,160.5L142.5,159.5L143,159.5L143.5,160L145,159.5L147.5,158L148,156.5L149,155.5L151.5,154.5L153,154L155.5,154L157,154L159,154L159.5,155L160,155.5L161,156L162,156L162,157.5L161.5,160.5L161,161.5L160.5,163L160.5,164.5L160,164.5L158,164.5L157.5,164.5L157.5,165.5L157.5,166L158,166.5L158.5,167L159.5,167L160,167.5L160,168.5L160,169.5L159.5,170L158.5,171L158,171.5L157.5,171.5L157.5,172.5L158,173.5L157.5,174L155.5,174.5L155,174.5L154.5,175L154,174.5L153,174L152.5,174L152,174.5L151.5,174.5L151,175.5L152,177.5L152,178L152.5,178.5L153,179.5L153,180L152.5,180.5L152.5,181L151.5,182.5L151.5,183.5L152,183.5L150.5,185L150,185L149.5,185L150,185.5L150,186L150.5,186L151,186.5L151,187ZM136.5,179.5L136.5,180L136,180.5L135,181.5L134,181.5L133,181.5L132.5,181L132,180.5L131,180.5L130.5,180.5L130.5,181L130,181L130,180.5L129.5,180L129.5,179L130,179L131.5,179L132.5,179.5L134,179.5L135,179.5L135.5,180ZM155.5,153L154,153L155,152.5ZM152,153.5L150.5,153.5L150,153L150.5,153L151.5,153L152,153ZM145.5,155L144,156L144,155.5L145,155ZM147.5,154L146.5,154L148,153.5L149,153.5L149.5,153.5ZM143.5,158L143,159L142.5,158.5L142,158L142.5,157.5L143.5,156.5ZM135,174.5L135.5,175.5L135.5,176L134.5,176L133.5,175L133,175.5L132.5,175L132.5,174.5L133.5,174.5ZM158.5,152L157.5,152L158,151.5L158.5,151.5L159,151.5Z","c":[148.6,168.4]},{"k":"ME","n":"Montenegro","p":"M266.5,290L266.5,289.5L266,288L266,287.5L266.5,287L267.5,287L267.5,285.5L267.5,285L268,284.5L268,284L268.5,283.5L269.5,282.5L270,282.5L270.5,283L271,283L271,282L270.5,281L270,280.5L270,280L270,279.5L271,279.5L271.5,280L271.5,279.5L272,279.5L272.5,279.5L272.5,280.5L273.5,281L275,281.5L276.5,283.5L277,283.5L277.5,284L278.5,284.5L279.5,284.5L280.5,284.5L282.5,285.5L283.5,286L284.5,286.5L284.5,287.5L283.5,288.5L282.5,288.5L282,288.5L282,289L282.5,289.5L282.5,290L266.5,290Z"},{"k":"MD","n":"Moldova","p":"M330,205.5L330,205.5L329.5,205.5L328.5,206L328.5,205.5L330,204L330,205.5Z"},{"k":"MC","n":"Monaco","p":"M159.5,282L159,282L159,281.5L159.5,281.5Z"},{"k":"LU","n":"Luxembourg","p":"M151,197L151,197.5L151,198.5L151.5,199L152,200.5L153,201L153.5,201.5L154,201.5L154,202L154,203L153.5,203.5L153,204L153,205.5L152.5,206L152,205.5L151.5,205.5L151,205.5L150.5,206L150,206L149.5,206L149,205.5L148.5,205L148,204.5L148.5,204L149,203.5L148.5,202L148,202L147.5,201L148,200.5L148,200L148,199.5L148.5,199L148.5,198.5L149,197.5L150,196.5L150.5,196.5L151,197Z","c":[150.8,202.7]},{"k":"LT","n":"Lithuania","p":"M265.5,124L265.5,124L266,122.5L266,121.5L266,120L266,119.5L266.5,120L266.5,121L266,123ZM281,134L281,133L280.5,132L280,131L280,130.5L280.5,127.5L280.5,127L279.5,126.5L279,126L278,125L276.5,125L275,125.5L274.5,125.5L273,125.5L271.5,124.5L270.5,124.5L269.5,124L269,123.5L268.5,124L268,124L267.5,123L267.5,121.5L266.5,119.5L265.5,117L265,114.5L265,113.5L266.5,112L268.5,110L269,109.5L271.5,108L273.5,108L275.5,108L276.5,107.5L277.5,107L278,107.5L278.5,108L279,107.5L279.5,107L282.5,107L283.5,107L284,107L285.5,107L286.5,107L288.5,106.5L289,106.5L289.5,106L290.5,105L291,104.5L291.5,104.5L292,104.5L292.5,105L293.5,106.5L294.5,106.5L297.5,107L298,107L300,108L301,108.5L301.5,109L303,110L303.5,110.5L304.5,111L305.5,111L306,111.5L306,112.5L306,114L306,115.5L306.5,115.5L307.5,115.5L308.5,115.5L308.5,116L308,116.5L308,117L307.5,118L305.5,118.5L305,118.5L305,119.5L305,120.5L304.5,121L303.5,121.5L303,122L302.5,123L302.5,124.5L302.5,125.5L303,126.5L302.5,127L302.5,128L302,129.5L302,130L302.5,130L303,130L303.5,130L304,130.5L304,131L304.5,131.5L304,132L303.5,132L303,132.5L302.5,132L302.5,131.5L302,131L301.5,130.5L301,131.5L300.5,131.5L300,132L299.5,133L299,133.5L297.5,133.5L297.5,134L297.5,135.5L297.5,136L296,136L295,137L294,137.5L293.5,137.5L293,137L292.5,137L291.5,137.5L291,137.5L290.5,137.5L289.5,138L288.5,138.5L287.5,138L287.5,137.5L287.5,136.5L287,135.5L286,135L285.5,134.5L284.5,134L284,134L283.5,134L283,133.5L282,133L281.5,133Z"},{"k":"LI","n":"Liechtenstein","p":"M180,238.5L179.5,238.5L179.5,238L179.5,237L179.5,235.5L180,236.5L180,237L180.5,237.5L180.5,238Z"},{"k":"LV","n":"Latvia","p":"M306,111L305.5,111L304.5,111L303.5,110.5L303,110L301.5,109L301,108.5L300,108L298,107L297.5,107L294.5,106.5L293.5,106.5L292.5,105L292,104.5L291.5,104.5L291,104.5L290.5,105L289.5,106L289,106.5L288.5,106.5L286.5,107L285.5,107L284,107L283.5,107L282.5,107L279.5,107L279,107.5L278.5,108L278,107.5L277.5,107L276.5,107.5L275.5,108L273.5,108L271.5,108L269,109.5L268.5,110L266.5,112L265,113.5L264,111L263.5,106.5L263.5,104L264.5,102L265,101L265,99.5L265,98L265,97L266.5,93.5L268,93L270,91.5L272,90.5L272.5,91.5L273,92L276,94L277,95L278.5,97.5L281.5,99L283.5,98L284,97L285.5,95.5L286,94L286,93L284.5,89L284,87.5L284,86L284.5,85.5L286.5,84L287,84L287.5,83.5L288.5,82.5L289,83L289.5,83.5L290,83L290,82.5L290.5,82.5L292,83.5L293,83.5L293.5,83.5L294,84L295.5,84.5L296,85L297.5,86L298,86.5L299.5,87L300,87.5L302,86L302.5,85.5L303.5,86L304.5,86L305.5,86L306.5,86L307,86L307,87L308.5,87.5L309.5,88L310,88.5L310,89.5L310,90L309.5,90.5L309.5,91.5L310,92.5L310,94L311,93.5L311.5,94L312,95L312.5,95.5L313,96.5L314,97.5L315,99L315.5,100.5L315.5,101.5L315.5,102.5L315,102.5L314,103.5L313,105.5L313,106L312.5,107.5L312,108L311.5,108L310.5,108L309,108L308,108.5L307.5,110L307,110.5L306,111Z"},{"k":"XK","n":"Kosovo","p":"M282.5,290L282.5,289.5L282,289L282,288.5L282.5,288.5L283.5,288.5L283.5,288L284.5,287.5L286,286.5L285.5,286L285.5,285.5L287,284L287,283.5L287,283L286.5,282.5L286.5,282L287.5,281.5L288,281L288.5,281.5L289,282L289.5,282L290,282.5L291,283L292,283.5L293,284.5L293,285L294,285L295,285.5L295,286.5L297.5,287L298.5,287.5L298.5,288.5L298,290L282.5,290Z"},{"k":"IT","n":"Italy","p":"M207.5,280L208,279L208,278.5L207.5,279L207,279.5L207,280ZM189,290L189,289.5L188.5,287.5L187,285.5L186.5,281L185.5,279.5L184.5,278.5L181.5,277.5L177,274.5L176.5,274.5L174,273.5L172,273L170,274L167.5,277L165.5,280L165,280.5L162,281L160,281.5L160,281L160,280.5L160,279.5L161,279L161.5,278L162,277.5L161.5,277L161.5,276.5L161,276.5L159,277L158.5,276.5L157,275.5L155,274.5L154.5,274L154.5,273L154.5,272.5L154.5,272L154,271.5L154.5,271L155,270L155.5,269.5L155.5,269L156,269L155.5,267.5L155.5,267L155,267L154.5,267L154,266.5L153.5,266L153,265.5L153,264.5L152.5,264L152.5,263.5L153,263L154,263L154.5,263L156,262L156.5,262L157,260.5L157.5,260L157,259.5L156,258.5L156,257.5L155,256L154.5,255.5L154.5,255L154.5,254.5L154.5,254L156,253.5L156.5,253L157,253L157.5,253.5L159.5,253L160.5,252.5L161.5,252.5L162,252.5L163.5,253L164,253L165.5,252L165.5,251.5L167,250L167,249.5L166.5,249L166.5,248.5L168,247.5L168.5,247L169,246.5L169.5,246.5L169.5,247L169.5,248.5L170,249L171,250L171.5,251L173,251.5L172.5,252.5L173.5,253.5L174,254L174.5,254.5L175,254.5L175,254L175,253.5L174.5,252.5L175,252L175,251.5L175.5,251L176.5,249.5L177,248.5L177,247L177,246L177.5,246L178.5,246L179,246.5L179,248L179.5,248.5L180,248.5L180.5,248.5L182,248L183,247.5L183.5,247.5L183.5,248L184.5,249.5L185,249.5L185.5,249L185,248.5L185,247.5L184.5,247L184.5,246.5L184.5,246L184.5,245L184.5,244.5L185,244.5L185.5,244L186.5,245L187,245L188,245L188,244.5L188,244L187.5,243.5L187.5,242.5L188,241L188.5,241L189,241L190,241L191,242L191.5,242L192.5,242L193,242L193.5,241L194,240L195,239.5L197,239.5L197.5,239L198.5,239L199,239L200,239L201.5,238.5L203.5,238.5L203,239L203.5,240L204.5,241L205,242L205.5,243L206.5,243L207.5,243.5L208.5,243.5L209.5,243.5L212.5,244L214.5,244.5L215.5,244.5L217.5,244.5L217.5,245.5L217,245.5L216.5,246L215.5,247L215,247.5L215,248.5L215,249L215.5,248.5L216,249L216.5,249L217,249.5L217,250L216.5,250.5L216,251.5L216,252L217,252L217,254L217.5,254.5L218.5,254.5L219.5,255.5L220,256.5L219.5,257L219,257L218.5,257L219,256.5L217.5,254.5L217,254.5L216,255.5L213.5,255L213,255L213,256L212,256.5L211,257L209.5,258L208,258.5L207,259L206.5,259L207.5,258L207,258L206,259L205,259.5L205,260.5L204.5,262L205.5,262.5L206.5,265L207.5,265.5L207.5,266.5L207,267.5L206.5,268L205.5,267.5L205,269L206,273L206.5,275.5L207.5,276.5L209.5,278.5L212,279.5L215.5,282.5L217.5,283.5L218.5,284L219.5,286L221,289L221,290L189,290Z","c":[198.2,274.8]},{"k":"IE","n":"Ireland","p":"M31.5,127L31.5,127.5L31,126.5L31,126L29.5,125.5L30,125L30.5,125.5L31.5,125.5L31.5,126ZM55.5,117.5L54,118L53.5,119.5L53,119.5L52.5,120L52,121L51.5,121L51,121L50.5,121.5L50,121L49.5,121L49,121.5L49.5,121.5L49.5,122L50,122.5L49.5,123L47.5,123L47,123.5L46.5,124L47,124.5L48,126.5L48,127.5L49.5,128.5L50,129L51,129L51.5,129.5L52,129.5L52,129L53,128.5L53.5,128.5L53.5,128L53,127.5L54,127L54.5,126.5L55,126.5L55.5,127.5L55.5,128.5L56,129.5L57,130L56.5,131.5L57.5,131.5L58,132L58.5,132L59,132L59.5,131.5L60,132.5L60,133L59.5,133L59,133L58.5,133.5L58.5,134.5L59,135L59,136.5L59,137.5L59,138.5L59,139.5L58.5,140L58.5,141.5L58.5,142L58.5,144L58.5,145L58,147L57.5,148L57,148.5L56.5,149.5L56,150L55.5,151.5L54,153.5L53.5,153.5L53,154L53.5,155.5L52.5,155.5L51.5,155.5L50.5,155L50,155L49.5,155L49,155.5L49,155L48.5,154L48,155L47.5,155.5L46.5,155L44.5,155L44,155L43.5,155.5L43,156L42.5,156L41,156.5L40.5,156.5L40,157L39,157.5L38,157.5L37.5,156.5L37,156L36,156L36.5,156.5L36.5,157L36,158L35.5,158L35,158L34,158.5L33,158.5L32,159L28,159L27.5,159L27.5,158.5L26.5,158L26,158L24.5,158.5L23.5,158L25,156.5L26.5,156.5L27,156L26.5,156L23.5,155.5L22.5,156L22,156L22.5,155.5L24,154.5L24.5,154.5L25,154.5L25.5,154L27,153.5L22.5,154L22,153.5L21.5,153L21,153L21,152L22.5,151L23,150.5L24,150.5L25,150L25.5,149.5L25,149.5L22.5,149L21.5,148.5L22,148L22,147.5L23.5,147L24,147L24.5,147.5L25,148L25.5,148L27,148.5L26.5,147.5L26.5,146.5L26.5,146L27,146L27.5,145.5L29,145L29.5,145L31.5,145L33.5,145L36,145L35,144.5L34.5,143.5L33.5,144.5L33,145L31,144.5L30.5,144.5L30,143.5L29.5,144L28,144L27,144L28.5,143.5L30.5,142L31.5,142L32,141L32,140.5L31.5,140L33.5,138.5L34,138.5L35,138.5L35.5,138.5L36,138.5L36.5,138L36,137.5L35,137L32.5,136.5L32,136L32,135L31.5,135L30.5,135L30.5,134.5L30,134.5L31,134L30,133.5L29,133.5L28.5,133L28.5,132.5L29,132.5L29,132L29,131L29.5,131L30,131.5L31,131L32,131.5L31,130.5L31,130L31,129.5L32.5,129L34,129L34,128.5L34,128L33,127.5L31.5,127.5L32,127L32.5,126L32.5,125.5L33,125L32,125L32.5,124L32,123.5L31.5,123.5L31.5,123L32,122.5L32.5,122.5L33,122.5L33.5,123L34.5,122.5L35.5,123L37.5,123.5L38.5,125L39,125L39.5,124L40,124L41.5,125L42.5,125.5L43,125.5L43,125L43,124L43.5,123.5L44.5,123.5L44.5,123L46,123L46.5,123L47,122L47.5,121.5L45,121L43,119.5L43.5,119L44,119L45,119L45,118.5L45.5,118.5L46.5,118L46.5,116.5L47,116L47.5,115.5L47.5,115L48,114.5L49,115L50,114.5L50.5,114.5L51.5,115L52,115L52,114.5L53,114.5L53,115L53.5,115.5L53,116.5L53,117L52.5,117.5L52,118L52.5,118L53.5,117.5L53.5,117L53.5,116L53.5,115.5L54,115L54.5,114.5L55.5,114.5L55.5,113.5L56,113.5L56,114L56.5,114.5L57.5,115.5L58,116L57,116.5L56,117Z","c":[43.7,140]},{"k":"HU","n":"Hungary","p":"M289.5,212L290.5,211.5L291,212.5L291.5,213L292,213.5L292.5,213.5L293.5,214L294,214.5L295,215L295.5,214.5L296,215L296.5,215.5L296.5,216L297,216.5L297,217L295.5,219L295,219.5L294,219.5L293.5,219.5L293,220L292.5,220.5L292,221L291.5,222L291,222.5L290.5,223.5L290.5,225.5L290,226L289.5,226.5L289.5,228.5L289,229.5L288.5,230.5L288.5,231L288,232.5L287.5,233.5L287.5,234L287.5,235L287,235.5L286.5,236.5L286,237L286,238.5L286,239L285.5,239.5L285.5,240.5L285,241L284.5,241.5L282.5,241.5L282,242.5L281.5,243.5L281,243.5L280,243L278,244L277.5,244.5L277,244L276.5,244L274.5,244L274,244.5L272.5,244.5L271.5,244.5L271,244.5L270.5,245.5L270,246L269.5,246.5L269,247L268.5,247L268,247.5L267,247.5L266.5,248L266,248L265.5,248.5L265,248.5L264,249L263.5,249L262.5,250.5L261.5,251L261,251L260.5,251L260,251L257.5,251.5L256,251.5L255,251L254,250.5L254,250L253,249.5L252,249.5L251,249L250.5,248L249.5,247.5L248,247L247.5,246L246.5,245L245.5,244L243.5,243.5L243,243L242,242L241.5,241.5L241.5,241L241.5,240.5L241,240.5L241,239.5L241,239L240.5,238.5L239,238.5L240,237L241,236.5L241.5,236.5L242,236.5L242,236L242,235.5L242,235L242,234.5L241.5,234.5L241.5,233.5L241.5,233L241.5,232L241.5,231.5L242,231L242.5,231L243,230.5L243,230L243.5,229.5L243,228.5L241,228L241.5,227.5L241.5,227L242,226.5L242.5,226.5L243,226.5L244,227.5L244.5,227L245,227L245.5,227L246.5,227L246.5,226L246,225.5L246,225L246,224.5L246.5,224.5L246.5,223.5L247,223L247,222.5L248,222.5L248,223L248.5,223L250,224L251.5,225L252.5,225.5L254,225L256,225L259,224.5L261,224L261.5,223L261,222.5L261,222L261.5,221.5L262.5,220.5L265.5,220L267,219L267,218.5L267.5,217.5L268,217.5L269,217.5L270,218L270.5,218.5L271,218L272.5,217L274,215.5L275,213L275,212.5L276.5,212L278.5,211.5L279.5,212L280,212L281.5,211.5L283,211L283.5,211L284,211L284.5,211.5L285,212.5L285.5,212.5L285.5,213L286,213L286.5,213L289.5,212Z"},{"k":"DE","n":"Germany","p":"M179.5,232.5L178,231.5L176.5,230.5L176,230.5L174,230.5L173.5,230L173,229.5L173,230L172.5,230L171.5,229L170.5,229L170,229.5L170,230.5L171,230.5L171,231L170.5,231L170,231.5L169,231L168,231L167,231.5L165.5,231.5L163.5,231.5L162.5,231L162,230L162,228.5L162.5,227L163,225.5L162.5,225L163,223.5L164,222L164.5,220.5L164.5,218.5L165,217.5L166,216.5L167.5,214.5L168,214L168,213L167.5,213L166.5,212.5L165,212L163.5,211.5L162.5,211.5L162,210.5L161.5,210.5L161,210.5L160,211L159,210.5L158.5,210.5L158.5,211L158.5,210.5L158,210L158,209.5L157,209.5L156.5,210L156,210L155,208.5L154.5,208L154.5,207.5L154.5,207L153.5,206.5L153,206L152.5,206L153,205.5L153,204L153.5,203.5L153.5,203L154,203L154,202L154,201.5L153.5,201.5L153,201L152,200.5L152,200L151.5,199L151,198.5L151,197.5L151,197L151.5,197L152,196L153.5,195L153.5,193.5L153.5,193L153,192.5L152,192.5L152,192L152,191.5L152.5,191L152,190.5L151.5,190L150.5,189L151,187L151,186.5L150.5,186L150,186L150,185.5L149.5,185L150,185L150.5,185L152,183.5L151.5,183.5L151.5,183L151.5,182.5L152.5,181L152.5,180.5L153,180L153,179.5L152.5,178.5L152,178L152,177.5L152,177L151,175.5L151,175L151.5,174.5L152,174.5L152.5,174L153,174L154,174.5L154.5,175L155,174.5L155.5,174.5L157.5,174L158,173.5L158,173L157.5,172.5L157.5,172L157.5,171.5L158,171.5L158.5,171L159.5,170L160,169.5L160,168.5L160,168L160,167.5L159.5,167L158.5,167L158,166.5L157.5,166L157.5,165.5L157.5,165L157.5,164.5L158,164.5L160,164.5L160.5,164.5L160.5,163L161,161.5L161.5,160.5L161.5,160L162,157.5L162,156L161.5,155.5L161,155L161,153.5L161.5,152.5L162,151L163,151L165.5,151L168.5,151L169.5,153L169,154L170,154.5L170,154L170.5,153.5L170.5,152.5L171,152L172,153.5L172,155L172.5,153L172.5,151.5L172.5,150L173,149L173,148.5L175.5,149L178,149L178.5,149.5L180.5,152.5L181.5,153L182.5,153L181,152.5L178.5,149L178,148.5L176.5,148.5L176,148L175.5,147.5L175.5,147L175.5,143.5L175,143L174.5,143L174,143L173.5,143L173.5,142.5L173.5,142L175,141.5L176,141L176,140L175.5,139L174.5,138L174,136.5L174,135L175.5,135.5L178,136L178.5,136.5L179,136.5L180,136L181,136L181.5,136L182,136.5L183,137L183.5,137.5L184,138L184,139.5L183.5,140.5L183,141L185,140.5L185,141L185.5,141.5L186.5,141.5L189.5,143L191.5,142L192,143.5L191.5,144.5L190,146L190.5,147L191,147L192.5,147L195,147.5L197,145.5L198,145L200,144.5L200.5,144L201.5,143L202,142L203.5,140.5L205,141L206,141L207,141L208,143L210.5,144.5L212.5,144.5L213.5,146L214,148L214.5,149L215,149.5L217,149.5L217,150L217.5,151L217.5,152L218.5,155.5L218.5,156.5L218.5,158L218,159L217,159.5L216.5,160L216.5,161L217.5,162L220,164L221,165.5L220.5,166.5L220.5,167.5L220.5,168L221,168.5L221.5,169L222,169.5L221.5,170L222,170.5L222.5,171L222,171.5L222,172.5L222,173.5L221.5,174.5L221.5,175L222,176L222.5,176.5L222.5,177L222.5,178.5L224,179L224.5,179.5L224.5,180L225,182L225,184L224.5,185L224,187L223.5,187.5L223,187.5L222.5,187.5L222,187L222,186.5L221.5,186L221.5,185.5L221,185L220,185L219.5,185L219,185.5L219.5,186L220,186.5L220,187L219,187.5L218,188L217,188L216.5,189L214.5,189.5L213.5,189.5L213.5,190L213,191L212.5,191L212,191L211.5,191.5L211,191.5L210.5,192.5L209,192.5L209,193.5L208.5,194L208,193.5L207,193.5L206.5,194L206,194L205.5,194L204.5,194.5L204,196L203.5,196.5L203,197L202.5,196L202,195.5L201.5,195.5L201.5,196L202,196.5L202.5,197.5L202.5,198L203,199L204,199.5L204.5,200L205,200.5L205,201.5L204.5,202L204.5,203L205,203.5L205,204L205.5,205L206.5,206.5L207,207L207.5,207.5L208,208L209,208L210,209L211,210L211.5,210.5L212.5,211.5L213,212L213.5,212.5L214.5,212.5L216,213.5L216.5,214.5L217,215.5L217,216L217,217.5L216.5,218L216,218.5L214.5,217.5L214,218L214,220L213.5,220.5L213,221L212,221.5L211.5,221.5L211,222L209.5,223L208.5,223.5L208,224.5L209,225.5L210,227L210,228L209.5,229L210,229.5L210.5,229.5L211,229.5L211,230L211,231L211,232.5L210.5,232.5L209.5,232L209,231.5L208.5,231.5L208.5,231L209,230.5L208.5,230.5L208,230L207,230L206.5,230.5L206,230.5L205.5,230L205,230L204,229.5L203.5,229.5L203.5,230.5L199,231.5L198,232L197,232.5L196.5,232.5L196,233L195.5,233.5L195,233.5L194.5,233.5L194,233.5L193,234L192.5,234L192.5,233.5L192,233L191.5,232.5L190.5,232.5L190,232L188,232L187.5,233.5L187,234.5L186.5,235L186,235.5L185.5,235.5L185.5,235L185.5,234.5L185,234L184.5,234L184.5,233.5L184,233L183.5,232.5L182.5,232L181.5,231.5L181.5,232L181,232.5L180,232ZM212.5,141.5L212.5,142.5L211.5,142L210.5,142L210,143.5L208.5,142.5L208,142L208,141.5L208,140L208,139.5L208.5,139L208.5,138L209.5,137.5L210,137.5L210,138L210.5,138.5L211.5,139L212,139.5L211.5,140.5L211.5,141ZM216.5,147L216.5,147L216.5,148L216,148L215.5,148L214.5,148L214,147L214,146.5L214,146L213.5,145.5L213.5,145L213.5,144.5L215,146ZM194,141.5L192.5,141.5L192,141L191.5,141L192,140.5L192,140L193.5,140.5L193.5,141.5ZM171,136.5L171,137L171,135L172,133L172.5,133L172,133.5L172,134L171.5,134.5L171.5,135L173.5,135.5L171.5,136ZM173,137.5L173,138L172,138L172,137.5L172.5,137L173,137Z","c":[185.6,186.5]},{"k":"FR","n":"France","p":"M145.5,290L145.5,290L143,289.5L142,288.5L139.5,288L138.5,286L137.5,286L137,286L136.5,285.5L136,285L136.5,284.5L135.5,285L135,285L134.5,285L134,285L133.5,285.5L133,285.5L132,285L130,284L129.5,284L128,283.5L127.5,283.5L127.5,282.5L127,282L126.5,282L125.5,282.5L125,283L124,283.5L118.5,286.5L117.5,288L116.5,290L96.5,290L96,289.5L94,288.5L93.5,288.5L93,288.5L93,289L92.5,290L90,290L89.5,290L89,290L88.5,289.5L86,289.5L85.5,289.5L85,288.5L84.5,288L84,287.5L83.5,287.5L82.5,287.5L82,287.5L81,287.5L79.5,285.5L79.5,285L78.5,285L77.5,285L75.5,283.5L74.5,283L74.5,282.5L74,282.5L73.5,283L73,283L73,282.5L72.5,282.5L73,282L73.5,281.5L73.5,281L74,280.5L73,280L72.5,279.5L72,279.5L71,279L70.5,278.5L70.5,278L70.5,277.5L72,277.5L73.5,276L76,270L78,263L79,262L80,262L79.5,260.5L79,261L78.5,261.5L78.5,262L80,255.5L80.5,253L81.5,250.5L82.5,252L83.5,253L84,254L84.5,257.5L85.5,258.5L85,257.5L84.5,257L84.5,253L84,252L83.5,251L81,248.5L81,248L81,247.5L82,247.5L82.5,248L82.5,247.5L82.5,247L82,245.5L82.5,242L82.5,241L82.5,240.5L82,240L81,240L80.5,239.5L77,237L76.5,234.5L75.5,232.5L75.5,232L75.5,231L76.5,229.5L76,228.5L75.5,228.5L75,228L75.5,227L76,226.5L76.5,226.5L77.5,227L78.5,227.5L79,228L77.5,226L74,226L73,226L72.5,225.5L72.5,224.5L73,224L73.5,223.5L73.5,223L72.5,222.5L71.5,222.5L70.5,222.5L70.5,222L71.5,221.5L71,221L70,221L69.5,221L68.5,220.5L68,219.5L67,219.5L66.5,219L66,218.5L65.5,218.5L65,218L61.5,216.5L60,216L59,216L58,216L57.5,215L57.5,213.5L55.5,212.5L56,212L57,212L58.5,211.5L59,211.5L58,210.5L57.5,210L57,210L57,209.5L57.5,209.5L58.5,209.5L60,209.5L59.5,209L59,209L59,208.5L57.5,208.5L57,208.5L56,208L56,207.5L56,207L56.5,206L58.5,205L62.5,205L64,205.5L65.5,205.5L67,205L68,204.5L70,204.5L71.5,205.5L73,208L74,209L76,208L79.5,208.5L80,209.5L80,209L81,208.5L81.5,208.5L81.5,209.5L85,209.5L85.5,209.5L84.5,209L84,207.5L84.5,202L84,200.5L83.5,198L83,196.5L83,196L83.5,195.5L84.5,196L85.5,196L87.5,196L88.5,196.5L88.5,197.5L88.5,199.5L89,200.5L90.5,200.5L92,201L94,201.5L97,203L98.5,202.5L99.5,202L102,201.5L102.5,201L101,201L100,200.5L100,199.5L100,199L100.5,198L104.5,196.5L107.5,196L110,195L111.5,194L112.5,193L113,192.5L113.5,192L113,191.5L114,186L114.5,185L115,184L116,183.5L117,183L121.5,182.5L122.5,182.5L122.5,183.5L123,184L122.5,184.5L122.5,185L123,186L124,187L124.5,187.5L125,187L126,187L126.5,186.5L127,187L127.5,187.5L127.5,188.5L127.5,189.5L128,190.5L129.5,190.5L130.5,191.5L131,193.5L131.5,193L132,193L132.5,193L133,193L134,193.5L135,194.5L135,195L134.5,195.5L134.5,196L135,196.5L135,197L134.5,197.5L134.5,198L136.5,198.5L138,198.5L139,198L139,197.5L139.5,197L140,196.5L140.5,196.5L140,198.5L140.5,199L140.5,200L140.5,201L141,201L141.5,201L142,201.5L142.5,202L143,202.5L144,202.5L144,203L144.5,203.5L145,204.5L145.5,205L146,205L146.5,204.5L147.5,204.5L148,204.5L148.5,205L149,205.5L149.5,206L150,206L150.5,206L151,205.5L151.5,205.5L152,205.5L152.5,206L153,206L153.5,206.5L154.5,207.5L154.5,208L155,208.5L156,210L156.5,210L157,209.5L158,209.5L158,210L158.5,210.5L158.5,211L158.5,210.5L159,210.5L160,211L161,210.5L161.5,210.5L162,210.5L162.5,211.5L163.5,211.5L165,212L166.5,212.5L167.5,213L168,213L168,214L167.5,214.5L166,216.5L165,217.5L164.5,218.5L164.5,220.5L164,222L163,223.5L162.5,225L163,225.5L162.5,227L162,228.5L162,230L162.5,231L161.5,231.5L161.5,232L161,233L160,233L159.5,233L159,233L158.5,232.5L158.5,232L157.5,232L157,232.5L156.5,233.5L156.5,234L157,234.5L156.5,235L155.5,236.5L154,238L153.5,238.5L152,239.5L151.5,240.5L151.5,241.5L150.5,242.5L149,243.5L149,244L148.5,244.5L148,245.5L148,246L148.5,246.5L148.5,247L148.5,248L147.5,248.5L147,248.5L147,249.5L147.5,249.5L148,249.5L149,249L150,248L149.5,247.5L149.5,247L150.5,246.5L151.5,246L153,246L154.5,246.5L154.5,247.5L155,248L154.5,249.5L154.5,250L155,250.5L155.5,251L156,251.5L156.5,252.5L156.5,253L156,253.5L154.5,254.5L154.5,255.5L155,256L156,257.5L156,258.5L157,259.5L157.5,260L157,260.5L156.5,262L156,262L154.5,263L154,263L153,263L152.5,263.5L152.5,264L153,264.5L153,265.5L153.5,266L154,266.5L154.5,267L155,267L155.5,267.5L156,269L155.5,269.5L155,270L154.5,271L154,271.5L154.5,272.5L154.5,273L154.5,274L155,274.5L157,275.5L158.5,276.5L159,277L161,276.5L161.5,276.5L161.5,277L162,277.5L161.5,278L161,279L160,279.5L160,280.5L160,281.5L159.5,282L159.5,281.5L159,281.5L159,282L157.5,282.5L157,283L153.5,285.5L152,286.5L152,287L151.5,288L150.5,289L150,289L148,289.5L147,290L145.5,290ZM81.5,245.5L81,247L80.5,245.5L80,244.5L80,243.5L80.5,244.5Z","c":[116.3,238.3]},{"k":"AX","n":"\u00c5land","p":"M249.5,59L249.5,59L249.5,58.5L250,58.5L250.5,59.5L251,59.5L251,60.5L250.5,60.5L250,61.5L250,62L248.5,62.5L248,62.5L247.5,60.5L247.5,60L248,60L248,61L248.5,60.5L248.5,60L248.5,59.5L248,59L248,58.5L248.5,58L249,59ZM247.5,61L247.5,61.5L247,61.5L247,62L246.5,62L246.5,61.5L246.5,60.5L247,60.5ZM254,62.5L254,62.5L253.5,63L253,62.5L252.5,62.5L252.5,62L253,62L253.5,62Z"},{"k":"FI","n":"Finland","p":"M302.5,0L302,0.5L301,1.5L301,2L301.5,2.5L304.5,4L306,5L308.5,6L310,6.5L310.5,7.5L311.5,8L312,8.5L313,9.5L313,10L313,11.5L313,13L313,14.5L313,16L312,18.5L310.5,21.5L310,22.5L309.5,24L308.5,27L308,28L307.5,30.5L307,31.5L306.5,32L305.5,34.5L304.5,36.5L303,38.5L303,39L302.5,40L302,40.5L301.5,41L300.5,43.5L299,46.5L298.5,46.5L298.5,47.5L297.5,47.5L297,48L295.5,47.5L295,47.5L294.5,48L294,49L292.5,49.5L291.5,49.5L291.5,50L291,49.5L291,48.5L291,47.5L290.5,48.5L290.5,49.5L290.5,50L289,50.5L288,50L287.5,50L288,51L288.5,51.5L288.5,52L287.5,52L287,52.5L287,53L286.5,53L286,52.5L285.5,53L285,53.5L283.5,54L283,55L282,55.5L281,56L279.5,56.5L279.5,57.5L279,58L278.5,58L276.5,59L274.5,60L273.5,60L272.5,60L272,61L271,62L270,62.5L270,62L270.5,61L271,60.5L271,59.5L270.5,59.5L270,59.5L269.5,59L268.5,57.5L268,57.5L268,58L268,59.5L268,60L267.5,60.5L266,60.5L266,60L266,59.5L266,59L265.5,59L265.5,58L266,58L266.5,58L266.5,57.5L266,57.5L266,57L266,56L266,55.5L265.5,56L264,56L261.5,55L261,55L260.5,54L260,54L259.5,55L259,54.5L258,54L258,53.5L258,53L257.5,52L257.5,51L257,49.5L257,48L257,47L257,46.5L257,45L257,43.5L257,43L256.5,42.5L257,42.5L257,42L256.5,41.5L257,41.5L257,41L256.5,40L256.5,39.5L256,38L255,37L254,36L254,34.5L254,33L254,32L254,31.5L252.5,30.5L252.5,29L252,28L252,27L252,26.5L252,25.5L253.5,23L253,22L254.5,22L253.5,21L253.5,20.5L253.5,20L255,19L255.5,19.5L256.5,18.5L257.5,17.5L257.5,17L257.5,16.5L257,16L257,15.5L257.5,16L257.5,15.5L257,15L257.5,15L258.5,14L258,13L259.5,12L260.5,10L261,9.5L261.5,9L263,7L263.5,6.5L263.5,5.5L264.5,3.5L264.5,3L265,1.5L266,0L302.5,0ZM262.5,57L262,57L261,56.5L261,56L261,55.5L261.5,55.5L262,56L261.5,56.5L262,57ZM251.5,19.5L251.5,20L251.5,19.5L252,19L252.5,19.5L252.5,20L252,20.5L251.5,20.5L251,20L250.5,19L251.5,19.5ZM263.5,56.5L264.5,56.5L265,57L264.5,57.5L264.5,58L265,58.5L265,59L264.5,59L264,58.5L264,58L263.5,58L263,57.5L263,57L263,56.5ZM258.5,55L258.5,55.5L258,55.5L257.5,56L257,55.5L256.5,54.5L256.5,54L257,54L257.5,54.5ZM261.5,59.5L261,60.5L261,60L261,59.5L261,59L262,59ZM260.5,60.5L260,60.5L259.5,60.5L259.5,60L260,59.5L260.5,59.5L260.5,60Z","c":[270.2,29]},{"k":"EE","n":"Estonia","p":"M305.5,86L305.5,86L304.5,86L303.5,86L302.5,85.5L302,86L300,87.5L299.5,87L298,86.5L297.5,86L296,85L295.5,84.5L295.5,84L294,84L293.5,83.5L293,83.5L292,83.5L290.5,82.5L290,82.5L290,83L289.5,83.5L289,83L288.5,82.5L287.5,83.5L287,84L286.5,84L284.5,85.5L284,86L284,85.5L284,83L284,81L284,80.5L284,79.5L283,79.5L282.5,79.5L282.5,80.5L282,81L281.5,81.5L280.5,81L278.5,80.5L278,79.5L278,79L277,78L276.5,77L276.5,76.5L277,75.5L277,75L276,75.5L276,75L275,74L275.5,73L275.5,72.5L275,72.5L275,72L275,71L275,70L275.5,69.5L276.5,68.5L278.5,68L278,67L279,67L280,65.5L281.5,65.5L283,64L287,63.5L287.5,62.5L287,62L287,61.5L287.5,61.5L289,61.5L293.5,61.5L294.5,61L296,62L297,62L299.5,61.5L303,61L303.5,60L304,60L305,60.5L305,61L304.5,61.5L304.5,62L304,62.5L303.5,62.5L303.5,64L303.5,65.5L303,67.5L302.5,68.5L302,69.5L302.5,70.5L304,74.5L304,75.5L304,76L304.5,77L305,78L306,79L306.5,80L307,80.5L307.5,80.5L307.5,81.5L306,82.5L306,83L305.5,84L305.5,85.5ZM270.5,78.5L271,79L271.5,78.5L272.5,78.5L275,79.5L275.5,80L274,80.5L274,81L273.5,81.5L273,82.5L272,83.5L270.5,84L269.5,84L269,85L269,86.5L268.5,87.5L268,88L267.5,88.5L267.5,88L267.5,87.5L268.5,86L268.5,85L268,85L267.5,84.5L266,84L266,83.5L266.5,83.5L266.5,83L266.5,82.5L265.5,81L266,81L266.5,81L267,81L267.5,80.5L268,80.5L268.5,79.5L269.5,79L270,78.5ZM272,75.5L271.5,76.5L271,76L270.5,77.5L269.5,78L269,77.5L269,77L268.5,75.5L267.5,75.5L266.5,75.5L266,75L268.5,74L268.5,73.5L269,72.5L269.5,72.5L270,72.5L270,73.5L271.5,73.5L272,74.5L272.5,75.5ZM275.5,78.5L275,79L273.5,78L273.5,77.5L274,77L275,77.5L275.5,78.5Z"},{"k":"FO","n":"Faeroe Is.","p":"M80,32L80,32.5L79.5,31.5L79,31L79,30.5L79.5,30.5L80,31L80.5,31.5ZM78.5,36.5L78.5,37L78.5,36.5L78,35L77.5,34L78,33.5L78,34L78.5,34.5L79,35L78.5,35.5L79,36ZM78,27L78.5,27.5L78.5,28L78,28L77.5,28L77,28L76.5,27.5L76.5,26.5L77,26.5L77.5,26.5ZM81.5,26.5L81,28L80.5,28L80.5,27.5L80,27.5L80,28L80,29.5L80,30L79.5,29.5L79,27.5L78.5,25L80,25L80.5,25.5ZM83,26.5L82.5,27.5L82,27L82,26.5L82,26L82.5,25L82.5,26Z"},{"k":"DK","n":"Denmark","p":"M203,123.5L203,124.5L203,125L202.5,125.5L202,125.5L201,126L200.5,126.5L200.5,127.5L201,128L202,128.5L202,130L201.5,130.5L199.5,131.5L199.5,133L199.5,134L199.5,135L199.5,136L198,137L197,135L197,134L197,133.5L196.5,132.5L196.5,131.5L195,131L194.5,131L194,131.5L193.5,131L192.5,129.5L193,128L192.5,127L192.5,126.5L192.5,126L192,125.5L191.5,125.5L191,124.5L191.5,124L193,124.5L193.5,124L194.5,122.5L194.5,122L195,121.5L196,121L196.5,122L196.5,123L196.5,124L197,124.5L197.5,124.5L197.5,123.5L198,123L198,122L198,121.5L197.5,121L199,120L200,119L201,119L202,119L202.5,119.5L203,119.5L203,120L202.5,121.5ZM182,136L182,136L181.5,136L181,136L180,136L179,136.5L178.5,136.5L178,136L175.5,135.5L175.5,135L174,135L174,134L173.5,133.5L173,132L174,132L174,129.5L173.5,128.5L171.5,127L170,126L170.5,122L170.5,121L170,119L170.5,116.5L170.5,112.5L171,112.5L171.5,112.5L173,113L173.5,113.5L174,114L174.5,114L174.5,113.5L175,112.5L176,111L176.5,110.5L177,110.5L177.5,111L178,111.5L178,110L178.5,107.5L177.5,107L176.5,107.5L176,109L175,111L174,111.5L173,112L172,111.5L171.5,110.5L171.5,110L171.5,109.5L172.5,107.5L174,106L175.5,106L176.5,105.5L177,105.5L179,105.5L180,105.5L181,104.5L182.5,101.5L183.5,100L186,99.5L187.5,98L188,98L187.5,99L187,99.5L187,100L188,101.5L187.5,102.5L187.5,104.5L187,105.5L186.5,107.5L186,107.5L186,110.5L186,112.5L186.5,113.5L187.5,114L190,114L190.5,114.5L190.5,115L190.5,116L190,117L189.5,117.5L188.5,118L188,118L187,117L186.5,117.5L186.5,118L185.5,120.5L185.5,122.5L185,122.5L184.5,122.5L184,122.5L183,123L183.5,123.5L184,124.5L183,124.5L182.5,125.5L182.5,126L181.5,126.5L181,127.5L181,128.5L181,129.5L181.5,130.5L181.5,131.5L180,132.5L180,133.5L180.5,133.5L181.5,133.5L181.5,134L182,134.5L181.5,135ZM188.5,126L189,126.5L189.5,128L190,129.5L190,130.5L190,131.5L190,132L188.5,133L187.5,133.5L186,133L184,132L183.5,131.5L183.5,131L183,129.5L183,127L184,127L186,126L186.5,126L187,126.5L187.5,126.5L188.5,126ZM194,135.5L195.5,136L196.5,136L197,136.5L197.5,137L197.5,138L196.5,138.5L196,138.5L195,138.5L192,137L192,135.5L192,134.5L193.5,134.5ZM189.5,137L189,137.5L188.5,136L189,135L189.5,134.5L190.5,133L191,132L191,133L189.5,136.5ZM203,134L203,134.5L201.5,134L200.5,135L200,135L200,134.5L200.5,134L201,133.5L201,133L201.5,133L202,133L202.5,133.5L203,133.5ZM204,125.5L203,126.5L202.5,125.5L203,125L203,124.5L203.5,124.5L203.5,125ZM187.5,136L187,136L186.5,136L185.5,134.5L186,134.5L186.5,135L187,135.5L188,136ZM184.5,135.5L183.5,135.5L183,135.5L182.5,135L182,133L182.5,133L184,134L184.5,135ZM188.5,123.5L188.5,124L188,123.5L188,123L188,122L187.5,121.5L188,121L188.5,122L189,122.5L188.5,123ZM191.5,104L191,104.5L190,104L190.5,103.5L191.5,103L192.5,103.5L191.5,104ZM222.5,132.5L222,132.5L220.5,132.5L219,131.5L219.5,129.5L219.5,129L222.5,130.5L222.5,131.5Z","c":[178.1,120.8]},{"k":"CZ","n":"Czechia","p":"M259,201.5L259,201.5L258.5,202L258,202L257.5,202L257,202.5L256.5,203L256,203.5L255.5,204.5L254,205.5L253.5,206.5L253.5,207.5L253.5,208.5L252.5,209L252,209.5L251.5,210L251,210.5L250,211.5L248.5,211.5L247,211.5L246,211.5L245.5,212L245,212.5L244.5,214L244.5,215L244,215L243.5,214L243,214L242.5,213.5L242,213.5L241,213L240.5,213L240,213L239.5,213.5L239,214L238,214L236.5,214L234.5,212.5L234,212.5L233.5,212.5L232.5,212.5L230.5,211.5L230,211.5L229.5,211.5L229,212L228.5,212L228.5,211.5L227.5,211.5L227,211.5L227,213.5L226.5,214.5L226,214.5L225.5,215L225,216L225,217L223.5,216.5L223,216.5L222.5,216.5L222,217.5L220.5,217.5L219,217L218.5,216L218,215.5L217.5,215L217,215L216.5,214.5L216,213.5L214.5,212.5L213.5,212.5L213,212L212.5,211.5L212.5,211L211.5,210.5L211,210L210,209L209,208L208,208L207.5,207.5L207,207L206.5,206.5L205.5,205L205,204L205,203.5L204.5,203L204.5,202L205,201.5L205,201L205,200.5L204.5,200L204,199.5L203,199L202.5,198L202.5,197.5L202.5,197L202,196.5L201.5,196L201.5,195.5L202,195.5L202.5,196L203,197L203.5,196.5L204,196L204.5,194.5L205.5,194L206,194L206.5,194L207,193.5L208,193.5L208.5,194L209,193.5L209,193L209,192.5L210.5,192.5L211,191.5L211.5,191.5L212,191L212.5,191L213,191L213.5,190L213.5,189.5L214.5,189.5L216.5,189L217,188L218,188L219,187.5L220,187L220,186.5L219.5,186L219,185.5L219.5,185L220,185L221,185L221.5,185.5L221.5,186L222,186.5L222,187L222.5,187.5L223,187.5L223.5,187.5L224,187L224.5,187L225,186.5L225.5,186L225,185L226.5,185L227.5,185.5L227.5,186.5L228,187L228.5,187.5L229.5,187.5L231,188L231.5,188L232.5,188.5L233,189L233.5,189.5L234,189.5L234.5,189.5L236,189L237,189L237.5,189.5L237.5,190L237,190.5L237,191L236.5,191L236,191.5L236,192L236.5,192.5L237,192.5L237,193L238.5,194L239.5,195.5L240,196L240.5,195.5L241,195L241.5,194.5L242,194L242.5,193.5L242,192.5L241.5,191.5L242.5,191.5L244,191.5L246,193L246.5,193L247.5,193L248,192.5L248.5,192.5L249,193L248.5,193.5L248,194.5L248.5,195L249,195.5L249.5,196L250,196.5L250.5,196.5L251.5,196L251.5,195.5L252,195.5L252.5,196L253,196L254,196.5L254,197L254.5,196.5L256,196.5L256.5,197.5L256.5,198L257,198.5L259,200L259,201Z","c":[229.8,200.6]},{"k":"HR","n":"Croatia","p":"M217,258L217.5,258.5L220,259L220.5,258.5L221,258.5L221,258L222,258.5L222.5,258L223.5,258L224.5,258L225,257.5L225.5,256.5L226,256L226,255.5L226.5,255.5L226.5,256L227,256.5L228,257.5L228.5,258L229,258L229.5,257.5L230,257.5L231.5,258L232.5,258L233.5,257.5L233.5,257L233,256.5L233,256L233.5,255.5L233.5,255L232.5,254.5L232.5,254L234,253L235.5,252.5L236,252L236,251.5L236,250.5L236,249.5L235,249L235,248.5L235,248L235.5,248L236,247.5L237,247L237.5,247L238,246.5L238.5,246L239,245L239.5,245L240.5,245L241,245L240.5,243.5L241,243L241.5,243L242.5,243L243,243L243.5,243.5L245.5,244L246.5,245L247.5,246L248,247L249.5,247.5L250.5,248L251,249L252,249.5L253,249.5L254,250.5L255,251L256,251.5L257.5,251.5L260,251L260.5,251L261,251L261.5,251L262.5,250.5L262.5,250L263.5,249L264,249L265,248.5L265.5,248.5L265.5,249L265,249.5L266,250.5L266.5,252.5L266.5,253L267.5,253.5L268,253.5L267.5,254.5L267.5,255L268.5,256L270,256.5L270.5,256.5L271,257L271.5,257.5L270.5,258L269.5,258L269,257.5L269,258.5L268.5,258.5L269,260.5L269,261.5L268.5,261.5L268,261.5L268.5,262L267.5,262L266.5,262L266,262L266,261.5L266,261L265.5,260.5L265,260L263,260L262.5,259.5L262,259.5L261,259.5L260.5,259.5L260,260L258.5,259.5L258,260L257.5,260.5L257,260.5L255.5,259.5L254.5,260.5L254,260.5L253.5,260.5L252,260L251.5,260L251,260L250.5,260L248.5,259L247,260L245,260L244,261L243.5,262.5L243,263L242,263L241.5,262L240,261L239.5,260.5L239,260.5L238,261L238,263.5L238,265.5L238,266.5L239.5,267.5L241,269.5L241.5,269.5L242,270L242.5,272L243,273.5L244,274.5L244.5,275.5L245.5,276L247,277L248,278.5L248.5,279L250,280.5L252,282L254,282.5L254,283L254,284L254.5,284.5L255.5,286L258,287.5L258.5,288.5L258.5,289L258,289L257.5,289L255,287L253,286L250.5,284L247.5,283L245.5,282.5L244.5,282.5L243,283L242,283L241.5,283L241,282.5L241,282L241,281L240,280L238,279.5L236.5,278L233.5,275L232.5,274L233,273.5L233.5,273.5L234,273.5L235,273L236,273.5L235,272.5L234,272L231,269.5L230,268L230,266.5L230,264.5L229.5,263L227,261.5L226.5,260.5L224.5,260L224,260L223.5,260.5L223.5,262.5L222.5,264.5L222,265.5L221,267L220.5,267L220,267L219,265L218,263.5L217.5,262.5L217.5,262L216.5,258.5ZM249,290L249,290L248.5,289.5L250.5,289.5L252,289L253,289.5L254,289.5L254,290L253,290L252,290L251.5,290L249,290ZM253.5,287L253,287.5L249,287.5L247.5,287.5L246,287L245.5,286.5L247,286.5L248.5,286.5L249,287L252.5,287ZM249.5,285.5L248,285.5L246.5,285.5L246,285L246,284.5L247.5,284L250,284.5L250.5,285ZM234,276.5L234,276.5L233,276L232.5,275.5L232,275ZM229,264.5L228,265L227.5,264.5L227,264L226,264L225.5,263.5L225.5,263L226,262.5L226.5,261.5L227,262L228,263L228.5,263.5ZM229.5,267.5L229.5,268L229,267.5L228,267.5L228,267L228,266.5L228,266L228.5,266.5ZM233,272.5L233,273L232.5,272.5L231.5,272L231,271.5L230.5,271L230,270L229,268.5L228.5,268L229,269L230,269.5L231.5,270L232.5,271.5L233.5,272.5ZM233.5,278L233.5,278.5L233,278.5L230.5,275.5L230,275L231,276ZM235,277.5L236,278.5L235.5,278L234.5,277.5L234,277ZM226.5,269L226,269.5L225.5,269L225,267.5L224.5,266L224.5,265L224.5,264.5L224.5,264L224,262.5L224.5,262.5L224.5,262L225,263.5L225,264L226,265L225.5,266L226,268.5ZM256.5,290L254.5,289L252.5,288.5L253,288.5L254,288.5L258.5,290L256.5,290ZM259,290L258.5,289.5L259.5,289.5L260,289.5L260.5,290L259,290Z"},{"k":"BG","n":"Bulgaria","p":"M306,290L306.5,289L306.5,288.5L306.5,288L306,287.5L305.5,286.5L305.5,285.5L305.5,285L305,284.5L305,284L305.5,283.5L306,283L307.5,283L308,281.5L308.5,281L309,280L309,279.5L309,279L309,278.5L308,278L307.5,277L307,276.5L306,276L304.5,275.5L304,275L303.5,274L303,273L302.5,272.5L302.5,272L302,271.5L302,270.5L302,269L302,268.5L302.5,268.5L303.5,267.5L303.5,266.5L303.5,266L304,265.5L304,265L305,265.5L306.5,266L307.5,266.5L307.5,267.5L306.5,268.5L306.5,269.5L307,270L310,269L313,268.5L317,269L319.5,268.5L321.5,268L325,268L328.5,268L330,267.5L330,290Z"},{"k":"BA","n":"Bosnia and Herz.","p":"M260.5,290L260,289.5L259.5,289.5L258.5,289.5L258,289L258.5,289L258.5,288.5L258.5,288L258,287.5L255.5,286L254.5,284.5L254,284L254,283L254,282.5L252,282L250,280.5L248.5,279L248,278.5L247,277L245.5,276L244.5,275.5L244,274.5L243,273.5L242.5,272L242,270L241.5,269.5L241,269.5L239.5,267.5L238,266.5L238,265.5L238,263.5L238,261L239,260.5L239.5,260.5L240,261L241.5,262L242,263L243,263L243.5,262.5L244,261L245,260L247,260L248.5,259L250.5,260L251,260L251.5,260L252,260L253.5,260.5L254,260.5L254.5,260.5L255.5,259.5L257,260.5L257.5,260.5L258,260L258.5,259.5L260,260L260.5,259.5L261,259.5L262,259.5L262.5,259.5L263,260L265,260L265.5,260.5L266,261.5L266,262L266.5,262L267.5,262L268.5,262L269.5,261.5L270.5,261L271,261.5L271.5,261.5L271.5,262L271.5,263L271.5,264L271,265.5L270.5,266.5L270,267L270,268.5L270.5,269.5L271.5,269.5L272.5,270L273.5,271L275,272.5L275,273L274,273.5L273,273.5L272.5,273.5L272,273.5L272.5,274L273.5,275L275,277.5L275,278.5L275,279L274.5,279L274,278.5L273.5,278.5L273,278.5L272.5,279.5L272,279.5L271.5,279.5L271.5,280L271,279.5L270,279.5L270,280.5L270.5,281L271,282L271,283L270.5,283L270,282.5L269.5,282.5L268.5,283.5L268,284.5L267.5,285.5L267.5,287L266.5,287L266,287.5L266,288L266.5,289.5L266.5,290L260.5,290Z"},{"k":"BE","n":"Belgium","p":"M136.5,179.5L137,180L138,180L138,179L138.5,178.5L139,178.5L139,179L139.5,179.5L140,179.5L141,178.5L141.5,178.5L141.5,179.5L142.5,179.5L143,179.5L143.5,179L143.5,180.5L144.5,181.5L145.5,182L146.5,181.5L147,181.5L147,182L147.5,182L148,183L149,183.5L149.5,183.5L149.5,184.5L149,185.5L148.5,186L149,186L148.5,186.5L148,187.5L148,188.5L148.5,188.5L149,188.5L150,189L150.5,189L151.5,190L152,190.5L152.5,191L152,191.5L152,192.5L153,192.5L153.5,193.5L153.5,195L152,196L151.5,197L151,197L150.5,196.5L150,196.5L149,197.5L148.5,198.5L148.5,199L148,199.5L148,200.5L147.5,201L148,202L148.5,202L149,203.5L148.5,204L148,204.5L147.5,204.5L146.5,204.5L146,205L145.5,205L145,204.5L144.5,203.5L144,203L144,202.5L143,202.5L142.5,202L142,201.5L141.5,201L141,201L140.5,201L140.5,200L140.5,199L140,198.5L140.5,196.5L140.5,196L140,196.5L139.5,197L139,197.5L139,198L138,198.5L136.5,198.5L134.5,198L134.5,197.5L135,197L135,196.5L134.5,196L134.5,195.5L135,195L135,194.5L134,193.5L133,193L132.5,193L132,193L131.5,193L131,193.5L131,193L130.5,191.5L130.5,191L129.5,190.5L128,190.5L128,190L127.5,189.5L127.5,188.5L127.5,187.5L127,187L126.5,186.5L126,187L125,187L124.5,187.5L124,187L123,186L122.5,185L122.5,184.5L123,184L122.5,183.5L122.5,182.5L122.5,182L126,180L128.5,179.5L129.5,179L129.5,180L130,180.5L130,181L130.5,181L130.5,180.5L131,180.5L132,180.5L132.5,181L133,181.5L134,181.5L135,181.5L136,180.5L136.5,180Z","c":[138.9,190.1]},{"k":"BY","n":"Belarus","p":"M330,160.5L329.5,161L328.5,161L328,161.5L327.5,162.5L327,162.5L327,161.5L326,161L325,161.5L324,161.5L324,162L323.5,161.5L322,160L321.5,160L320.5,160.5L319,160.5L317.5,160.5L316.5,160.5L316,160.5L315,160.5L312,160.5L311,160.5L309,161L306.5,161L305,161.5L304.5,162L303.5,162.5L302,163L301.5,163L300.5,163L299.5,163.5L299.5,164L299.5,165L298.5,166.5L297.5,167.5L297,168L296.5,167.5L295.5,167.5L295,167.5L294.5,167.5L294.5,168L294.5,169L294,168L293.5,167L294,166L294,165.5L293.5,164.5L294,163.5L293.5,162.5L293.5,162L293,161.5L292,161.5L292,161L290.5,160.5L289.5,160.5L289.5,160L289.5,159.5L290,158L290.5,156.5L291,156L293.5,154L294,153.5L294,152.5L294,152L293.5,151L293,149.5L292.5,148.5L291.5,146.5L289.5,142.5L287.5,138L288.5,138.5L289.5,138L290.5,137.5L291,137.5L291.5,137.5L292.5,137L293,137L293.5,137.5L294,137.5L295,137L296,136L297.5,136L297.5,135.5L297.5,134L297.5,133.5L299,133.5L299.5,133L300,132L300.5,131.5L301,131.5L301.5,130.5L302,131L302.5,131.5L302.5,132L303,132.5L303.5,132L304,132L304.5,131.5L304,131L304,130.5L303.5,130L303,130L302.5,130L302,130L302,129.5L302.5,128L302.5,127L303,126.5L302.5,125.5L302.5,124.5L302.5,123L303,122L303.5,121.5L304.5,121L305,120.5L305,119.5L305,119L305,118.5L305.5,118.5L307.5,118L308,117L308,116.5L308.5,116L308.5,115.5L307.5,115.5L306.5,115.5L306,115.5L306,115L306,114L306,112.5L306,111.5L306,111L307,110.5L307.5,110L308,108.5L309,108L310.5,108L311.5,108L312,108L312.5,107.5L313,106L313,105.5L314,103.5L315,102.5L315.5,102.5L315.5,102L317,103L317.5,102.5L319,102L319.5,102.5L320,103L320.5,103.5L321,103.5L322,102.5L322.5,102L324.5,102.5L325,102.5L325.5,103L325.5,104.5L326,105L326.5,105.5L327.5,104.5L328,104L328.5,104L328.5,103.5L329,103L329.5,102.5L330,102.5L330,160.5Z"},{"k":"AT","n":"Austria","p":"M179.5,235.5L180.5,234L180.5,233L180,232.5L179.5,232.5L180,232L181,232.5L181.5,232L181.5,231.5L182.5,232L183.5,232.5L184,233L184.5,233.5L184.5,234L185,234L185.5,234.5L185.5,235.5L186,235.5L186.5,235L187,234.5L187.5,233.5L188,232L190,232L190.5,232.5L191.5,232.5L192,233L192.5,233.5L192.5,234L193,234L194,233.5L194.5,233.5L195,233.5L195.5,233.5L196,233L196.5,232.5L197,232.5L198,232L199,231.5L203.5,230.5L203.5,229.5L204,229.5L205,230L205.5,230L206,230.5L206.5,230.5L207,230L208,230L208.5,230.5L209,230.5L208.5,231.5L209,231.5L209.5,232L210.5,232.5L211,232.5L211,232L211,231L211,230L211,229.5L210.5,229.5L210,229.5L209.5,229L210,228L210,227L209,225.5L208,224.5L208,224L208.5,223.5L209.5,223L211,222L211.5,221.5L212,221.5L213,221L213.5,220.5L214,220L214,218L214.5,217.5L216,218.5L216,218L216.5,218L217,217.5L217,217L217,216L217,215.5L217,215L217.5,215L218,215.5L218.5,216L219,217L220.5,217.5L222,217.5L222.5,216.5L223,216.5L223.5,216.5L225,217L225,216L225.5,215L226,214.5L226.5,214.5L227,213.5L227,211.5L227.5,211.5L228.5,211.5L228.5,212L229,212L229.5,211.5L230,211.5L230.5,211.5L232.5,212.5L233.5,212.5L234,212.5L234.5,212.5L236.5,214L238,214L239,214L239.5,213.5L240,213L240.5,213L241,213L242,213.5L242.5,213.5L243,214L243.5,214L244,215L244.5,215.5L244.5,216L244,216.5L244,217.5L244,218L245,220.5L246,222L246.5,222.5L247,223L246.5,223.5L246.5,224.5L246,224.5L246,225.5L246.5,226L246.5,227L245.5,227L245,227L244.5,227L244,227.5L243,226.5L242.5,226.5L242,226.5L241.5,227.5L241,228L243,228.5L243.5,229.5L243,230.5L242.5,231L242,231L241.5,231.5L241.5,232L241.5,233.5L241.5,234.5L242,234.5L242,235.5L242,236.5L241.5,236.5L241,236.5L240,237L239,238.5L238.5,239L238,239.5L238,241L236,241L235,241L234,242L233,242L231,242L229.5,242.5L229,243L228.5,243L228,243.5L227.5,244L227,244.5L226.5,245L226,245.5L225.5,245.5L225.5,246L225,245.5L224.5,245.5L224,245.5L223,245.5L221,245.5L220.5,245L219.5,245L219,244.5L218,244.5L217.5,244.5L215.5,244.5L214.5,244.5L212.5,244L209.5,243.5L208.5,243.5L207.5,243.5L206.5,243L205.5,243L205,242L204.5,241L203.5,240L203,239L203.5,238.5L203.5,238L201.5,238.5L200,239L199,239L198.5,239L197.5,239L197,239.5L195,239.5L194,240L193.5,241L193,242L192.5,242L191.5,242L191,242L190,241L189,241L188.5,241L188,241L188,240.5L187.5,239.5L187,239.5L185.5,241L185,241L184,240.5L183,240L182.5,239.5L182.5,239L181.5,238.5L180.5,238.5L180,238.5L180.5,238L180.5,237.5L180,237L180,236.5L180,236Z","c":[223.9,230]}],"de":[{"k":"SN","n":"Sachsen","p":"M220.5,185L220,185.5L220,185L219.5,185L219,185.5L219,186L219.5,186.5L220,186.5L220,187L219.5,187L219,187.5L218.5,187.5L217.5,188L217,188L216.5,188.5L216,188.5L216,189.5L215.5,189.5L215,189.5L214.5,189.5L214,189.5L213.5,189.5L213,190L213.5,190.5L213,190.5L213,191L212.5,191L212,191L211.5,191.5L211,191.5L210.5,192.5L210,192.5L209.5,192.5L209,192.5L209,193.5L208.5,194L207.5,193.5L207,193.5L206.5,194L206,194L205.5,194L205,194.5L204.5,194.5L204.5,195L204,195.5L203.5,196.5L203.5,197.5L203,197L203,196.5L202.5,196.5L202.5,196L203,196L202.5,196L202,196L202,195.5L201.5,195.5L201.5,195L201,195L200.5,195L200.5,194.5L200.5,194L200,194L200,193.5L200,193L200,192.5L200.5,192.5L200.5,192.5L201,192.5L201.5,192L202,192L202,191.5L202,191L202.5,191L203,191L203.5,190.5L203,190.5L203,190L202.5,190L202.5,189.5L203,189.5L203,189L202.5,189L203.5,189L203.5,188.5L204,188.5L204.5,188L204.5,187.5L205,188L205.5,188L205.5,187.5L205.5,188L205.5,187.5L206,187.5L205.5,187L205,186.5L205,186L204.5,186L204.5,185.5L203,185L202.5,185L202,185L202,184.5L202,184L201.5,184L202,184L202,183.5L201.5,183L201.5,182.5L201.5,182L202,182L202,181.5L201.5,181.5L201.5,181L201.5,180.5L202,180L202,179.5L202,179L202.5,179L203,179L204,178.5L204,178L204.5,178.5L205.5,178L206,178L206,177.5L206.5,178L207,178L207,177.5L207.5,177.5L208,177.5L208,178L208.5,178L208.5,177.5L209,178L209.5,178.5L210,178.5L210,179.5L210,180.5L210,181L210,180.5L210.5,180.5L210.5,181L211,181L211.5,180.5L212,180.5L212.5,180.5L212.5,181L213,181L213.5,181L214.5,181L215,181L215.5,181L216,181L216.5,181L216.5,180.5L217,180L217,179.5L217.5,179L218,178.5L218.5,178.5L219,178.5L219.5,179L219.5,178.5L221,178L221.5,178L222,178L222.5,178.5L223,178.5L223.5,178.5L223.5,179L224,179L224.5,179.5L224.5,180.5L224.5,181L225,181.5L225,182.5L225,183.5L225,184.5L224.5,185L224,186.5L224,187L223.5,187.5L223,187.5L222.5,187.5L222,187.5L222,187L222.5,186.5L222,186.5L221.5,186.5L222,186L222,185.5L221.5,185.5L221,185.5L221,185L220.5,185Z"},{"k":"BY","n":"Bayern","p":"M201.5,195.5L201.5,195.5L201.5,196.5L202,196.5L202,197L202.5,197.5L202.5,198L203,198.5L203,199L204,199.5L204.5,199.5L205,199.5L205,200.5L205.5,200.5L205.5,201L205,201.5L205,202L204.5,202.5L204,202.5L204,203L204.5,203.5L205,203.5L205.5,204L205,204L205.5,204.5L205.5,205L206,205.5L206.5,205.5L206.5,206.5L206.5,207L207,207L207.5,207L207.5,208L208,208L208.5,208L209,208L209.5,208.5L210,208.5L210,209L211,210.5L211.5,210.5L211.5,211L212,211L212.5,211.5L213,211.5L213,212L213.5,212.5L214,213L214,212.5L214.5,212.5L215,212.5L215,213L215.5,213.5L216,213.5L216,214L216.5,214L217,215.5L217,216.5L217,217.5L216.5,218.5L216,218L215.5,218L214.5,217.5L214,217.5L214,218.5L214,219.5L214,220L213.5,220.5L213,221L212.5,221.5L211.5,221.5L210.5,222L210,222.5L209.5,222.5L209,223.5L208.5,223.5L208.5,224L208,224.5L208.5,224.5L209,225.5L209,226L209.5,226.5L210,226.5L210,227L210.5,227.5L210,228.5L210,229L209.5,229.5L210,229.5L210.5,229.5L210.5,229L211,229.5L211,230L211.5,230.5L211,230.5L211,231.5L211,232.5L210.5,232.5L210,232.5L209.5,232L209,231.5L208.5,231.5L208.5,231L209,230.5L208.5,230.5L208.5,230L208,230L207.5,230L207,230L206.5,230.5L206,230.5L205.5,230.5L205.5,230L205.5,229.5L205,230L204.5,230L204,230L203.5,230L203.5,229.5L204,229.5L204,229L203.5,229.5L203.5,230.5L203.5,231L203,231L201,231L200.5,231L200,231.5L199.5,231.5L199,231.5L198.5,231.5L198,231.5L198,232.5L197.5,232.5L197,232.5L196.5,232.5L196,233L196.5,233L196,233.5L195.5,233.5L195,234L195,233.5L194.5,233.5L194,234L193.5,234L192.5,234L192.5,233.5L192,233L191.5,233L191.5,232.5L192,232.5L191.5,232L191,232.5L190.5,232.5L190.5,232L189.5,232L189,232L188.5,232L188,232L188,231.5L187.5,231.5L187.5,232L188,232L187.5,232.5L188,233.5L188,234L187.5,234.5L187,234.5L187,235L186.5,235.5L186,235.5L185.5,235.5L185.5,235L186,234.5L185.5,234.5L185,234.5L184.5,234.5L184.5,234L184.5,233.5L184,233L184,232.5L183.5,232.5L183.5,232L183,232L182.5,232L182,232L182.5,232L182,231.5L181.5,231.5L181.5,232L181,232.5L180.5,232.5L180,232L180.5,231.5L181,231.5L181,231L181.5,231L182,231L182.5,230.5L183,230.5L183.5,230.5L184,230.5L184,230L184.5,230.5L184.5,230L185,230.5L185,230L185,229.5L185,229L184.5,229L184.5,228.5L185,228.5L185,228L184.5,228L184.5,227.5L185,227.5L185,227L185,226.5L184.5,226.5L185,226.5L185,225.5L185,225L185,224.5L185,224L184.5,222.5L184.5,222L184.5,221.5L184,221.5L184,221L184.5,220.5L184.5,220L185,219.5L185,220L185.5,220L186,219.5L186,219L186.5,219L187,218.5L186.5,218.5L186.5,218L187,218L186.5,217.5L186.5,217L186.5,216.5L186.5,217L187,217.5L187,217L187.5,217L187.5,216.5L188,216.5L188,217L187.5,217L188,217L188,216.5L188,216L187.5,216L188,216L188,215.5L187.5,215.5L188,215.5L188,215L188,214.5L188,214L188,213.5L187.5,213.5L187.5,213L187,213L187,212.5L186.5,212.5L186.5,212L186,212L186,211.5L186,211L186,210.5L186,211L185.5,210.5L185,210L185.5,210L185,210L185,209.5L185.5,209.5L185.5,209L185,209L185.5,208.5L185,208.5L185,208L185.5,208L185,207L185,206.5L185,206L185,205.5L184.5,205.5L184.5,206.5L184,206.5L183.5,206.5L183.5,206L183.5,205.5L183,205.5L183,205.5L182.5,205.5L183,205.5L182.5,205L183,205L183,204.5L182.5,204.5L182.5,204L182.5,203.5L182,203.5L181.5,203.5L181.5,204L181.5,203.5L181,203.5L181,204L181,203.5L181,203L181,202.5L180.5,202.5L180,202.5L179.5,202.5L179,202.5L178.5,202.5L178,202.5L178,203.5L178.5,203.5L179,203.5L179,204.5L178.5,204.5L178,204.5L178,205L177.5,205L177,205L176.5,205.5L176.5,205L176,205L176,204.5L176.5,204.5L176.5,204L176.5,203.5L176.5,203L176.5,202.5L176.5,202L176,202L176,201.5L176,202L176,201.5L176,201L175.5,201L175.5,200L176,200L176,199.5L175.5,199L175.5,198.5L175.5,198L176,198L176.5,198L177,198.5L176.5,198.5L177,198.5L177,198L177.5,198L177.5,197.5L177.5,198L178,198L178.5,198L179,198.5L179.5,198.5L180,198L180,197.5L179.5,197.5L179.5,197L180,197L180,196.5L180.5,196.5L181,196.5L181,196L181.5,196L182,195.5L182,195L182,194.5L182,194L182.5,194.5L183,194.5L183.5,194L184,194L184,193.5L184.5,193L185,192.5L185.5,192.5L186,192.5L186,193L186.5,193.5L187,193.5L187,194L187.5,194L187,194.5L187.5,194.5L188,194.5L188,195L188.5,195L189,195.5L189,196.5L189.5,196.5L189.5,197L190,197L190,196.5L190.5,196.5L191,196.5L191,196L190.5,196L190.5,195.5L190,195.5L190,195L190.5,195L190.5,194.5L191,194.5L191.5,194.5L192,194.5L192,195L192.5,195L193,195L193.5,195.5L194,196L194.5,196L194.5,195.5L194.5,195L194.5,194.5L194.5,194L194.5,193.5L195,193L195.5,193L196,193.5L196,194L196.5,194.5L197,194.5L197.5,194.5L198.5,194L199,194.5L199.5,194.5L199.5,194L200,194L200.5,194.5L200.5,195L201,195L201.5,195.5Z"},{"k":"RP","n":"Rheinland-Pfalz","p":"M151,198L151,198L151,197.5L151,197L151.5,197L151,197L151.5,196.5L151.5,196L152,196L152,195.5L152.5,195.5L152.5,195L153,195L153.5,195L153.5,194.5L154,194.5L153.5,194L154,194.5L154.5,194.5L155,194L155.5,194.5L156,194.5L156.5,194.5L157,194.5L157,194L157,193.5L156.5,193.5L157,193.5L157,193L157.5,192.5L157.5,193L158,193L158,192.5L158,192L158.5,192L159,191.5L159.5,191.5L160,191.5L160.5,191L161,191L161.5,191L162,191L162,190.5L162,190L162.5,190L163.5,190L163.5,189.5L164,189.5L164.5,189.5L164.5,189L165,189L164.5,188.5L165,188.5L165.5,188.5L165.5,188L165.5,187.5L165.5,187L166,187.5L166,188L166.5,188.5L167,188.5L167,189.5L167.5,190.5L168,190.5L168.5,190.5L168.5,191.5L168.5,192.5L168,192.5L167.5,192.5L167,192.5L167,193.5L167.5,193.5L167,193.5L167,194L167.5,194.5L168,195.5L168,196L167.5,196.5L167,196.5L166.5,196.5L166.5,197L166,197.5L166.5,197.5L166.5,198L166,198L165.5,198.5L165,198.5L165,199L166,199.5L166,200L166.5,200L166.5,199.5L167,199.5L167.5,199L168.5,199L169,199L170,200.5L170,201.5L170,202L170.5,202.5L171,202.5L171,203L170.5,203L170,203.5L170,204L170.5,204.5L170.5,205.5L170.5,206L171,206.5L170.5,206.5L171,207.5L171,208L170.5,208.5L171,208.5L171,209L170.5,209.5L170,209.5L170,210L170,211L169,212.5L169,213L168.5,213L167.5,213L166,212L165.5,212L164.5,212L164,212L163.5,212L163.5,211.5L163,211.5L162.5,211.5L162.5,211L162,211L162,210.5L162.5,210.5L162,210.5L161.5,210.5L161.5,210L161,210L160.5,209.5L160.5,209L161,209L161,208.5L161.5,208.5L161.5,208L161.5,207.5L161,207.5L160.5,207.5L161,207.5L161,207L160.5,207L160.5,206.5L160.5,206L161,206L161,205.5L160.5,205L160,205L159.5,204.5L159,204.5L158.5,204L158,204L157,204.5L156,205L155.5,205L155,205L154,205L153,205L153,204.5L153,204L153.5,204L153.5,203.5L154,203L154,202.5L154,202L154,201.5L153.5,201.5L153,201.5L153,201L152.5,201L152.5,200.5L152,200.5L151.5,199.5L151.5,199L151,199L151,198.5L151,198Z"},{"k":"SL","n":"Saarland","p":"M152.5,206L152.5,206L152.5,205.5L153,205L154,205L155,205L155.5,205L156,205L157,204.5L158,204L158.5,204L159,204.5L159.5,204.5L160,205L160.5,205L161,205.5L161,206L160.5,206.5L160.5,207L161,207.5L160.5,207.5L161,207.5L161.5,207.5L161.5,208.5L161,208.5L161,209L160.5,209.5L161,210L161.5,210.5L161,210.5L160.5,210.5L160.5,211L160,211L159.5,211L159,210.5L158.5,210.5L158.5,211L158.5,210.5L158,210.5L158,210L157.5,209.5L157,209.5L156.5,209.5L156.5,210.5L156,210L155.5,210L155.5,209.5L155.5,209L155,209L155,208.5L154.5,208L154.5,207.5L154,207L154,206.5L153,206Z"},{"k":"SH","n":"Schleswig-Holstein","p":"M175,135L175.5,135L176,135.5L178,136.5L179,136.5L179.5,136.5L180,136.5L180,136L180.5,136L181,135.5L181,136.5L181.5,136.5L182,136.5L182.5,136.5L182.5,137L183,137L183,136.5L183.5,136.5L183.5,137L184,137.5L184,138L183.5,138.5L183.5,138L184,138.5L184,139.5L184,140L183.5,140.5L183,140.5L182.5,141L183,141L185,140.5L185.5,141.5L185.5,142L185,142.5L185,143L185.5,142.5L185.5,142L185.5,141.5L186,141.5L186.5,141.5L187,141.5L187.5,142L188.5,142.5L189,143L189.5,143L190,143L190.5,142.5L191,142L191.5,142L192,142L192.5,142.5L192,142.5L192.5,143.5L192.5,144.5L192,144.5L191.5,145L191,145.5L190.5,146L190,146.5L189.5,146.5L190,147L190.5,147L191,147.5L191,148L191.5,148.5L191,148.5L191,148L190.5,148.5L190,148.5L190,149.5L190,150.5L190.5,150.5L190.5,151L191,151L191.5,151.5L191.5,152.5L191.5,153L191,153L191,152.5L190.5,152.5L190.5,153.5L190,153.5L190,154L189.5,154L189,154.5L189,155L188.5,155.5L188,155.5L187,154.5L186.5,154.5L186,154L185.5,153.5L185.5,153L185.5,152.5L185.5,152L185.5,151.5L185,151.5L185,151L185.5,151L185.5,150.5L185,151L184.5,151.5L184,151.5L183.5,151.5L183.5,152L182.5,152.5L182.5,152L182,152.5L181.5,152.5L180.5,152L180.5,151.5L180.5,151L180,151L180,150.5L179.5,150.5L179.5,150L179.5,149.5L179,149.5L179,149L178.5,149L178,148.5L177,148.5L176.5,148.5L176,148.5L176,148L175.5,148L175,146.5L175.5,146.5L176,146.5L176.5,146.5L176.5,146L176.5,145.5L176,145.5L176,145L175.5,145L175,145.5L175,145L175,144.5L175,144L175,143.5L175.5,143.5L176,143.5L176,143L175.5,143L175,143L174.5,143L174,143.5L173.5,143.5L173.5,143L173,143L173,142.5L173.5,142.5L174,142.5L174,142L173.5,142L173.5,141.5L174,141.5L174.5,141.5L175,141.5L175.5,141.5L176,141L176.5,141L176.5,140.5L176,140L175.5,139.5L175.5,139L175,139L175,138L174.5,138L174,137.5L174,137L174,136.5L173.5,136.5L173.5,136L173.5,135.5L174,135.5L174.5,135.5L175,135ZM176,140L176,140.5L175.5,140.5L175.5,141L175,141L175,140.5L175,140L175.5,140ZM193.5,140.5L194,141.5L193,141.5L192.5,141.5L192.5,141L192,141L191.5,141L192,140.5L192,140L192.5,140L193,140.5L193.5,140.5ZM171.5,138L171.5,138.5L172,138.5L171.5,138.5L171.5,139L171,138.5L171,138L171.5,137.5ZM172.5,137L173,137L173.5,137.5L173,137.5L173,138L172.5,138L172,138L171.5,137.5L172,137.5L172,137L172.5,137ZM171.5,134.5L171.5,135L172,135.5L174,135.5L173.5,135.5L172.5,135.5L172,135.5L171.5,135.5L171,135.5L171,136.5L171,137L171,136.5L171,135L171.5,133.5L172,133L172.5,133L172,133.5L171.5,134.5ZM173.5,140L174,139.5L174,140.5L173.5,140.5L173,140L173.5,140ZM168,144.5L168,144.5L167.5,144.5L168,144.5ZM168,144.5L168,144.5Z"},{"k":"NI","n":"Niedersachsen","p":"M160.5,162L161,161.5L161.5,160.5L161.5,160L162,159.5L161.5,158.5L161.5,158L162,157.5L162,157L162,156.5L162,156L162.5,155.5L163,155.5L163,156L163.5,156L163,155.5L161,155.5L160.5,155L160.5,154L160.5,153.5L161,153L161.5,153L161.5,152.5L161,152L161.5,152L162,151.5L162.5,151L163,151L164,151L164.5,151L165.5,151L168,150.5L168.5,150.5L168.5,151L169,151.5L169,152L169.5,152.5L169.5,153.5L169,153.5L169,154L169.5,154.5L170,154.5L170.5,154.5L171,154L171,153.5L170.5,153L170,153L170.5,152.5L170.5,152L171,152L171.5,152.5L172.5,153.5L172,153.5L172,154L172,155.5L172,155L172,154.5L172,154L172.5,153.5L173,153.5L173.5,153.5L173.5,153L173.5,152.5L173,152.5L173.5,152L173,152L172.5,152L172.5,151.5L172,151.5L172,151L172,150.5L172.5,150L172.5,149L173,149L173,148.5L173.5,148.5L174,148.5L174,149L174.5,149L175,149.5L175.5,149.5L176,149L176.5,149L177,149L177.5,149L178,149L178.5,149L179.5,150.5L179.5,151L180,151.5L180.5,152.5L181,152.5L181.5,153L182,153.5L182.5,154.5L183,154.5L183,155L183.5,155L183.5,154.5L183.5,155L184,155L184,154.5L184.5,154.5L185,154.5L185,155L185.5,155L186,155L186,154.5L186.5,154.5L187,154.5L188,155.5L188.5,155.5L189,155.5L189.5,155.5L189.5,156L190,156.5L190.5,156.5L190.5,157L191.5,157L192,158L192.5,158.5L192.5,158L193,158L193.5,158.5L193.5,158.5L194,158.5L194,159L194.5,159.5L195,159.5L195,159L195.5,159.5L196,159.5L196.5,159.5L196.5,160L196,160.5L196,161L195.5,161L195,161.5L194.5,161.5L194,161.5L194,162L194,161.5L193.5,161.5L193,161.5L192.5,161.5L192,161.5L191.5,162L191,162L190.5,162L190,162.5L190,163.5L190.5,163.5L190.5,164L191,165L191.5,165.5L191.5,165.5L191.5,166.5L192,166.5L192,167L191.5,167.5L192,168L192.5,168.5L192,168.5L192,169.5L192,170L192.5,170.5L192,170.5L192,171L192.5,171.5L192,172L191.5,172L192,172.5L191.5,172.5L191,172.5L189.5,172.5L189.5,173L189,173.5L188.5,173.5L189,174.5L189,175.5L188.5,175.5L188.5,176.5L189,176.5L189,177L189.5,177.5L189.5,178L189,178.5L189,179L189.5,179L189,179L188.5,179L188,179L187.5,179L187.5,178.5L187.5,179L187,179.5L186.5,179.5L186.5,180L186,180.5L185.5,180.5L185.5,180.5L185,180.5L185,181L184.5,181L184,181L183.5,181.5L183,181.5L183,181.5L182.5,181.5L182.5,181.5L182,181.5L181.5,181.5L181.5,182L182,182.5L181.5,182.5L181,182.5L180.5,182L180,182L180,181.5L180.5,182L180.5,181.5L181,181.5L181,181L181,180.5L181,180L180.5,180L180.5,179.5L181,179.5L181,179L181.5,179L181,179L181,178.5L181,178L180.5,178.5L180.5,178L180,178.5L180,178L179.5,178L179,178L179,177.5L179,177L179,176.5L179.5,176.5L179.5,176L179.5,175.5L179.5,175L179,175L178.5,175.5L178.5,175L178.5,174.5L178,174.5L178,174L178,173.5L177.5,173.5L177,173.5L177.5,173.5L177.5,173L177.5,172.5L177.5,172L177,172L177,171.5L176.5,171.5L176,171.5L176,171L176.5,171L176.5,170.5L176,170.5L176.5,170.5L176.5,170L176,170L176,169.5L176,169L176.5,169L176.5,168.5L177,168L177,167.5L177,167L176.5,167L176,167.5L175.5,168L175,168L174.5,168L173.5,168L173.5,167.5L173.5,167L173.5,166.5L173,166.5L172.5,166.5L172,166.5L171.5,167.5L171,167.5L170.5,167.5L170.5,168L171,168.5L171.5,168.5L171.5,169.5L171.5,170.5L172,170.5L172,171L171.5,171L171,171.5L171,172L170,171.5L169.5,171.5L169.5,172L168.5,172.5L168.5,172L168,172.5L167.5,172.5L167,172.5L167,172L167,171.5L167.5,171.5L168,171.5L168,171L167.5,171L167.5,170.5L167,170.5L167,170L167.5,169.5L167.5,169L167.5,168.5L167,168.5L167,168L166.5,168.5L166.5,168L166,168L165.5,167.5L165.5,167L165,167L164.5,167.5L164.5,168L164,168L163.5,168.5L163,169L162.5,169L162,169.5L161,169.5L160.5,169.5L160,170L160,169.5L160,169L160,168.5L160.5,168L160,168L159.5,167L159,167L158.5,167L158,167L157.5,166.5L157.5,166L157.5,165.5L158,165.5L157.5,165L157.5,164.5L158,164.5L159,164.5L159.5,164.5L160,164.5L160.5,164.5L160.5,164L160.5,162.5L160.5,162ZM172.5,157.5L172.5,157.5L172.5,157L172,157.5L172.5,157.5L172.5,158L173,158.5L173.5,158.5L173.5,159.5L174,159.5L174.5,159.5L175,159.5L175.5,160L175.5,159.5L176,159.5L176,159L175.5,158.5L176,158.5L175.5,158.5L175,158.5L175,158L174.5,158L174,158L174,157.5L173.5,157.5L173,157.5L172.5,157.5ZM159,151.5L159,152L158.5,152.5L158.5,152L158,152L158,151.5L158.5,151.5L159,151.5ZM159.5,151L160,150.5L161,150.5L161.5,151ZM161.5,150.5L162,150.5L162.5,150L163.5,150.5L163,150.5L162,150.5ZM163.5,150.5L163.5,150L164,150.5L163.5,150.5ZM169.5,150.5L169.5,150.5L170,150.5L169.5,150.5ZM164.5,150L165.5,150L165,150L164.5,150.5L164.5,150ZM166,150L166,149.5L166.5,149.5L167,149.5L167,150L166.5,150L166,150ZM167.5,150L167.5,149.5L168,149.5L167.5,149.5Z"},{"k":"NW","n":"Nordrhein-Westfalen","p":"M158,171.5L158.5,171.5L158.5,171L159,170.5L159.5,170.5L159.5,170L160,170L160.5,169.5L161,169.5L162,169.5L162.5,169L163,169L163.5,168.5L164,168L164.5,168L164.5,167.5L164.5,167L165,167L165.5,167.5L166,168L166.5,168.5L167,168.5L167.5,168.5L167.5,169.5L167,170.5L167.5,170.5L167.5,171L168,171.5L167.5,171.5L167,171.5L167,172.5L167.5,172.5L168,172.5L168,172L168.5,172.5L169.5,172L169.5,171.5L170,171.5L171,172L171,171.5L171.5,171L172,171L172,170.5L171.5,170.5L171.5,170L171.5,169.5L171.5,169L171.5,168.5L171,168.5L170.5,168L170.5,167.5L171,167.5L171.5,167.5L171.5,167L172,166.5L172.5,166.5L173,166.5L173.5,166.5L173.5,167.5L173.5,168L174.5,168L175,168L175.5,168L176,167.5L176,167L176.5,167L177,167.5L177,168L176.5,168.5L176.5,169L176,169.5L176,170L176.5,170.5L176,170.5L176.5,170.5L176.5,171L176,171.5L176.5,171.5L177,171.5L177,172L177.5,172.5L177.5,173.5L177,173.5L177.5,173.5L178,173.5L178,174.5L178.5,174.5L178.5,175.5L178.5,175L179,175L179.5,175.5L179.5,176.5L179,176.5L179,177.5L179,178L179.5,178L179,178.5L178.5,178.5L178.5,179.5L178,179.5L178,180L177.5,180.5L177,180.5L176.5,180.5L176.5,180L176,180L175.5,180L175,180.5L175,181L175.5,181.5L175,181.5L174.5,181.5L174,181.5L173.5,181.5L173,181.5L173,182L172.5,182.5L172,183L172.5,183.5L172.5,183L173,183L173.5,183.5L173.5,184.5L173,184.5L173,185L173.5,185L173,185.5L172.5,185L172,185L171.5,185.5L172,185.5L172,186.5L171.5,186.5L171.5,187L171,187.5L170.5,188L170,188L169.5,188L169,188.5L169,189L168.5,189.5L169,189.5L168.5,190.5L168,190.5L167.5,190.5L167.5,190L167,189.5L167,189L167,188.5L166.5,188.5L166.5,188L166,188L166,187.5L165.5,187.5L165.5,188.5L165,188.5L164.5,188.5L165,189L164.5,189.5L164,189.5L163.5,189.5L163.5,190L162.5,190L162,190.5L162,191L161.5,191L161,191L160.5,191L160,191.5L159.5,191.5L159,191.5L158.5,192L158,192.5L158,193L157.5,193L157.5,192.5L157,193.5L156.5,193.5L157,193.5L157,194.5L156.5,194.5L156,194.5L155.5,194.5L155.5,194L155,194L154.5,194.5L154,194.5L154,194L153.5,194L154,194.5L153.5,194.5L153,194L153.5,193.5L153.5,193L153,193L153,192.5L153.5,192.5L153,192.5L152.5,192.5L152,192.5L152,192L152,191.5L152.5,191L152,190.5L151.5,189.5L151,189.5L150.5,189.5L151,189L150.5,189L150.5,188.5L150.5,188L151,188L150.5,188L151,187.5L151.5,187.5L151,187L151.5,187L151,186.5L151,186L150.5,186L150,186L150,185.5L149.5,185.5L149.5,185L150,185L150.5,185L150.5,184.5L151,184.5L151.5,184L152,184L152,183.5L152.5,183.5L152,183.5L151.5,183.5L151.5,183L151.5,182.5L152,182.5L152.5,181.5L152.5,181L153,181L153,180.5L152.5,180.5L153,180L153,179.5L153,179L152.5,178.5L152,178L152,177.5L152,177L151.5,177L151.5,176.5L151.5,176L151,176L151,175.5L151,175L151.5,174.5L152,174.5L152.5,174.5L152.5,174L153,174.5L153.5,174.5L154,174.5L154,175L154.5,175L154.5,174.5L155,174.5L155.5,174.5L156,174.5L156.5,174L157.5,174L158,173.5L158,173L157.5,172.5L157,172.5L157,172L157.5,172L157.5,171.5L158,171.5Z"},{"k":"BW","n":"Baden-W\u00fcrttemberg","p":"M180,232L180,232L177.5,230.5L177,230.5L176.5,230.5L176,230.5L175,230.5L174.5,230.5L174,230.5L173.5,230.5L173.5,230L174,230L173.5,230L173.5,229.5L173,229.5L173,230L172.5,230L172.5,229.5L172.5,229L172,229L172,228.5L172,229L171.5,229L171.5,228.5L171,228.5L171,229L170.5,229L170,229.5L169.5,230.5L170,230.5L170.5,230.5L171,230.5L171.5,230.5L171.5,231.5L171,231.5L171,231L170.5,231L170,231.5L169.5,231.5L169,231.5L169,231L168.5,231L168,231L167.5,231L167,231.5L166.5,231.5L165.5,231.5L165.5,231L165,231L164.5,231.5L164,231.5L163.5,231.5L163,231.5L162.5,231.5L163,231.5L163,231L162.5,231L162.5,230.5L162,230L162,229.5L162,229L162,228.5L162,228L162.5,228L162.5,227.5L162.5,227L162.5,226.5L163,226L163,225.5L162.5,225L162.5,224.5L162.5,224L163,224L163,223.5L163.5,222.5L163.5,222L164,221.5L164,221L164.5,221L164,221L164,220.5L164,220L164.5,220L164.5,219.5L164.5,219L165,219L165,218.5L165,218L165,217.5L165.5,217L166,216.5L166.5,216L166.5,215.5L167,215.5L167.5,215L168,214L168,213.5L168.5,213L169,213L169,212.5L170,211L170,210L170,209.5L170.5,209.5L171,209L171,208.5L170.5,208.5L171,208L171,207.5L171,207L170.5,206.5L171,206.5L170.5,206L170.5,205.5L170.5,205L171,205L171.5,206L172,205.5L172,205L172,204.5L172.5,204.5L173,205L172.5,205L173,205.5L173,206L173.5,206L174,206L174.5,206.5L174,206.5L174,207.5L174.5,207.5L174.5,207L175,207L175,206.5L175,206L175.5,206L176,206L176.5,206L176.5,205.5L176,205.5L176,205.5L176.5,205.5L176.5,205.5L177,205L177.5,205L178,205L178,204.5L178.5,204.5L179,204.5L179,204L179,203.5L178.5,203.5L178,203.5L178,203L178,202.5L178.5,202.5L179,202.5L179.5,202.5L180,202.5L180.5,202.5L181,202.5L181,203.5L181,204L181,203.5L181.5,203.5L181.5,204L181.5,203.5L182,203.5L182.5,203.5L182.5,204.5L183,204.5L183,205L182.5,205L183,205.5L182.5,205.5L183,205.5L183,205.5L183.5,205.5L183.5,206.5L184,206.5L184.5,206.5L184.5,206L184.5,205.5L185,205.5L185,206.5L185,207L185.5,208L185,208.5L185.5,208.5L185,209L185.5,209.5L185,209.5L185,210L185.5,210L185,210L185.5,210.5L186,211L186,210.5L186,211.5L186,212L186.5,212.5L187,212.5L187,213L187.5,213.5L188,213.5L188,214.5L188,215.5L187.5,215.5L188,215.5L188,216L187.5,216L188,216.5L188,217L187.5,217L188,217L188,216.5L187.5,216.5L187.5,217L187,217.5L187,217L186.5,217L186.5,216.5L186.5,217.5L187,218L186.5,218.5L187,218.5L186.5,219L186,219.5L185.5,220L185,220L185,219.5L184.5,220.5L184,221.5L184.5,221.5L184.5,222.5L185,224.5L185,225.5L185,226.5L184.5,226.5L185,226.5L185,227.5L184.5,227.5L184.5,228L185,228.5L184.5,228.5L184.5,229L185,229.5L185,230.5L185,230L184.5,230.5L184.5,230L184,230.5L183.5,230.5L183,230.5L182.5,230.5L182,231L181.5,231L181,231.5L180.5,231.5L180,232Z"},{"k":"BB","n":"Brandenburg","p":"M220.5,164.5L220.5,164.5L221,164.5L221,165.5L221,166L220.5,166.5L220.5,167L220.5,168L221,168.5L221.5,168.5L221.5,169L222,169.5L221.5,169.5L222,170L221.5,170.5L222,170.5L222.5,171L222,171.5L222,172L222,173.5L221.5,174L221,174.5L221,175L221.5,175.5L222,176L222.5,176.5L222.5,177.5L222.5,178L222,178L221.5,178L221,178L219.5,178.5L219.5,179L219,178.5L218.5,178.5L218,178.5L217.5,179L217,179.5L217,180L216.5,180.5L216.5,181L216,181L215.5,181L215,181L214.5,181L213.5,181L213,181L212.5,181L212.5,180.5L212,180.5L211.5,180.5L211,181L210.5,181L210.5,180.5L210,180.5L210,181L210,180.5L210,180L210,179.5L210,179L210,178.5L209.5,178.5L209.5,178L209,178L209,177.5L209.5,177L210,177L210,176.5L209.5,176.5L209.5,176L209.5,175.5L210,175L210,174.5L209.5,174.5L209.5,175L209.5,174.5L209,175L208.5,174.5L208,174.5L208,174L207.5,174L207,174L207,173.5L206.5,173.5L206,173L205.5,173.5L205,173.5L204.5,173.5L204,173L203.5,173L203,172.5L202.5,171.5L202,171.5L202,171L201.5,171L201.5,170.5L202,170L202,169.5L201.5,169.5L201.5,169L202,169L202,168.5L202,168L202,167.5L202,167L202,166.5L202.5,166.5L202,166.5L202.5,166.5L202,166.5L202,166L201.5,166.5L201,166.5L201,166L201,165.5L201,165L201.5,165L201.5,164.5L201.5,164L201.5,163.5L201.5,163L201.5,162.5L201.5,162L201.5,161.5L201,161.5L201,162L200.5,162L200.5,161.5L200,161.5L199.5,161.5L199,161.5L198.5,161L198.5,160.5L198,160.5L198,160L197.5,160.5L197.5,160L197,160L197,159.5L196.5,159.5L196,159.5L195.5,159.5L195.5,159L195,159.5L194.5,159.5L194.5,159L194,159L194,158.5L194.5,158.5L195,158.5L195.5,158.5L196,158.5L196,158L196,157.5L196.5,157L197,157L197.5,157L198,157L198.5,157L198,157L198.5,156.5L198.5,157L198.5,156.5L199,156.5L199.5,156.5L199.5,156L200,156L200,155.5L200.5,155L201,155.5L201,155L201.5,155.5L202,155.5L202,156L202.5,156L203,156.5L203.5,156.5L204.5,156.5L205,157L205.5,157.5L206,157L206.5,157.5L207,157.5L207,157.5L207.5,157.5L208,157.5L208,157L208.5,157L208.5,156.5L209,156.5L209.5,156.5L209.5,156L210,156L210.5,156L211,155.5L211.5,155.5L211.5,155L211.5,154.5L212,154L212.5,154L212.5,153.5L213,153.5L213,153L213.5,153L213.5,152.5L214,152.5L214,153L214.5,153.5L214.5,154L215,153.5L215.5,153.5L216,154L216,153.5L216.5,153.5L217,153.5L217,154.5L217,155L216,155.5L216.5,156L217,156L217.5,156L217.5,155.5L218,155L218.5,155.5L218.5,156L219,156L218.5,156.5L218.5,157.5L218.5,158.5L218,158.5L218,159L217.5,159L217,159.5L216.5,160L217,160.5L217,161L216.5,161.5L217,161.5L217.5,161.5L217.5,162L218,162L219,162.5L219,163.5L219.5,163.5L220,164ZM213,166.5L213,166L213,165.5L212.5,165.5L212,164.5L212,164L211.5,164.5L211,164.5L210.5,164.5L210,164L210.5,164L210,164.5L209.5,164.5L209.5,165L209,165.5L209,166.5L209,167.5L208.5,167.5L209,167.5L209.5,167.5L210,167.5L210.5,167.5L211,167.5L211.5,167.5L211.5,167.5L212,167.5L212.5,167.5L213,167.5L213,168L213.5,168L213.5,167.5L213.5,167L214,167L214,166.5L213.5,166.5L213,166Z"},{"k":"MV","n":"Mecklenburg-Vorpommern","p":"M217,150L217,150.5L217,151L217.5,151.5L217.5,152.5L218,153.5L218,154L218.5,155L218,155L217.5,155.5L217.5,156L217,156L216.5,156L216,155.5L217,155L217,154.5L217,154L217,153.5L216.5,153.5L216,153.5L216,154L215.5,153.5L215,153.5L214.5,154L214.5,153.5L214,153L214,152.5L213.5,152.5L213.5,153L213,153.5L212.5,153.5L212.5,154L212,154L211.5,154.5L211.5,155.5L211,155.5L210.5,156L210,156L209.5,156.5L209,156.5L208.5,156.5L208.5,157L208,157.5L207.5,157.5L207,157.5L207,157.5L206.5,157.5L206.5,157L206,157L205.5,157.5L205.5,157L205,157L204.5,156.5L203.5,156.5L203,156.5L203,156L202.5,156L202,156L202,155.5L201.5,155.5L201.5,155L201,155.5L200.5,155L200,155.5L200,156L199.5,156.5L199,156.5L198.5,156.5L198.5,157L198.5,156.5L198,157L198.5,157L198,157L197.5,157L197,157L196.5,157L196,157.5L196,158.5L195.5,158.5L195,158.5L194.5,158.5L194,158.5L193.5,158.5L193.5,158.5L193.5,158L193,158L192.5,158.5L192.5,158L192,158L191.5,157L190.5,157L190.5,156.5L190,156.5L190,156L189.5,156L189.5,155.5L189,155.5L188.5,155.5L188.5,155L189,155L189,154.5L189,154L189.5,154L190,154L190,153.5L190.5,153.5L190.5,153L190.5,152.5L191,152.5L191,153L191.5,153L191.5,152.5L191.5,152L191.5,151.5L191,151L190.5,151L190.5,150.5L190,150.5L190,150L190,149.5L190,149L190,148.5L190.5,148.5L191,148.5L191.5,148.5L191.5,148L191,148L191,147.5L191.5,147L192,147L193,147L193.5,147.5L193.5,148L194,148L194.5,147.5L194.5,148L195,148L195.5,148L195.5,147.5L195.5,147L195.5,146.5L196,146.5L196,146L196.5,146L196.5,145.5L196.5,145L197,145L198,145L199.5,144.5L200,144.5L200,145.5L200,145L200.5,144.5L200,144.5L200.5,144L200.5,143.5L201,143.5L201.5,143L202,143L202,142.5L202.5,141.5L203,141L203,140.5L203.5,140.5L203,140.5L203.5,140.5L203.5,141L205.5,140.5L206,141L206.5,141L206,141L205,141L204.5,141L204,141.5L203.5,141.5L204,141.5L203.5,141.5L203.5,142L203,141.5L202.5,141.5L202.5,142.5L202.5,142L202,142.5L202.5,142.5L202,142.5L202,143.5L202.5,143.5L203,143.5L202.5,143.5L202.5,143L203,143L203,142.5L203.5,142L204,142L204.5,141.5L204.5,142L204.5,141.5L205,141.5L205.5,141.5L205.5,142L206,142L206,141.5L206.5,141L207,141.5L207.5,141.5L207.5,142L208,142.5L208,143L208.5,143L208,143L208.5,143.5L209,143.5L209.5,144.5L210,144.5L210.5,144.5L210.5,145L211,145.5L211,145L210.5,145L211.5,144.5L212,144.5L212.5,144.5L213.5,145L213,145.5L213,146L213.5,146.5L213.5,147L214,147.5L213.5,148.5L214,148.5L214,149L214.5,149L215,149.5L215.5,149.5L216,149.5L216.5,149.5L217,149.5L216.5,150L217,150ZM216.5,147L216.5,147.5L216,147.5L216.5,147.5L216.5,148L215.5,148L215,148L214.5,148.5L214,148.5L213.5,148.5L213.5,148L214,148L214.5,147.5L214.5,147L214,146.5L214.5,146.5L214.5,147L215,147L215,146.5L215,147L215.5,146.5L215,146L215,145.5L214.5,145.5L214,145.5L214,146L213.5,146.5L213.5,146L214,146L214,145.5L213.5,145.5L213.5,146L213,146L213.5,145.5L213.5,145L213,144.5L213,144L213.5,144.5L213.5,145L214,145L214.5,145.5L215,145.5L216.5,147ZM194.5,147L194.5,147L195,146.5L195.5,146.5L195.5,147.5L195,147.5L195,147.5L194.5,147.5ZM195.5,146L195.5,146L196,146L196.5,145.5L196,146ZM208,138.5L207.5,139.5L207.5,140.5L207.5,140L207.5,139L207.5,138.5L208,138.5L208,139ZM212,141L212.5,141.5L212.5,142L213,142L212.5,142.5L212,142.5L212.5,142L212,142L211.5,142L212,142L212,141.5L212,142L211.5,142L210.5,142L210,142.5L210,143L209.5,143L210,143.5L209.5,143.5L209.5,143L209,143L208.5,143L208.5,142.5L208,142.5L208,143L208,142.5L208.5,142.5L208,142L208,141.5L208.5,141.5L209,141.5L208.5,141.5L208.5,141L208,141L208,140.5L208.5,140.5L209,140.5L209,140L208.5,140L208,140L208,139.5L208.5,139L209,139.5L209,139L209.5,139.5L210,139.5L209.5,139.5L209.5,139L210,139.5L210,140L210.5,140L210.5,139.5L211,139.5L210.5,139.5L210.5,139L211,139L210.5,139L210,139L210,138.5L209.5,138.5L209.5,139L209,139L208.5,139L208.5,138.5L209,138.5L209,138L208.5,138L209.5,137.5L210,137.5L210,138L209.5,138.5L210,138.5L210,139L210.5,139L211.5,138.5L212,139.5L211.5,140L211,140L211.5,140.5L211.5,141L212,141Z"},{"k":"HB","n":"Bremen","p":"M172.5,153.5L172.5,153L172.5,152.5L172.5,152L173,152L173.5,152L173,152.5L173.5,152.5L173.5,153.5L173,153.5L172.5,153.5ZM172.5,157L172.5,157.5L173,157.5L173.5,157.5L174,157.5L174,158L174.5,158L175,158.5L175.5,158.5L175.5,158L176,158.5L175.5,158.5L176,159.5L175.5,159.5L175.5,160L175,159.5L174.5,159.5L174,159.5L173.5,159.5L173.5,159L173.5,158.5L173,158.5L173,158L172.5,158L172.5,157.5L172,157.5L172,157Z"},{"k":"HH","n":"Hamburg","p":"M182,153L182.5,153L182,153L182,152.5L182,152L182.5,152.5L183.5,152L183.5,151.5L184,151.5L184.5,151.5L184.5,151L185,151L185.5,150.5L185.5,151L185,151.5L185.5,151.5L185.5,152.5L185.5,153.5L186,154L186.5,154.5L186,154.5L186,155L185.5,155L185,155L185,154.5L184.5,154.5L184,154.5L184,155L183.5,155L183.5,154.5L183.5,155L183,155L183,154.5L182.5,154.5L182.5,154L182,153.5L182,153Z"},{"k":"HE","n":"Hessen","p":"M183.5,181.5L183.5,181.5L183.5,182.5L184,182.5L184,183L184.5,183.5L185,183.5L185,184L185.5,184L186,184.5L185.5,184.5L185.5,185L185.5,184.5L185,184.5L185,185L185.5,185L185,185.5L185,186L185.5,186.5L185,186.5L184.5,186.5L184,186.5L184,187L184.5,187.5L184,187.5L183.5,187.5L183.5,188L184,188L184,187.5L184,188L184.5,188L184,188.5L184,189L183.5,189.5L183.5,190L183,190.5L183,191.5L183.5,191.5L183.5,191L184,191L184.5,191.5L184.5,192.5L184.5,193L184,193.5L184,194L183.5,194L183,194.5L182.5,194.5L182.5,194L182,194.5L182,195.5L181.5,196L181,196.5L180.5,196.5L180,196.5L180,197L179.5,197.5L180,197.5L180,198L179.5,198.5L179,198.5L179,198L178.5,198L178,198L177.5,198L177.5,197.5L177.5,198L177,198.5L176.5,198.5L177,198.5L177,198L176.5,198L176,198L175.5,198.5L175.5,199L176,199.5L176,200L175.5,200L175.5,201L176,201.5L176,202L176,201.5L176,202L176.5,202.5L176.5,203.5L176.5,204.5L176,204.5L176,205L176.5,205.5L176,205.5L176,205.5L176.5,205.5L176.5,206L176,206L175.5,206L175,206.5L175,207L174.5,207.5L174,207.5L174,207L174,206.5L174.5,206.5L174.5,206L174,206L173.5,206L173,206L173,205.5L173,205L172.5,205L173,205L172.5,204.5L172,204.5L172,205.5L171.5,206L171,205L170.5,205L170.5,204.5L170,204L170,203.5L170.5,203L171,203L171,202.5L170.5,202.5L170.5,202L170,202L170,201.5L170,201L170,200.5L170,200L169,199L168.5,199L167.5,199L167,199.5L166.5,199.5L166.5,200L166,200L166,199.5L165,199L165,198.5L165.5,198.5L165.5,198L166,198L166.5,198L166.5,197.5L166,197.5L166,197L166.5,197L166.5,196.5L167,196.5L167.5,196.5L167.5,196L168,196L168,195.5L168,195L167.5,194.5L167,194L167,193.5L167.5,193.5L167,193.5L167,193L167,192.5L167.5,192.5L168,192.5L168.5,192.5L168.5,192L168.5,191.5L168.5,191L168.5,190.5L168.5,190L169,189.5L168.5,189.5L168.5,189L169,189L169,188.5L169.5,188L170,188L170.5,188L171,187.5L171.5,187L171.5,186.5L172,186.5L172,186L172,185.5L171.5,185.5L172,185L172.5,185L173,185.5L173,185L173.5,185L173,185L173,184.5L173.5,184.5L173.5,184L173.5,183.5L173.5,183L173,183L172.5,183.5L172.5,183L172,183L172.5,182.5L173,182L173,181.5L173.5,181.5L174,181.5L174.5,181.5L175,181.5L175.5,181.5L175.5,181L175,181L175,180.5L175,180L175.5,180L176,180L176.5,180.5L177,180.5L177.5,180.5L177.5,180L178,180L178,179.5L178.5,179.5L178.5,179L178.5,178.5L179,178.5L179,178L179.5,178L180,178.5L180,178L180.5,178.5L181,178.5L181,179L181.5,179L181,179.5L180.5,179.5L180.5,180L181,180.5L181,181.5L180.5,181.5L180.5,182L180,181.5L180,182L180.5,182L181,182.5L181.5,182.5L182,182.5L182,182L181.5,182L181.5,181.5L182,181.5L182.5,181.5L182.5,181.5L183,181.5L183,181.5Z"},{"k":"TH","n":"Th\u00fcringen","p":"M183.5,182.5L183.5,182.5L183.5,182L183.5,181.5L184,181L184.5,181L185,181L185,180.5L185.5,180.5L185.5,180.5L186,180.5L186.5,180L186.5,179.5L187,179.5L187,179L187.5,179L187.5,178.5L187.5,179L188,179L188.5,179L189,179L189.5,179L189,179L189,178.5L189.5,178L190,178L190.5,178L191,178.5L191.5,178.5L191.5,179.5L191.5,180L192,180.5L192,181L193.5,181L194.5,181.5L195,181.5L195.5,182L196,183L195.5,183.5L195,183.5L195,184L195.5,184.5L195.5,185L196,185L196.5,185L197,185L197.5,185L198,185.5L198,186L198.5,186L199,186L199.5,186L200,186.5L200.5,187L201,187L201.5,187L202,187L202.5,187L202.5,186.5L203,186L202.5,186L202.5,185.5L202.5,185L203,185L204.5,185.5L204.5,186L205,186.5L205.5,187L206,187.5L205.5,187.5L205.5,188L205.5,187.5L205.5,188L205,188L204.5,187.5L204.5,188L204,188.5L203.5,188.5L203.5,189L202.5,189L203,189.5L202.5,189.5L202.5,190L203,190.5L203.5,190.5L203,191L202.5,191L202,191.5L202,192L201.5,192L201,192.5L200.5,192.5L200.5,192.5L200,192.5L200,193.5L200,194L199.5,194.5L199,194.5L199,194L198.5,194L197.5,194.5L197,194.5L196.5,194.5L196.5,194L196,194L196,193.5L196,193L195.5,193L195,193L194.5,193.5L194.5,194.5L194.5,195.5L194.5,196L194,196L193.5,195.5L193.5,195L193,195L192.5,195L192,195L192,194.5L191.5,194.5L191,194.5L190.5,194.5L190.5,195L190,195.5L190.5,195.5L190.5,196L191,196.5L190.5,196.5L190,196.5L190,197L189.5,197L189.5,196.5L189,196.5L189,196L189,195.5L188.5,195L188,195L188,194.5L187.5,194.5L187,194.5L187.5,194L187,194L187,193.5L186.5,193.5L186.5,193L186,193L186,192.5L185.5,192.5L185,192.5L184.5,193L184.5,192.5L184.5,192L184.5,191.5L184.5,191L184,191L183.5,191.5L183,191.5L183,191L183,190.5L183.5,190L183.5,189.5L183.5,189L184,189L184,188.5L184.5,188L184,188L184,187.5L184,188L183.5,188L183.5,187.5L184,187.5L184.5,187.5L184.5,187L184,187L184,186.5L184.5,186.5L185,186.5L185.5,186.5L185.5,186L185,186L185,185.5L185.5,185L185,185L185,184.5L185.5,184.5L185.5,185L185.5,184.5L186,184.5L186,184L185.5,184L185,184L185,183.5L184.5,183.5L184.5,183L184,183L184,182.5L183.5,182.5Z"},{"k":"ST","n":"Sachsen-Anhalt","p":"M190,178L189.5,178L189.5,177.5L189.5,177L189,177L189,176.5L188.5,176.5L188.5,176L188.5,175.5L189,175.5L189,175L189,174.5L189,174L188.5,173.5L188.5,173L189,173.5L189,173L189.5,173L189.5,172.5L191,172.5L191.5,172.5L192,172.5L192,172L191.5,172L192,172L192.5,171.5L192.5,171L192,171L192,170.5L192.5,170.5L192.5,170L192,170L192,169.5L192,169L192,168.5L192.5,168.5L192.5,168L192,168L191.5,167.5L191.5,167L192,167L192,166.5L191.5,166.5L191.5,166L191.5,165.5L191.5,165.5L191.5,165L191,165L190.5,164L190.5,163.5L190,163.5L190,163L190,162.5L190.5,162L191,162L191.5,162L192,161.5L192.5,161.5L193,161.5L193.5,161.5L194,161.5L194,162L194,161.5L194.5,161.5L195,161.5L195.5,161L196,161L196,160.5L196,160L196.5,160L196.5,159.5L197,159.5L197,160L197.5,160.5L198,160.5L198.5,160.5L198.5,161L199,161.5L199.5,161.5L200,161.5L200.5,161.5L200.5,162L201,162L201,161.5L201.5,161.5L201.5,162.5L201.5,163.5L201.5,164.5L201.5,165L201,165.5L201,166.5L201.5,166.5L201.5,166L202,166.5L202.5,166.5L202,166.5L202.5,166.5L202,166.5L202,167.5L202,168.5L202,169L201.5,169.5L202,169.5L202,170L201.5,170.5L201.5,171L202,171.5L202.5,171.5L203,172.5L203.5,173L204,173L204.5,173.5L205,173.5L205.5,173.5L205.5,173L206,173L206.5,173.5L207,173.5L207,174L207.5,174L208,174.5L208.5,174.5L209,175L209.5,174.5L209.5,175L209.5,174.5L210,174.5L210,175L209.5,175.5L209.5,176.5L210,176.5L210,177L209.5,177L209,177.5L209,178L208.5,177.5L208.5,178L208,178L208,177.5L207.5,177.5L207,177.5L207,178L206.5,178L206,177.5L206,178L205.5,178L204.5,178.5L204,178.5L203,179L202.5,179L202,179.5L202,180L201.5,180.5L201.5,181.5L202,181.5L202,182L201.5,182.5L201.5,183L202,183.5L202,184L201.5,184L202,184.5L202,185L202.5,185.5L202.5,186L203,186L202.5,186.5L202.5,187L202,187L201.5,187L201,187L200.5,187L200,186.5L199.5,186L199,186L198.5,186L198,186L198,185.5L198,185L197.5,185L197,185L196.5,185L196,185L195.5,185L195.5,184.5L195.5,184L195,184L195,183.5L195.5,183.5L195.5,183L196,183L195.5,182L195,181.5L194.5,181.5L193.5,181L192,181L192,180.5L192,180L191.5,180L191.5,179.5L191.5,179L191.5,178.5L191,178.5L190.5,178Z"},{"k":"BE","n":"Berlin","p":"M211.5,164L211.5,164L212,164.5L212.5,165.5L213,165.5L213,166.5L213,166L213.5,166.5L214,166.5L214,167L213.5,167.5L213.5,168L213,168L213,167.5L212.5,167.5L212,167.5L211.5,167.5L211.5,167.5L211,167.5L210.5,167.5L210,167.5L209.5,167.5L209,167.5L208.5,167.5L209,167.5L209,167L209,166.5L209,166L209,165.5L209,165L209.5,165L209.5,164.5L210,164.5L210,164L210.5,164L210,164L210.5,164.5L211,164.5L211,164L211.5,164.5L211.5,164Z"}]},"world":{"W":330,"H":150,"land":"M110.5,158.5L110.5,159L110,159.5L108.5,159L106,159L105,159L104.5,158.5L106.5,158.5L108.5,158.5L109.5,158.5L110,158ZM20,158L18,158L17,157.5L16.5,157.5L16,157L16.5,156.5L18,157L19,157L19.5,157.5ZM124,156.5L125,157L125.5,157.5L125.5,158.5L124,158.5L122.5,159L121,159L119,159.5L117,159L115.5,159L116,158.5L118,158.5L118.5,158L119,157.5L119.5,157.5L120,157L120.5,156.5L121,156.5L122.5,156.5ZM54.5,152.5L55.5,152.5L57,152.5L56.5,152.5L55.5,153L54,153L53.5,152.5ZM50.5,152.5L52,153L51.5,152.5L50.5,152.5L49,152.5L49.5,152ZM75,151L76,151L77,151L77.5,151.5L76.5,151.5L75.5,151.5L74.5,151.5L73,151.5L72,151.5L72,151L72.5,151L73.5,151ZM102.5,150L102.5,150.5L102.5,151L101.5,151.5L100,151.5L99,151.5L99.5,151L98.5,151.5L97.5,151.5L96.5,151L97.5,150.5L98.5,150.5L99.5,150.5L99.5,150L99.5,149.5L99.5,149L100,148.5L101,148L101.5,148.5L101.5,149L102,149.5L102.5,149.5ZM1,167.5L1,167.5L1,162.5L2,162L3.5,162.5L4,162.5L4,162L4.5,162L5,162L6,162.5L7.5,162L10,162L11,162L11.5,162L13,162.5L15.5,163L17.5,163L21,163.5L23.5,163L27.5,163L29.5,163.5L32,163L34.5,163L35,162.5L31,162.5L28.5,162.5L27.5,162L25,161.5L25.5,161L26,160.5L25.5,160L24,160L23.5,159.5L22,159.5L24.5,159.5L26.5,159.5L27.5,159.5L29.5,159.5L31,159L31.5,158.5L30,158L29,158L27,157.5L25,157.5L23.5,157.5L23,157L21.5,157L21,156.5L20.5,155.5L21,155.5L22,156L23.5,156L25,155.5L25.5,156L27,156L28.5,156L29.5,155.5L30.5,155L32,155L31.5,154.5L32,154L33,154L33.5,154.5L35,154L36,154L37.5,154L38.5,154L39.5,153.5L40.5,153.5L42,153L42.5,153L43,153.5L44.5,153L45.5,153.5L47,153.5L48,153L49.5,153.5L50.5,153.5L52,153.5L53.5,153.5L54.5,153.5L56,153.5L57,153L58,153L59,153L60,153L61,152.5L62,153L62.5,153.5L63.5,153.5L64.5,153.5L66,153.5L67,154L68.5,154L69.5,154L71,154L72,154L73.5,154L74,153.5L73,153.5L72.5,153L71.5,153L71,152.5L70.5,151.5L71,152L72.5,152L73.5,152L74.5,152L75.5,152L76,152.5L77,152.5L78.5,152.5L79.5,152L81,152L81.5,152.5L83,152.5L83.5,151.5L84.5,152L85.5,152L86.5,152L87.5,152.5L88.5,152.5L89.5,152.5L91,153L91.5,152.5L92,152L93,152.5L94,152.5L95,152.5L95.5,153L97,153L97.5,152.5L98.5,152.5L99.5,152L101,152L102,152L103,152L103.5,151.5L104,151L103.5,150.5L103,150L103,149.5L102.5,149.5L102.5,149L102.5,148.5L103,148.5L103.5,148L103.5,147.5L103.5,147L103.5,146.5L104,146L105,146L105.5,145.5L106,145L106.5,145L107,144.5L107.5,144.5L108.5,144.5L109,144L109.5,144L110.5,143.5L111,143.5L111.5,143L112.5,143L113,143.5L112.5,143.5L111.5,144L111,144L110.5,144L110,144L109,144.5L108.5,144.5L108,145.5L108.5,146L108,146L107,146L106.5,146.5L106,146.5L105.5,147L105,147.5L105.5,148L106,148L106.5,148.5L107.5,148.5L108,149L108.5,149.5L108.5,150L109,150L109,151L109.5,151.5L109.5,152.5L109,153L108.5,153.5L107.5,153.5L107,153.5L106.5,154L105,154.5L104,154.5L102.5,154.5L101.5,155L100.5,155.5L99,155.5L97.5,155.5L96,155.5L94.5,155.5L95,155.5L96.5,156L97.5,156L98,156.5L97,156.5L95.5,156.5L94,157.5L95,158.5L96.5,158.5L98.5,158.5L100,159L101,159.5L103,159.5L105,159.5L107.5,160L109,160L110.5,160.5L111.5,161L112,161.5L113,161L114.5,160.5L116,160.5L118,160L119.5,160L122,160L124,160L126,160.5L126.5,160L128,159.5L130,159.5L132,159.5L133.5,159L135.5,159L137.5,159L139,158.5L138.5,158.5L138,158L138,157.5L136,157.5L134.5,158L132.5,158L132.5,157.5L132.5,157L133,156.5L134,156.5L135.5,156L137,156L138,155.5L138.5,155.5L140,155L141,155L142,155L143,155L144.5,155L145.5,154.5L147,154.5L148,154L149,154L150,153.5L150.5,153.5L151,153L150,153L150.5,152.5L151,152L152,152L153,151.5L154,151.5L154.5,151L155,150.5L155.5,150.5L156.5,150.5L157,151L158,151L158.5,150.5L158.5,150L159.5,150L160,150.5L161,150.5L162,150.5L163.5,150.5L164.5,150.5L165,150.5L166,150.5L166.5,150.5L168,150L169,150L169.5,150L170.5,149.5L171.5,149.5L172,149L172.5,149.5L173.5,149.5L174.5,149.5L175,150L176,150L176.5,149.5L177,149L178.5,149.5L179,149.5L179.5,149.5L180.5,149L181.5,149L182.5,149L183.5,149.5L184.5,149.5L185,149.5L185.5,150L186.5,149.5L187.5,149.5L188.5,149.5L189.5,149.5L190.5,149.5L191.5,149.5L192.5,149L193,149L194,149L195,148.5L195.5,148L196,148L197,148.5L198,148.5L199,148.5L199.5,149L200,149L201,149L201.5,148.5L202.5,148.5L203,148L204,148L205,147.5L206,147.5L206.5,147.5L207.5,147L208,147L209,147L209.5,146.5L210.5,146.5L211,146.5L211.5,146L212,146L213,145.5L214,145.5L214.5,145.5L215.5,145.5L216.5,145.5L217,146L218,146.5L218.5,147L219.5,147L220,147L221,147.5L222,147.5L222.5,147.5L223.5,147L224,147L225,147L226,147.5L227,147.5L228,147.5L228.5,148.5L228.5,149L227.5,149L227,149.5L227,150L228,150L227.5,150.5L227,151L227.5,151L228.5,151.5L229.5,151L230,151L230.5,150.5L231,150L231.5,150L232,149.5L232.5,149L233,149L234,149L235,149L235.5,149L236,148.5L236.5,148L237,147.5L238,147.5L238.5,147.5L239,147L240,147L240.5,146.5L241.5,147L242,146.5L243,146.5L244,146.5L244.5,146.5L245,146L245.5,146L246,146.5L246.5,146.5L247.5,146.5L248.5,146.5L249.5,146.5L250,146.5L251,146.5L251.5,146.5L252.5,147L253,146.5L254,146.5L255,146.5L256,146.5L256.5,146.5L257,146L257.5,146L258.5,145L259.5,145.5L260,145.5L260.5,146L261.5,146.5L262.5,146.5L263.5,146.5L264.5,146.5L265.5,146L266,146L267,145.5L268,145.5L268.5,145.5L269,145.5L269.5,146L270.5,146L271.5,146L272,146.5L273,146.5L274,147L275,146.5L276,146.5L276.5,146L277.5,146L278,146L279,146.5L280,146L280.5,146L281.5,146L282.5,146.5L283,146L284,146L285,146L286,146L287,146L288,146L288,145.5L288,145L288.5,145L289,145.5L289,146L289.5,146.5L290,146.5L291.5,146.5L292.5,146.5L293.5,146.5L294.5,146.5L295.5,146.5L296.5,146.5L297.5,146.5L298,146.5L298,147L298.5,147.5L299.5,147.5L300.5,148L302,148L303,148L304,148L305,148L305.5,148L306.5,148L307,148.5L308,148.5L309,149L310,149L310.5,149L311.5,149.5L312,150L313,150L314.5,150L315.5,150L316.5,150L317.5,150L318.5,150L319.5,150.5L320.5,150.5L321,151L320.5,151.5L320,152L319.5,152L319,152.5L318,152.5L317.5,153L316.5,153L316,153.5L315.5,154L314.5,154.5L314,155.5L314.5,156.5L315,156.5L317,157L315.5,157.5L314,157.5L312.5,157.5L311.5,158.5L311,159L310.5,159L312,159.5L312.5,160L313,160L314,160.5L315.5,161L317,161L319,161.5L319.5,162L322,162L323,162.5L325.5,162L327.5,162.5L329,162.5L329,167.5L165,167.5L1,167.5ZM103.5,134.5L104.5,135L105.5,135.5L105.5,136L104.5,136L104,135.5L103.5,136L103,136L102,136L101.5,136L100.5,135.5L99,135L98,134.5L97,133.5L97.5,134L99,134.5L100,134.5L100.5,134.5L101,133.5L102,133.5L102.5,133.5L103,134ZM111.5,132L112.5,132.5L112,133L111,133L110.5,132.5L109.5,133L109,132.5L110.5,132L111,132.5ZM229,131L227.5,131L227.5,130.5L227.5,130L228,130L228.5,130L229.5,130.5ZM297.5,122.5L298.5,123L299,123L299.5,122.5L300,122.5L300,124L300,125L299.5,124.5L299,125L298.5,125L298,125L297.5,124.5L297.5,124L297,123L297,122.5ZM322.5,123L323,123L323.5,123L324,123.5L323.5,124L323,124.5L322.5,125.5L322,125.5L321,126.5L320.5,127.5L319.5,127.5L319.5,128L318.5,128L318,127.5L317,127.5L316.5,127.5L317,126.5L318.5,125.5L319,125.5L319.5,125L320.5,124.5L321,124L321.5,123.5L322,123L322.5,122.5ZM324,118.5L325,119.5L325,119L325.5,119.5L326,120L326.5,120L327,119.5L327.5,120.5L327,121L326.5,121L326,121.5L326.5,122L326,122.5L325.5,123L324.5,123.5L324.5,123L324,123L324.5,122.5L324.5,122L323.5,121.5L323.5,121L324,121L324,120L324,119.5L324,119L323.5,118.5L322.5,117.5L322.5,117L323,117.5L324,117.5ZM317.5,105.5L317,106L316.5,105.5L316,105L315,104.5L314.5,104L315,104L315.5,104L316,104.5L317,105ZM327.5,101.5L328,101.5L327.5,102L327,102L326.5,102L326.5,101.5L327,101.5L327.5,101.5ZM328.5,101L328,101L327.5,100.5L328,100.5L328.5,100.5L329,100.5ZM1,100.5L1,100.5L1,100ZM318,100.5L317.5,100.5L317.5,100ZM317.5,99L317.5,100L317,99.5L317,100L317,99.5L317,99ZM210.5,98L211,99.5L211,100L210.5,100L210.5,99.5L210.5,100.5L210.5,101L210,101L210,102L209.5,103L209,104L208.5,106L208.5,107L208,108L207,108.5L206.5,109L206,108.5L205,108L205,107L204.5,106L204.5,105.5L204.5,105L205,105L205,104.5L205.5,104L205.5,103L205,102L205,101.5L205.5,101L205.5,100.5L206,100L206.5,100L207,100L207.5,99.5L208.5,99L208.5,98.5L208.5,98L209,98L209.5,97.5L209.5,97L210,96.5L210,97L210.5,97ZM296,98L296,98.5L296.5,98.5L297,99L297.5,99.5L297.5,100.5L297.5,101L298,101.5L298,102L298.5,103L299.5,103L300,103.5L300.5,104.5L301,105L301.5,106L301.5,105.5L302,106L302.5,106L302.5,107L303,107.5L303.5,108L304.5,108.5L304.5,109L304.5,110.5L305,111L305,112L304.5,112.5L304.5,113.5L304.5,114.5L304,115L303,115.5L303,116.5L302.5,116.5L302.5,117.5L302,118L301.5,118.5L301.5,119.5L301,120L300,120L299.5,120.5L299,120.5L298.5,121L297.5,120.5L297,120.5L297,120L296.5,120L296,121L295,120.5L294.5,120.5L294,120.5L293,120L292.5,119.5L292.5,119L292,118.5L291.5,118L291,118L291,117.5L291,117L290.5,117.5L289.5,117.5L290,117L290.5,116.5L290.5,116L290.5,115.5L290,116L289.5,116.5L289,117.5L288,117L288,116.5L287.5,115.5L287,115.5L287.5,115L286,114.5L285.5,114.5L284.5,114L283,114.5L282,114.5L281,115L280,115L279,115.5L278,115.5L278,116L277.5,116.5L277,116.5L276.5,116.5L275.5,116.5L275,116.5L274,116.5L273.5,117L273,117L272.5,117.5L272,117.5L271.5,117.5L270.5,117L270,116.5L270,116L270.5,116L270.5,115.5L270.5,115L270.5,114.5L270,113.5L270,113L270,112.5L269.5,111.5L269,111L269,110.5L268.5,109.5L268.5,109L269,109.5L269,109L268.5,108.5L268.5,108L268.5,107.5L268.5,107L268.5,106.5L268.5,106L269,105.5L269,106L269.5,105.5L270,105L270.5,104.5L271.5,104.5L272,104.5L272.5,104L273.5,104L273.5,103.5L274,103.5L275,103.5L275.5,103L276,102.5L276.5,102L276.5,101.5L276.5,101L277,100.5L277.5,101L278,101L277.5,100.5L278,100.5L278.5,99.5L279,99L279.5,98.5L280,98.5L280.5,98L281,98L281.5,98.5L282,99L282.5,99L283,99L283,98.5L283.5,98L284,97.5L283.5,97.5L284,97L284.5,96.5L285,96.5L286,96.5L286,96L285,95.5L285.5,95.5L286,96L286.5,96L287.5,96.5L288.5,96.5L289,96.5L289.5,96.5L290,96.5L289.5,97L289,97.5L289,98L288.5,98.5L288.5,99L289,99.5L290,100L290.5,100.5L291,101L291.5,101L292,101.5L293,101.5L293.5,101.5L293.5,101L293.5,100.5L294,100L294,99L294,98.5L294,98L294,97.5L294,97L294.5,96.5L294.5,96L294.5,95.5L295,95.5L295,96L295.5,96.5L296,97.5ZM312.5,95L313,95.5L312.5,95.5L312,95L312.5,95ZM275,95L274.5,95L273.5,94L274,94L274.5,94.5L275,94.5ZM311.5,94.5L311,94.5L310.5,94.5L310.5,94L311,94L311.5,94ZM312.5,94L312,94.5L311.5,93.5L311.5,93L312,94ZM278.5,94.5L277.5,95L277.5,94.5L278,94L279,93.5L280,93L280.5,93L281,93L280.5,93.5L279.5,94L279,94ZM272.5,93L272.5,93L273.5,93.5L272.5,93.5L272,93.5L271.5,93.5L271.5,93L272,93ZM277,93L277,93.5L275.5,93.5L274.5,93.5L274.5,93L275,93L275.5,93.5L276,93ZM310.5,93L310.5,93.5L310,93L309.5,92.5L309,92L309.5,92.5L310.5,93ZM308.5,92L308.5,92L308,92L307.5,91.5L308,92ZM264,91.5L265.5,91.5L266,91.5L267.5,92L268,92.5L269.5,92.5L270.5,93L269.5,93.5L268.5,93L267.5,93L266.5,93L266,93L264.5,92.5L264,92.5L263.5,92.5L262,92L261,91.5L261.5,91L262.5,91L263.5,91.5L264,91.5ZM287.5,91L287.5,92L287,91L287.5,90.5L288,90.5ZM307,91.5L307,92L306.5,91.5L306,91L306,90.5L306.5,90.5L306.5,91L307,91.5ZM303.5,90.5L303,90.5L303,91L302.5,91L302,91L301.5,91L300.5,91L300,90.5L301,90.5L301.5,90.5L301.5,90L302,90.5L302.5,90.5L302.5,90L303,90L303,89.5L303.5,89.5L304,89.5L304,90ZM281,88.5L280.5,89L280,89L280,88.5L280.5,88.5ZM284,88.5L284,89L283.5,88.5L282.5,88.5L282,88.5L281.5,88.5L281.5,88L283,88ZM304.5,89.5L304,90L304,89.5L304,89L303.5,88.5L303,88L302.5,88L303,88L303.5,88.5L304,89L304.5,89ZM287,86.5L287.5,88L288.5,88.5L289,87.5L290,87L291,87L292,87.5L292.5,87.5L293.5,88L295,88.5L296.5,89L297.5,89.5L298,90.5L299.5,91.5L299,91.5L299,92L300,93L300.5,94L301,93.5L301,94L301.5,94.5L302.5,95L301.5,95L300.5,95L300,94.5L299,94L298.5,93.5L298,93L297,92.5L296,92.5L295.5,93.5L295,94L294.5,94L293.5,94L292.5,93L292,93L291.5,93L290.5,93L291,92.5L291.5,92L291,91L290.5,90.5L289,89.5L288,89.5L287,88.5L286.5,89L286,89L286,88.5L285.5,88L286,87.5L287,87.5L285.5,87.5L285,87L284.5,87L284,86.5L285,86L285.5,86L287,86ZM279,84L278.5,85L277.5,85.5L277,85L275.5,85L274.5,85.5L274.5,86L275,87L275.5,86.5L277.5,86.5L277,86.5L276.5,87L275.5,87L276.5,88.5L277,89.5L277,90.5L276.5,90.5L277,89.5L276,90L275.5,89.5L276,89.5L275,89L275,88L274.5,88L274.5,89L274.5,90.5L274,90.5L274,89.5L274,88.5L273.5,88.5L273,88L273.5,87.5L273.5,86.5L274,85.5L274.5,85L275,84.5L276,84.5L277,84.5L278,84.5L279,84ZM282,84.5L282,85L281.5,85.5L282,86L281.5,86.5L281.5,85.5L281,84.5L281.5,84L281.5,83.5L281.5,84L282,84ZM261.5,91L260.5,91L259.5,90L258.5,89.5L258,89L257.5,88L257,87.5L256,86L255.5,85.5L255,84.5L255,84L254,83L253.5,82.5L253,82L252,81L252,80.5L252.5,80.5L254,80.5L254.5,81.5L255.5,82L256,82.5L256.5,83.5L257.5,83.5L258.5,84L259,85L259.5,85.5L259,86L260,86.5L260,87L260.5,87.5L261,87.5L261.5,88.5L261.5,89.5ZM272.5,84L273.5,84.5L272.5,85L272,85.5L272,86L271,87.5L271,89L270.5,89L269.5,89L269.5,88.5L268.5,88.5L268,88.5L267,88.5L267,88L266,88.5L265.5,88L265.5,87L265,86.5L264.5,86L264.5,85L264.5,84.5L265,83.5L265.5,84L266.5,84L266.5,83L267,83L268,82.5L268.5,82L269,81.5L269.5,81L270,80.5L271,80L271.5,79L272,79.5L272,80L273,80.5L273.5,80.5L273.5,81L273,81.5L272.5,81.5L272,82.5L272.5,83.5ZM280,78L280,78.5L280.5,79L280,80L279.5,79L279,79.5L279.5,80.5L278,80L278,79L277.5,78.5L277,78.5L276,79L276.5,78L277,78L277.5,77.5L278,78L278.5,77.5L279.5,77.5L279.5,76.5L280,77.5ZM239,80L238,80L238,79.5L237.5,78L238,76.5L238.5,77L239,77.5L239.5,78.5L239.5,79.5ZM109.5,76.5L108.5,76.5L109,76L109,75.5L109.5,75.5ZM278,76L277.5,76.5L277.5,77L277,77.5L276.5,76.5L277,76L277,75.5L277.5,75.5L277.5,76L278,75ZM273,77L272,78L272,77L273,76.5L273.5,76L274,75L274,76L273.5,76.5ZM276,74.5L276.5,75L277,75.5L276.5,75.5L276,76L276,75.5L276,75ZM279.5,74.5L279.5,75.5L279,75.5L279,76L278.5,76L278.5,75.5L278.5,75L279,75L279,74.5L278,74L279,74ZM275.5,73.5L275.5,74.5L275,74L274.5,73L275.5,73ZM275.5,68.5L276,69L276.5,68.5L276.5,69.5L276.5,70.5L276,71L275.5,71.5L276,72.5L276.5,72.5L277,72.5L278,73.5L278,74L277.5,73.5L277,73.5L276,73L275.5,73L275,73L275,72.5L275,72.5L274.5,72L274.5,71.5L274,70.5L274.5,71L274.5,69.5L275,68.5ZM105,69L105,69L104.5,69L104,69L103.5,68.5L104,68.5L104.5,68.5L105,68.5ZM95,69L94.5,69.5L94,69L93.5,69L93.5,68.5L94,68.5L94.5,68.5L95,68.5L95.5,69ZM99,67.5L99.5,67.5L100,67.5L100.5,67.5L101,67.5L101.5,67.5L101.5,68L102,68L102.5,68L103,68.5L102.5,69L102,68.5L101.5,68.5L101,69L100.5,68.5L100.5,69L100,69.5L99.5,69.5L99.5,69L99,69L98.5,69L98,69L97.5,69L97,69L97,68.5L98,68.5L99,68.5L98.5,68L98.5,67.5L98,67.5L98.5,67.5ZM265.5,68.5L264.5,69L264,68.5L264,68L264.5,67.5L265.5,67L266,67.5L265.5,68ZM23.5,68L23,68L23,67.5L23,67L23.5,67.5L24,67.5L24,68L23.5,68ZM23,66.5L22.5,66.5L22,66.5L22.5,66.5L23,66.5ZM22,66L22,66.5L21.5,66.5L21.5,66ZM21.5,66L21.5,66L21,66L21,65.5L21,66ZM20,65.5L19.5,65.5L19.5,65L20,65ZM92.5,64.5L93,65L93.5,65L94,65L94.5,65.5L95.5,66L96,66.5L96.5,66.5L97.5,67L96.5,67.5L96,67.5L95.5,67.5L94,67.5L95,67L94.5,66.5L94,66.5L93.5,66.5L93.5,66L93,66L92,65.5L91.5,65.5L90.5,65.5L90,65L90.5,65L89.5,65L89,65.5L88.5,65.5L88,65.5L87.5,65.5L88,65L88.5,65L88.5,64.5L89,64.5L90,64.5L91,64.5L91.5,64.5ZM94.5,64L94,64L94,63.5L93.5,63L94,62.5L94.5,63.5ZM275.5,64.5L275,65.5L274.5,64.5L274.5,64L275,63L275.5,62.5L276,62.5L276,63.5ZM94,61.5L93,61.5L93,61L93.5,61L94,61ZM95,61.5L94.5,62L94.5,61.5L94,61ZM287.5,54.5L288,54.5L287.5,55L287,55L286.5,55L286,55.5L285.5,55.5L285.5,55L286,54.5L286.5,54.5L287,54ZM196.5,53L196,53.5L195,54L194.5,54L194.5,53.5L195,53.5L195,53L195.5,53ZM186.5,53L187,53.5L188,53L188.5,53.5L189,53.5L187.5,53.5L186.5,53.5ZM179,50.5L179,51.5L179,52L178,52L177.5,51.5L176.5,51L176.5,50.5L177.5,51L178.5,50.5ZM173.5,48L174,48.5L174,50L173.5,49.5L173,50L172.5,50L172.5,48.5L172.5,48L173,48ZM293.5,51.5L293,52.5L293.5,53L293,53.5L291.5,54L290,54L288.5,55L288,54.5L288,54L286.5,54L285.5,54.5L284.5,54.5L285.5,55.5L284.5,57L284,57L283.5,57L284,56L283.5,56L283,55L284,55L284,54.5L285,54L286,53L287.5,53L288.5,53L289.5,51.5L290,52L291.5,51L292,50.5L292.5,49.5L292.5,48.5L293,48L294,48L294.5,49L294.5,50L293.5,50.5ZM173.5,47L173.5,48L173,47.5L173,47L173,46.5L173.5,46.5ZM296,45L297,45.5L297.5,45L297.5,46L296.5,46.5L295.5,47L294,46.5L293.5,47.5L292.5,47.5L292.5,46.5L293,46L294,46L294,44.5L294.5,44L295.5,45ZM107,43L107.5,43L108.5,43L108,43.5L107.5,43.5L106.5,43L106.5,42.5ZM108.5,40.5L108,41L107,40.5L106,40L106.5,40L107.5,40L108.5,40.5ZM52.5,41.5L52,41.5L50.5,41L50,40.5L49.5,40.5L49.5,40L48.5,40L48,39.5L48,39L49,39.5L49.5,39.5L50.5,39.5L50.5,40L51,40.5L52,41ZM114,39.5L113.5,40L114,40L114.5,40L114,40.5L115,40.5L115.5,40.5L116.5,40.5L116,41.5L116.5,41.5L117,42L116.5,43L116,43L115.5,43L116,42L115.5,42L114.5,43L114,42.5L114.5,42.5L113.5,42L113,42L111,42L111.5,41.5L111,41.5L112,40.5L112.5,39.5L113.5,38.5L114,38.5L114.5,38.5ZM44,36L44,36L45,36L44.5,37L45.5,38L45,38L44.5,37.5L44,37L43.5,36.5L43.5,36ZM296,39L297,41L295.5,40.5L295,42L296,43L295.5,43.5L295,43L294.5,43.5L294.5,43L294.5,42L294.5,41L294.5,40.5L294.5,39L294,38L294,37L295,36.5L294.5,36L295,36.5L295.5,37.5L295.5,38.5ZM159,38L157,38.5L156,38.5L156.5,37.5L156,36.5L157.5,35.5L158,35L159,35L160,36L159.5,36.5L159.5,37ZM176.5,35L176,35.5L175,35L175,34.5L176.5,34.5ZM25.5,33.5L24.5,34L24,33.5L24,33L25,33L25.5,32.5L26,32.5L26.5,33ZM162.5,32L161.5,33L162,33L163,33.5L162,34.5L163,34.5L164,35.5L164.5,36L165,37L165.5,37.5L166.5,37.5L166.5,38L166,38.5L166.5,38.5L165.5,39L164.5,39L162.5,39.5L161.5,39.5L161,39.5L160,40L159.5,40L161,39L162,38.5L160.5,38.5L160,38L161,38L160.5,37.5L161,36.5L162,37L162.5,36.5L161.5,35.5L160.5,35.5L160.5,35L160.5,34.5L160,35L160,34L159.5,33.5L159.5,33L160.5,32L161,32ZM14,31L13.5,31L13,31L12.5,30.5L13.5,30.5L14,30.5ZM93,29L92.5,29.5L92,29L92,28.5L92.5,28.5ZM90.5,28.5L89.5,29L88.5,29L88.5,28.5L89,28L90.5,28ZM8.5,27.5L9,27.5L9.5,27.5L10.5,27.5L11.5,28L11,28L10.5,28L10,28L9.5,27.5L8.5,28L8.5,27.5ZM87.5,25.5L87.5,26L88,26L88.5,26L89.5,26.5L90.5,27L91.5,27L92,27.5L91,27.5L90,27.5L89.5,27L88.5,27.5L87,28L87,27.5L85.5,27.5L86.5,27L86.5,26.5L87,25.5ZM152,25L151.5,25.5L152.5,26L151.5,27L149,27.5L148,27.5L147,27.5L144.5,27L145,27L143,26.5L145,26L144.5,26L143,25.5L143.5,25L145,25L146.5,25.5L147.5,25L149,25.5L150.5,25ZM96,24.5L95,24.5L94.5,24L95,23.5L96,23.5L96.5,23.5L96.5,24ZM5.5,25L6,25L6,24.5L8.5,24.5L10,25.5L9.5,26L8,26.5L7.5,27L6.5,27L6,26.5L4.5,26.5L4.5,26L3.5,26L2.5,26L2,25.5L2,25L1,25.5L1.5,26L1,26.5L1,22.5L3,23.5L5.5,24ZM78,22.5L77.5,23L76,22.5L75.5,22.5L74,22L75,22L75.5,21.5L76.5,22L77,22L77.5,22ZM329,21L328,21L328,20.5L329,20.5ZM2,21L1,21L1,20.5L2,20.5L3,20.5ZM82.5,22L82.5,23L83.5,22.5L85,23L84.5,23.5L85.5,24.5L86.5,23.5L87,23L87,22L88.5,22L89.5,22L91,22.5L91,23L90.5,23.5L91,24.5L89,25L88,25L87,25L86.5,25.5L85.5,26.5L84.5,27L83,27L82.5,27.5L82.5,28L81,28L80,29L79,30.5L78.5,32L80,32L80.5,33L81,33.5L82,33.5L84,33.5L85,34L85.5,34.5L86.5,34.5L87.5,35L89,35L90,35L90,36L90,37L91,38L92,39L93,38.5L93.5,37.5L93,36L92.5,35.5L93.5,35L95,34.5L95.5,34L95,33.5L94.5,32.5L93.5,32L94.5,31L94,30L94,28.5L94.5,28.5L96,28.5L97,29L97.5,28.5L98.5,29L99.5,29.5L100,30L101.5,30.5L102,32L102.5,32L103.5,32.5L104.5,32L105.5,31L106,30.5L107,31.5L108,32.5L109,33.5L108.5,34L110,34.5L110.5,35L112,35.5L113,35.5L113,36.5L114,36.5L114,37L114.5,38L113.5,38.5L113,38.5L111.5,39L110.5,39.5L109,40L107,39.5L105.5,39.5L104.5,39.5L103.5,40.5L102.5,41L101.5,42L100,43L101,42.5L102.5,41.5L104.5,40.5L105.5,40.5L106.5,41L105.5,41.5L106,42.5L106.5,43.5L107.5,44L109,43.5L110,42.5L110,43.5L110.5,43.5L109.5,44L107.5,45L106.5,45L105.5,46L105,45.5L104.5,45L106.5,44L105,44L104,44.5L103,45L102,45.5L101,45.5L100.5,46.5L100.5,47L101,47.5L101,47L101.5,47.5L100.5,47.5L100,47.5L99.5,48L99,48L98.5,48L98,48L99,48L99.5,48L98,48.5L97.5,48.5L97.5,49.5L97,50L96.5,50L96.5,49.5L96,49.5L96.5,50.5L96.5,51L96,51.5L95.5,51.5L96,51L95.5,50.5L95.5,50L95.5,51L95,50.5L95.5,51L95.5,52L96,52L96,53L95.5,54L94.5,54L94,54.5L93.5,54.5L93,55.5L92,56L91.5,56.5L91,57.5L91,58L91,59L91.5,59.5L91.5,60L92,61.5L92,62.5L91.5,62.5L91,62.5L91,62L90.5,62L90,61L89.5,60.5L89.5,60L89.5,59.5L89.5,59L88.5,58L87.5,58.5L87,58L86.5,58L85.5,58L84.5,58L83.5,58.5L83.5,59L83,59L82,59L81.5,58.5L80.5,58.5L80,58.5L79.5,58.5L78.5,58.5L78,59.5L77,59.5L76.5,60.5L76.5,61.5L76.5,62L76,62.5L76,63.5L76,64.5L76,65.5L76.5,66.5L77,67.5L77.5,68.5L78.5,68.5L79,69L80,68.5L80.5,68.5L81,68.5L81.5,68.5L82.5,68L82.5,67.5L82.5,66.5L83.5,66L84.5,66L85,66L85.5,66L86,66.5L85.5,67L85,67.5L85.5,67.5L85,68L85,69L84.5,68.5L84.5,69.5L84.5,70.5L84,70.5L84,71L84.5,71L85,71L85.5,71L86,71L86.5,71L87,71L87.5,71L88,71L88.5,71.5L89,71.5L89,72.5L89,73.5L89,74.5L88.5,74.5L89,75L88.5,75.5L89,75.5L89,76L89.5,76.5L90,77.5L90.5,77.5L90.5,77L91,77.5L91.5,77L92,77L92.5,76.5L93,77L93.5,77L94,77.5L94.5,77.5L95,77.5L95.5,77L96,77L96,76.5L96,76L97,75.5L97.5,75.5L97.5,75L98,75L99,75L99,74.5L99.5,74L100,74.5L100,75L99.5,75.5L99.5,76.5L99.5,77L100,77L100.5,76.5L100,76L100,75.5L101,75L101,74.5L101.5,74.5L101.5,75L102,75L103,75.5L103,76L103.5,76L104.5,76L105,76L106,76.5L106.5,76L107.5,75.5L108.5,75.5L108,76.5L109,76.5L109.5,77.5L110,77.5L110.5,78L111,78L111.5,79.5L112,79.5L112.5,79.5L113,80L114,80L115,80L116,80.5L117,80.5L118,81.5L118.5,82L119,83.5L119.5,84.5L119,85.5L120.5,85.5L120.5,86.5L121.5,86L122.5,86.5L124,87L124.5,87.5L124.5,88L125.5,87.5L127,88L128.5,88L130,89L131,90L132,90L132.5,90L133,90.5L133,91.5L133.5,92L133,93.5L132.5,94.5L131,95.5L130.5,96.5L130,97.5L129.5,98L129.5,100L129.5,101L129,102L129,103.5L128,104.5L127.5,105.5L127,106L126.5,106.5L126,106.5L124.5,107L123.5,107L122.5,107.5L121.5,108L121,109L120.5,109.5L121,110L120.5,111.5L120,112L119,113.5L118,114.5L117.5,115L117,115.5L116.5,116L116,117L115,117.5L114.5,117L114,117L113,117L112.5,117L112,116.5L111.5,117L113,117.5L112.5,118.5L113.5,118.5L113.5,119L112.5,120.5L111,121L109,121L108,121L108.5,121.5L108,122L108.5,122.5L108,123L107,123L106,122.5L105.5,123L106,124L106.5,124L107,124.5L106.5,124.5L105.5,125L105.5,126.5L104.5,126.5L103.5,127.5L104.5,128.5L105,128.5L105,129.5L104,130L103,131L102.5,131.5L102,131.5L102.5,132.5L103,133L102.5,133L101.5,133.5L100.5,133.5L100.5,134.5L100,134.5L99,134.5L98,133.5L96.5,133L96.5,132.5L96.5,132L96,131.5L96,130L96.5,129L97.5,128L96,128L97,127L97.5,125.5L98.5,126L98.5,124L98,124L98,125L97.5,125L97.5,123.5L98,122L98.5,121L98,120.5L98,119.5L98.5,119.5L99,118L99.5,116.5L100,115L99.5,113.5L100,113L100,112L100.5,110.5L100.5,109L101,107L101,105L101,103.5L101,102L100,101.5L98,100.5L96.5,99.5L95.5,99L95.5,98L94.5,96.5L94,95L93,93L92.5,92.5L92.5,92L91.5,91.5L91,91L91.5,90.5L91,90L91,89L92,88.5L92.5,88L92,87.5L92,88L91,87.5L91.5,87.5L91.5,86.5L91.5,85.5L92,85L92.5,84.5L93,84L93.5,84L93.5,83.5L93.5,83L94,83L94.5,82.5L94.5,82L94.5,81L94.5,80.5L94.5,80L94.5,79.5L94,79L93.5,78.5L93.5,78L94,78L93.5,78L93.5,77.5L93,77.5L92.5,77.5L92,78L91.5,78L92,78.5L91.5,79L91,78.5L90.5,78.5L90.5,78L90,78L89.5,78L89,78L88.5,77.5L89,77.5L89,77L88.5,77L88,77L88,76.5L87.5,76.5L87.5,77L87,76.5L87,76L87,75.5L86.5,75.5L87,75.5L86.5,75L86,74.5L85.5,74L85,73.5L85.5,73.5L85,73.5L84.5,73.5L84,73.5L83.5,73L83,73L82.5,73L82,73L81.5,72.5L81,72L80,71.5L79.5,71L78.5,70.5L78,71L77.5,71L77,71L76.5,71L75.5,71L75,70.5L74,70.5L73,70L72.5,69.5L72,69L71.5,69L70.5,69L70.5,68.5L69.5,68L69,67.5L68.5,67L69,67L69,66.5L69,66L69,65.5L68.5,65L68.5,64.5L67.5,64L66.5,63L66,62.5L65.5,62L65.5,61.5L65,61L64.5,60.5L64,60L63.5,60L63,59.5L62.5,59L62,58L62,57.5L62,57L61.5,56.5L61,57L60.5,56.5L60.5,57.5L60.5,58L61,58.5L61.5,59L62,59.5L62.5,60.5L63.5,61L63.5,62L64,62.5L64,63.5L64.5,63.5L65,64L65.5,64.5L65,64.5L64.5,64.5L64.5,64L64,63.5L63.5,63L63,63L63,62.5L62.5,62L62,61.5L61.5,61L60.5,60.5L60,60L60.5,60L61,60L61,59.5L60.5,59L60,58.5L59.5,58L59,57.5L58.5,56.5L58.5,56L58,55.5L57.5,55L57,54.5L56.5,54.5L56,54L55.5,54L55,54L55,53.5L54,52.5L53.5,51.5L53.5,51L53,51L52.5,50L52,49L51.5,48.5L52,48L52,47L51.5,46.5L52,45.5L52,44L52,43L51.5,42L51.5,41.5L53,41.5L53.5,42.5L53.5,41.5L53,41L51,40L50.5,39.5L49,39L48.5,38.5L48.5,38L47.5,37.5L47,36.5L46,36L46,35.5L45.5,35L45,35L44.5,34L43.5,33.5L43,32.5L42,32.5L40.5,32.5L39.5,32L37.5,31L36.5,31L35,30.5L34,31L32,30.5L31,30L30,30L30,31L29.5,31L28.5,31L28,31.5L27,31.5L26.5,31L27,30L28,30L28,29.5L26.5,30L26,31L24.5,31.5L25.5,32L24.5,32.5L23.5,33L22.5,33.5L21,34L20.5,34.5L19.5,35L19,35L18,35L17,35.5L16.5,35.5L15,36L14.5,36L15.5,35.5L16.5,35L17.5,34.5L18.5,34.5L19,34L20.5,33.5L21.5,33L21.5,32.5L22,32L21,32L20.5,32L20,32L19.5,32L19,32L19,31.5L18,32L17.5,32L17.5,31.5L17.5,31L17,31L15.5,31L15,30.5L14.5,30.5L14.5,30L13.5,29.5L14,29L14.5,28.5L15,28L16,28L16.5,28L17,27.5L18,27.5L18.5,27.5L18.5,27L18,27L18.5,26.5L18,26.5L17,26.5L16.5,27L16,26.5L14.5,27L13.5,26.5L13,26L12,25.5L13,25.5L15,25L16,25.5L17.5,25L17,24.5L16,24.5L15,24L14.5,23.5L13,23L13.5,22.5L15,22.5L16.5,22.5L16.5,22L17.5,21.5L18.5,21.5L20,21L21,21L22.5,20.5L23.5,20.5L24.5,21L25,21L26.5,21L27.5,21.5L28.5,21L30.5,21.5L32.5,21.5L33,21.5L34,21.5L35.5,22L36.5,22L38,22L39.5,22.5L40.5,22.5L41.5,22.5L42.5,22L44,22L45.5,22L46.5,21.5L47.5,22L48,21.5L48.5,21.5L49,21.5L50.5,22L51.5,21.5L52,22L53,22L54.5,22L55.5,22.5L58,22.5L59,23L60,22.5L61,23L60,23.5L61.5,24L64,23.5L65,23.5L66,24L67,23.5L66,23L66.5,23L67.5,23L68.5,23L69,23L70,23.5L71,23.5L72.5,24L74,23.5L75.5,23.5L75,23L76,23L77.5,23.5L77.5,24L78,23.5L78.5,23.5L79,22.5L78,22L77,21.5L77,20.5L78.5,20L79.5,20L80.5,20.5L81.5,21.5L81,22ZM61,19L60.5,19.5L62.5,19L64,19.5L65,19L65.5,19.5L66.5,20L67,20L66,19L67,19L68,19L69,19.5L69.5,20L70,21L71.5,21L73,21.5L73,22L71.5,22L72,22.5L71.5,23L70,22.5L68.5,22.5L67.5,22.5L65.5,23L63,23L62,23L61.5,22.5L60,22.5L59,22.5L58,21.5L58.5,21.5L60,21.5L61.5,21.5L62.5,21.5L61,21L59,21L57.5,21L57,21L59,20.5L58,20.5L56,20.5L57,19.5L57.5,19L60,18.5ZM70,18.5L69,19L67.5,18.5L68,18.5L69,18.5ZM95.5,19L95.5,19L94.5,19L93.5,19L92.5,19L91.5,18.5L92,18.5L94,18.5ZM86,19L87,19.5L87.5,18.5L90,18.5L91.5,19L91.5,20L93,19.5L94,19L96,19.5L97.5,20.5L99,20.5L100,21L102.5,21L103,21.5L104,22.5L102.5,23L104.5,23.5L106,23.5L107,24.5L108.5,24.5L108.5,25L107,26.5L105.5,26L104,25L103,25.5L104,26L105,26.5L105.5,27L106,27.5L106,28.5L104.5,28L102.5,27.5L103.5,28L104.5,28.5L104.5,29L102,28.5L100.5,28L99,27.5L99.5,27.5L98,27L97,26.5L97,27L94,27L93.5,26.5L94,26L95.5,26L97.5,26L97.5,25.5L97.5,25L99,24L98.5,24L98,23.5L97,23L95,22.5L95.5,22.5L94.5,22L94,22L93,21.5L92.5,22L91,22L87.5,21.5L85.5,21.5L84,21.5L83.5,21L84.5,20.5L83,20.5L83,19.5L83.5,19L84.5,18.5L87,18ZM73.5,18L74.5,18.5L76.5,18.5L75.5,19L77,19.5L77,20L75.5,20.5L74.5,20.5L74,20L71.5,19.5L71.5,19L73.5,19L72.5,18.5ZM296,19L294.5,19L292.5,18.5L293.5,18.5L294.5,18L295.5,18.5ZM80,19L79,20L78,20L77.5,19L77.5,18.5L78,18L79,18L81,18L82.5,18L81,19ZM55,20.5L53,21L52.5,20.5L50.5,20L50.5,19.5L51.5,19L52,18.5L51,18L54.5,17.5L55.5,18L58,18L59,18L60,18.5L58.5,19L56.5,19.5L55,20ZM302.5,17L301.5,17.5L300,17.5L298,17L298.5,16.5L300,17ZM79.5,17L79,17.5L78,17.5L77,17L77.5,17L78.5,16.5L79.5,17ZM297,16.5L296.5,17.5L293,17.5L291.5,17.5L290,17L290.5,16.5L291.5,16L294,16ZM75.5,15.5L76,16.5L75.5,17L74,17L73,17L73,16.5L71.5,16.5L71.5,16L72.5,16L74,15.5L75,15.5ZM66.5,16L67,16.5L67.5,16L68.5,16.5L68,17L65,17.5L63,17.5L61.5,17.5L63,17L59,17L58,17L59,16L60,16L62.5,16L64,16.5L65.5,16.5L64.5,16L65,15.5L66,15.5ZM217.5,21L217,21L214,21L213.5,20.5L212,20.5L212,20L213,19.5L213,19L214.5,18.5L214,18.5L216,17.5L215.5,17L217.5,16.5L220.5,16L224,16L225.5,15.5L227,15.5L227.5,15.5L227,16L224,16.5L221,17L218.5,18L217,18.5L215.5,19.5L215.5,20.5ZM78.5,15L79.5,15.5L81.5,15.5L82.5,16L82,16L83,16.5L83.5,16.5L85,16.5L86.5,16.5L87.5,16.5L89.5,16.5L91,16.5L92,17L92.5,17L91.5,17.5L90.5,17.5L89,17.5L86.5,17.5L84.5,17.5L83,17.5L81,17.5L80.5,17L80.5,16.5L79.5,16L77.5,16L76.5,15.5L77,15ZM59,14.5L59,15.5L58.5,16L57.5,16L56,16L54.5,16.5L53,16L54.5,15.5L56.5,15L58,15ZM262.5,15.5L262.5,16L263.5,15.5L266,15.5L268.5,16L269,16.5L269,17L268,17L265.5,17.5L264.5,18L266,18L267,18L268,18L268.5,18.5L269,18.5L270.5,18.5L273,18.5L273.5,19L277.5,19L277.5,18.5L279,18.5L280.5,18.5L282,19L282.5,19.5L282,20L283,20.5L284.5,21L285.5,20L287,20.5L288.5,20L290.5,20.5L291,20L292.5,20.5L292,19.5L293,19L301,19.5L302,20L304.5,21L308,21L310,21L310.5,21.5L310.5,22L311.5,22L313,22L314.5,22L316,22L318,22L319.5,23L320.5,22.5L320,22L320.5,21.5L323,22L325,22L327.5,22L329,22.5L329,26.5L328,26.5L326.5,26.5L327.5,27L328,28L328.5,28.5L326.5,28.5L324,29L323,29.5L322,30L320.5,30.5L320,31L319,30.5L316.5,31L316,30.5L315,31L314,31L313.5,31.5L312.5,32.5L312.5,33L313.5,33L313.5,34.5L312.5,34.5L312.5,35.5L311,36L311,37L309.5,37L309,38L308,39L307.5,38.5L307,37L306.5,35L307,34L308,33L309.5,32.5L311,31.5L312.5,30.5L314,30L315,28.5L313.5,28.5L313,29.5L311,30.5L310,29L308,29.5L305.5,31L306.5,31.5L304,32L303,32L303,31.5L301.5,31L300.5,31.5L297.5,31.5L294.5,31.5L291.5,33.5L288,35.5L289.5,35.5L290,36.5L291,36.5L291.5,36L292.5,36L294,37L294,38L293,39L293,40L292.5,41.5L291,42.5L291,43.5L289.5,44.5L288.5,45.5L288,46L286.5,46.5L286,46.5L285.5,46L284.5,46.5L284,47L283.5,47.5L283,47.5L283,48L282.5,48.5L282,49L281.5,49L281,49.5L281,50L281.5,50L282,50.5L282.5,51.5L283,52L283,53L282.5,53.5L282,53.5L281,54L280,54L280,53.5L280.5,53L280,52L280.5,52L280,51L279.5,51L279,51L278.5,51L279,50.5L279,50L279,49.5L278.5,49.5L278,49L277,49.5L276.5,50L275.5,50L276,49.5L275.5,49.5L276.5,48.5L276,48L275,48.5L274,49L273.5,49.5L272.5,50L272,50L272.5,51L273.5,51.5L274,51.5L275,51L276,51.5L276.5,51.5L276.5,52L275.5,52L275,52.5L274,53L273.5,53.5L274.5,54L275,55L275.5,56L276,56.5L276,57.5L275.5,57.5L275.5,58L276,58.5L276,59L276,60L275.5,60L274.5,61L274,62L273,63L272,64L270.5,64.5L269.5,65L269,65L268.5,65L268,65.5L267,66L266,66L265.5,67L265,67L265,66.5L265,66L264,65.5L263.5,66L262,66.5L261.5,67.5L261.5,68L262,69L263,70.5L263.5,71L264,71.5L264.5,73L264.5,75L263.5,75.5L262.5,76L262,77L261,77.5L260.5,77L260.5,76.5L260,76L259.5,76L259,75.5L258.5,74.5L257.5,74L257,74L257,73.5L256,73.5L256,74.5L255.5,75.5L255.5,76.5L255.5,77L256,77L256.5,78.5L257,79L257.5,79.5L258,80L258.5,80L259,80.5L259,81.5L259,82.5L259.5,83L260,84.5L259.5,84.5L258.5,83.5L257.5,83L257.5,82.5L256.5,82L256.5,81L256.5,80.5L256.5,80L256,79.5L256,79L255.5,79L255,78.5L254.5,78.5L254.5,78L254.5,77.5L255,76.5L254.5,76L255,75L254.5,74.5L255,73.5L254.5,73L254,72L254,71L253.5,70L253,70.5L252,71L251.5,71L251,71L251,69.5L251,69L250,68L250.5,67.5L250,67.5L249,66.5L249,66L249,65.5L248.5,65.5L248.5,64.5L247.5,64.5L247.5,65L247,65.5L246.5,65.5L246,65.5L245.5,65.5L244,66L244.5,66.5L244,67L242.5,67.5L241.5,69L241,69.5L240,70.5L239.5,70.5L238.5,71L238,71.5L238,73.5L238,74.5L238,76L237.5,76L237,77L236.5,77.5L236,78L235.5,78L235,77.5L234.5,76L234,75L233.5,74.5L233,74L233,72.5L233,72L232,71L231.5,69L231.5,68L231.5,67L231,66L230,66.5L229,66.5L228,65.5L228.5,65L228,64.5L227,64L226.5,63.5L226,63L225.5,62.5L224,62.5L222.5,62.5L221,62.5L219.5,62.5L218.5,62L217.5,62L217,61L216.5,60.5L216,61L215,61.5L213.5,61L213,60.5L212,60L211.5,59L210.5,58L210,58L209.5,58L208.5,58L209,58.5L209,59.5L209.5,60L210,60.5L210,61L210.5,61L211,61.5L210.5,62L211,62.5L211.5,63L211,62.5L211.5,62L211.5,61.5L212,62.5L212,63.5L213,63.5L213.5,63.5L214,63.5L215,63L215.5,62.5L216,61.5L216.5,61.5L216.5,62L216.5,63L217,63.5L217.5,63.5L218,64L218.5,64L219,64.5L219,65L219.5,65L219,65.5L219,66L218.5,66L218.5,67L218,67L217.5,67.5L217.5,68L217,68L216.5,68.5L216.5,69L215.5,69.5L215.5,70L215,70L214.5,70L214,70.5L213.5,70.5L212.5,70.5L212.5,71.5L211.5,71.5L210,72L209.5,72.5L209,73L208.5,72.5L208,73L207.5,73.5L207,73.5L206.5,73.5L206,73.5L206,74L205.5,74L205,74L204.5,74L204.5,73.5L204.5,73L204.5,72.5L204,72L204,71.5L204,71L204,70.5L204,70L203.5,70L203.5,69.5L203,69L202.5,68.5L202.5,67.5L201.5,67L200.5,66L200.5,65.5L200.5,65L200,64L199.5,63.5L199,63.5L199,63L199,62.5L198.5,62L198,61.5L197.5,60.5L197,60L196.5,60L196.5,59.5L196.5,59L197,58.5L196.5,59.5L196,60.5L195.5,60L195,59.5L194.5,58.5L195,59.5L195.5,60L196,61.5L196.5,62.5L197.5,63.5L197.5,64.5L198.5,65.5L199,66.5L198.5,66.5L199,67.5L199,68.5L199.5,68.5L200,69L200.5,70L201,71L201.5,71.5L202.5,72.5L203,73L203.5,73.5L204,73.5L204.5,74.5L204,75L204.5,75L205,75.5L205,76L205.5,76L206.5,75.5L207.5,75.5L208.5,75.5L209,75.5L209,75L209.5,75L210,75L210.5,75L211,75L211,74.5L211.5,74.5L211.5,75.5L211.5,76L211,77L210.5,78L210,79.5L209.5,80.5L208.5,81.5L207.5,83L206.5,83.5L205,84.5L204.5,85L203.5,86.5L203,87L202.5,87.5L202,88L201.5,88.5L201.5,89L201,89.5L200.5,89.5L200.5,91.5L201,91.5L201,92L200.5,92.5L201,93L200.5,93L201,94L201.5,94.5L201.5,95L202,95.5L202,96L202,97L202,98.5L202,99.5L201.5,100L201,100.5L200,101L199,101.5L198,102.5L197.5,102.5L197,103.5L196.5,103.5L196.5,104L197,105.5L197.5,105.5L197.5,106.5L197,107L197.5,107.5L197,108L196,108L195,108.5L194.5,109L195,109.5L195,110L194.5,110.5L194.5,111.5L193.5,112.5L193,112.5L193,113L192.5,114L191.5,115L190.5,115.5L190,116L189,116L188.5,116.5L188,116.5L187.5,116.5L186.5,116.5L186,116.5L185.5,116.5L184.5,116.5L184,117L183.5,117L183,117L182.5,117L182,117L182,116.5L181.5,116.5L181.5,116L181.5,115L181.5,114.5L181,113.5L180.5,112.5L180,111.5L179,111L179,110L178.5,109.5L178.5,108.5L178,107L178,106L178,105.5L177.5,105L177,104.5L176.5,103.5L176.5,103L175.5,102L175.5,101L175.5,100.5L175.5,100L176,99L176,98.5L176.5,98L176.5,97.5L177,97L177.5,96.5L177.5,96L177.5,95.5L177,95L177,94.5L176.5,94L177,93.5L177,92.5L176.5,92L176,91L176,90L175,89L174,88L173.5,87.5L173,86.5L173,86L173.5,85L173.5,84.5L174,83.5L174,82.5L173.5,82L173,82L173,81.5L172.5,81.5L172.5,81L172,81.5L171.5,81.5L171,81.5L170.5,81.5L170,81L169.5,80.5L169,80L168.5,80L167.5,80L166.5,80L166,80L164.5,80.5L164,81L163,81L162.5,81L162,81L161.5,81L161,81L159.5,81L159,81L158,81.5L157.5,81.5L157,81L156,80.5L155,80L154.5,79.5L154.5,79L153.5,79L153,78.5L153,78L153,77.5L152.5,77L152,76.5L151.5,76L151.5,75.5L151,75.5L150.5,75L150,74.5L150,74L149.5,73.5L150,73L149.5,72.5L149,72L149.5,72L150,71L150,70.5L150,70L150.5,69L150,68L150,67.5L150,67L150,66.5L149.5,66.5L149.5,66L149.5,65.5L150,65.5L150,65L150,64.5L150.5,64L151,63.5L151.5,63L151.5,62.5L151.5,62L152,61.5L152.5,61L153,60.5L153.5,60L154.5,60L155,59L155.5,59L156.5,58L156,57L156.5,56.5L156.5,56L157,55L158,55L158.5,54.5L159.5,53.5L159.5,53L160.5,53L161,53.5L161.5,53L162.5,53.5L163,53.5L164,53L165,53L165.5,52.5L166.5,52L168,52L169.5,52L170,52L170.5,51.5L171.5,51.5L172,52L172.5,52L173.5,51.5L174.5,51.5L174.5,52L175,51.5L175,52L174.5,52.5L175,53.5L174,54L174.5,54.5L175,54.5L175,55L175.5,55.5L176.5,55.5L177,55.5L177.5,55.5L179,56L179.5,57L180,57L181.5,57.5L182.5,58L183,57.5L183.5,57L183,56.5L183.5,56L184,55.5L184.5,55.5L186,55.5L186,56L186.5,56L187,56.5L187.5,56.5L188,56.5L189,56.5L190,57L191,57L191.5,57.5L192,57L192.5,57L193,56.5L194,57.5L194.5,57L195,57L196,57.5L196,57L196.5,56.5L197,55.5L197.5,54.5L198,54L197.5,53L198,53L197.5,52.5L198,52L197.5,52L196.5,52L196,52.5L194.5,52.5L194,52L193,52L192.5,52.5L192,52.5L191,52L190,52L189.5,51L189,50.5L189.5,50L189,49.5L190,48.5L191.5,48.5L191.5,48L193.5,48L194.5,47.5L195.5,47L197,47L198.5,48L200,48L201,48L202,48L203,47.5L203,47L203,46.5L202,46.5L201.5,46L200,45L199,45L198.5,44.5L199,44L200,43.5L199.5,43L200.5,42.5L200,42.5L199,42.5L198.5,43L197.5,43L197,43.5L197,44L197.5,44L198.5,44L198,44.5L197,44.5L196,45L195.5,45L195.5,44.5L194.5,44L195.5,43.5L194,43.5L194,43L193,43L192.5,43.5L192,44.5L191.5,44.5L191,45.5L190.5,46L190,46.5L190.5,47.5L191.5,48L191,48L190,48.5L189,49L188.5,48.5L188,48.5L187.5,48L186.5,48.5L187,49L186.5,49L186,48.5L185.5,49L186,49.5L186.5,50L186,50L186.5,50.5L187,50.5L187,51L186,51L186.5,51.5L186,51.5L186,52.5L185.5,52.5L184.5,52L184.5,51L184,50.5L184,50L183.5,49.5L183,49.5L183,49L182.5,49L182.5,48.5L182.5,47.5L183,47.5L182.5,47.5L182,47L181,46.5L180.5,46L179.5,46L179,45L178.5,44.5L178,44.5L177.5,44.5L177.5,44L177,44L176,44L176.5,44.5L176,45L176.5,45.5L177.5,46L178,46.5L179,47.5L179.5,47.5L180.5,48L181,48L181.5,48.5L182,49L181.5,49L181,49L180.5,48.5L180,49L180.5,49.5L180.5,50L180,50L179.5,51L179.5,50.5L179.5,50L179.5,49.5L179,49L178.5,49L178.5,48.5L178,48.5L177.5,48L176.5,48L176,47.5L175,47L174.5,46.5L174.5,45.5L174,45.5L173,45L172.5,45L172,45.5L171,46L169,46L168,46L167.5,47L168,47.5L167,48L165.5,48.5L165,49L164.5,49.5L165,50L164.5,50.5L164.5,51L163.5,51.5L163,52L162,52L161,52L160.5,52.5L160,52.5L159.5,52.5L159,52L158,51.5L158,52L157.5,52L157,52L157,51L157,50.5L156.5,50.5L156.5,50L156.5,49.5L157,49.5L157,49L157,48.5L157,48L157,47.5L157,46.5L156.5,46.5L157.5,45.5L159,46L160,46L161,46L162,46L163.5,46L163.5,45.5L164,43.5L163,42.5L162.5,42L161,42L161,41L162,41L163.5,41L163,40L164,40.5L166,40L166.5,39L167.5,39L168,38.5L168.5,38.5L169.5,37L170.5,36.5L171.5,36.5L172,36.5L172.5,36.5L173,36.5L173,36L173,35.5L172.5,35L172.5,34L172.5,33.5L173,33.5L173.5,33.5L174,33L174.5,33.5L174.5,34L175,34L174.5,34.5L174,35.5L175,36.5L176,36L176.5,36L177.5,36L178,36.5L178.5,36L180,36L181,35.5L182,35.5L182,36L183,36L183,35.5L184.5,35L184,34.5L184,33.5L184.5,33L185.5,33L186,33.5L187,33.5L187,33L187.5,32.5L187,32.5L186.5,32L186.5,31.5L187.5,31.5L188.5,31L189.5,31.5L190.5,31.5L191.5,31L190.5,30.5L189,30.5L187.5,31L186,31L185.5,30.5L184.5,30L184.5,29.5L184,28.5L184.5,28L185.5,27.5L187.5,26.5L188,26L187,25.5L185,25.5L184.5,26L184.5,27L183,27.5L181.5,28.5L180.5,29.5L181,30L182,30.5L181.5,32L180.5,32L180,33.5L179.5,34.5L178.5,34.5L178,35L177,35L176.5,34L175.5,33L175,32L174.5,31.5L172.5,32.5L171.5,32.5L170,32L170,31L169.5,29L170.5,28.5L173,27.5L174.5,26.5L176.5,25.5L178.5,23.5L180,23L182.5,22L184.5,21.5L186,21.5L187.5,21L189,21L190.5,20.5L193.5,21.5L192.5,21.5L193.5,22L194.5,22L196,22.5L198.5,22.5L201.5,23.5L202.5,24.5L201.5,25L200,25.5L196,24.5L195,25L196.5,25.5L197,27L198,27L198.5,27.5L199,27L198.5,26.5L199,26L201,26.5L202,26.5L201,26L203.5,25L204,25L205,25.5L205.5,24.5L205,24L205.5,23.5L204.5,23L207,23.5L207.5,24L206.5,24.5L207,24.5L208.5,24.5L209,24L211,23.5L214,22.5L214.5,23L213.5,23.5L215,23.5L215.5,23L217,23L218.5,22.5L219.5,23.5L220.5,22.5L219.5,22L220,22L223,22L224,22.5L227.5,23.5L228,23L227,22.5L226,22L226.5,22L226,21L227.5,20L228,19L228.5,19L231,19L231.5,19.5L230.5,20.5L231,20.5L231.5,21.5L231,22.5L232,23L231.5,24L230,25L231,25L231.5,25L232.5,24.5L232.5,24L233.5,23.5L233,23L233.5,22.5L232.5,22.5L232,22L233,21L231.5,20.5L233,20L233,19L233.5,19L234,19.5L233.5,20.5L234.5,20.5L234,20L235.5,19.5L237.5,19.5L239.5,20L238.5,19.5L238.5,18.5L240,18L242,18L244,18L243.5,17.5L244.5,17L245.5,17L247,16.5L249.5,16.5L250,16L252.5,16L253,16.5L255,16L257,16L257,15.5L258,15L260,14.5L261.5,15L260.5,15ZM209.5,48L210,48.5L210.5,48.5L211,49L210,49.5L210,50L209.5,50.5L210,51L210.5,51.5L211.5,52L212.5,52L214,52L214,51.5L214,51L214,50L213.5,49.5L213.5,49L213,49L213,48L214,48.5L215,48L214,47.5L214,47L213,47.5L213,48L213,47.5L213,47L213,46.5L212,46L211.5,45.5L211,45L211.5,45L212,44.5L212.5,44L213.5,44L213.5,43.5L213.5,43L212.5,43L211.5,42.5L210.5,43L209.5,43.5L208.5,44L207.5,45L208.5,45.5L208.5,46.5L209.5,47.5ZM79.5,15L79,15L77.5,15L77,14.5L79,14.5L79.5,14.5ZM64.5,14.5L63,15L61.5,14.5L62.5,14.5L63.5,14.5L65,14.5ZM187.5,14.5L185.5,15L184,14.5L184.5,14.5L184,14L186,14.5ZM65,14L64,14L62.5,14L63.5,13.5L64,13.5ZM77.5,14.5L76.5,14.5L75.5,14.5L75,14L75,13.5L76.5,13.5L77,13.5L78,14ZM74,14L74,14.5L72.5,14.5L71,14L69,14L70,14L69,13.5L69,13L70.5,13.5L73,13.5ZM260.5,14L255.5,14.5L257.5,13.5L258,13L258.5,13L261,14ZM181.5,13L184.5,13.5L182.5,14L182,14.5L181,14.5L180.5,15.5L179.5,15.5L177.5,15L178.5,14.5L177,14.5L175,13.5L174.5,13L177,12.5L177.5,13L179,13L179,12.5L180.5,12.5ZM188,12L190,12.5L188.5,13L186,13L183.5,13L183,12.5L182,12.5L181,12.5L183.5,12L185,12.5L186,12ZM211.5,12L210.5,12L209.5,12.5L208.5,12.5L207.5,12.5L208,12L206,12L207.5,12L209,12L209.5,12L210.5,12L212,12ZM256,13.5L254,13.5L251.5,13.5L250,13L249.5,12.5L248,12.5L250.5,11.5L252.5,11.5L254,12L256.5,13ZM85.5,13L87,13L85.5,13.5L84,14L82.5,14L80.5,14L79.5,13.5L80,13L78.5,13L77.5,13L77,12.5L77.5,12L78,12L79,11.5L78.5,11.5L81,11.5L82,12L83.5,12L85,12.5ZM102.5,10L105,10L107,10L108.5,10.5L106.5,11L104,11L103.5,11L105.5,11L103,12L101.5,12L100,13L98.5,13L97.5,13L95,13L96,13.5L95.5,13.5L96.5,14L95.5,14L94,14.5L93.5,15L92.5,15.5L94,15.5L91.5,16L89,16L86.5,16L85,16L83.5,16L83.5,15.5L85,15L84.5,14.5L85,14.5L87.5,15L86.5,14L85,14L85.5,13.5L87,13.5L87.5,13L86,13L86,12.5L88.5,12.5L89,12.5L90.5,12L88.5,12L85,12L83.5,12L83,11.5L82,11L81.5,11L83,10.5L84,10.5L86,10.5L87,10L88,10L89,10.5L90,10L91,10L92.5,9.5L95.5,9.5L96,10L98.5,9.5L100.5,9.5ZM140.5,9.5L146,10L144.5,10.5L141,10.5L136,10.5L136.5,10.5L139.5,10.5L142.5,11L144,10.5L145,11L144,11.5L146,11L150.5,11L153.5,11L154,11.5L150,12L149.5,12.5L146.5,12.5L149,12.5L148,13L147,13.5L147,14.5L148,15.5L146.5,15.5L145,15.5L147,16L147,17L146,17L147.5,18L145.5,18L146.5,18L146,18.5L145,18.5L143.5,18.5L144.5,19.5L143,19.5L142.5,19.5L143.5,20L145,20.5L145,21L143.5,21.5L143,21L141.5,20.5L142,21L141,21.5L143.5,21.5L144.5,21.5L142,22.5L139.5,23L137,23.5L136,23.5L135,24L134,24.5L132,25.5L131,25.5L130,25.5L128.5,26L128,26.5L128,27L127.5,27.5L126,28.5L126.5,29L126,30L125.5,30.5L124,31L123,30L121,30L120,29.5L119.5,28.5L118,27.5L117.5,27L117.5,26L116,25.5L116.5,24.5L116,24.5L116.5,23L118,23L118.5,22.5L118.5,22L117.5,22L117,22L116.5,22.5L115,22L115,21.5L115.5,21L116.5,21L118,21L116.5,20.5L116,20.5L115,20.5L114,20L115,19.5L114.5,19L114,18.5L113,17.5L111.5,17L111.5,16.5L109,16L107,16L105,16L102.5,16L101.5,16L100,15.5L102.5,15L104,15L100.5,14.5L98,14.5L98.5,14L102,13.5L105,13L105.5,13L103,12.5L104,12L107,11.5L108.5,11.5L108,11L110,10.5L113,10.5L115.5,10.5L116.5,11L119,10.5L121.5,10.5L122.5,11L124.5,11L122.5,10.5L122.5,10L125.5,9.5L128.5,9.5L130,9.5L133,9.5Z","ax":0.91111,"bx":165,"ay":-0.91111,"by":85.478}}
'@

try { $W = [Windows.Markup.XamlReader]::Parse($Xaml) } catch { Show-Fatal "The window could not be built: $($_.Exception.Message)"; exit 1 }
$U = @{}
foreach ($n in ([regex]::Matches($Xaml, 'x:Name="(\w+)"') | ForEach-Object { $_.Groups[1].Value })) { $U[$n] = $W.FindName($n) }
$U.VerText.Text = $GuiVersion; $W.Title = "XP12 Forest Tweak $GuiVersion"
# 1.7.1: XP12_ForestTweak.ico (forest.ico in older versions). Read into memory: a file opened by the window could not be
# replaced by an update while the window is open (setup code 5, "DeleteFile failed; code 32").
$Ico = @(@('XP12_ForestTweak.ico', 'forest.ico') | ForEach-Object { Join-Path $Here $_ } | Where-Object { Test-Path -LiteralPath $_ }) | Select-Object -First 1
if ($Ico) { try { $W.Icon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream(, [IO.File]::ReadAllBytes($Ico))), [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad) } catch { } }

# ---------------------------------------------------------------- always dark (1.7)
$Dark = $true
function Set-DarkTitle($win) {
    # dark title bar (Windows 10 2004+ / 11), via the FdtWin helper compiled together with the tool
    try { if ('FdtWin' -as [type]) { $h = ([Windows.Interop.WindowInteropHelper]::new($win)).Handle; [FdtWin]::DarkTitle($h) } } catch { }
}
function Get-Brush([string]$hex) { $b = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color][Windows.Media.ColorConverter]::ConvertFromString($hex)); $b.Freeze(); return $b }
$Col = @{ Off = (Get-Brush '#2B4A33'); Osm = (Get-Brush '#7FB98A'); Map = (Get-Brush '#3D8F4A'); None = (Get-Brush '#3A444D'); Edge = (Get-Brush '#101316')
          Sh = (Get-Brush '#3D8F4A'); Gf = (Get-Brush '#3A6FA8'); Land = (Get-Brush '#3A444D'); Hover = (Get-Brush '#E6EBEF') }
$U.LegOsm.Fill = $Col.Osm; $U.LegOff.Fill = $Col.Off
# ---------------------------------------------------------------- worker jobs
$script:Job = $null; $script:JobLines = New-Object System.Collections.Generic.List[string]; $script:AskFrom = 0
$script:SessionLog = New-Object System.Text.StringBuilder
$script:State = $null; $script:Busy = $false; $script:LastPage = 'Rec'; $script:PrevVer = $null; $script:ReLater = $false; $script:ManualUpd = $false; $script:Closing = $false; $script:SetupProc = $null

function Clean-Line([string]$t) {
    # console hints that make no sense in the window
    $t = $t -replace '\s*\[Q\] Quit', '' -replace '\s*Type Q and press Enter to close this window\.', ''
    $t = $t -replace 'Check & repair \[4\]', 'Check & repair' -replace 'with \[5\]', 'with Quick switch' -replace '\[5\] (switches|again)', 'Quick switch $1'
    return ($t -replace ' \[[0-9]\](?=[ .,)]|$)', '')
}

function Start-Work([string]$name, [string]$script, $jobArgs, [scriptblock]$done, [switch]$Quiet, [switch]$AutoYes) {
    # one job at a time in the worker runspace; $done gets the result (last output object) or $null
    if ($script:Job) {
        if (-not $script:Job.Quiet -or $script:Job.Name -ne 'plan' -or $Quiet) { return $false }
        try { $script:Job.PS.Stop(); $script:Job.PS.Dispose() } catch { }      # a preview only reads: stop it
        $script:Job = $null; $sync.Mute = $false
        Drain-Log
    }
    $rs.SessionStateProxy.SetVariable('JobArgs', $jobArgs)
    $sync.AutoYes = [bool]$AutoYes; $sync.Prog = $null
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($script)
    $script:Job = @{ Name = $name; PS = $ps; H = $ps.BeginInvoke(); Done = $done; Quiet = [bool]$Quiet }
    if (-not $Quiet) {
        $script:JobLines.Clear(); $script:AskFrom = 0
        $U.BusyTitle.Text = $name; $U.BusyStatus.Text = 'starting ...'; $U.BusyHint.Text = ''; $U.BusyDone.Text = ''
        $U.BusyLog.Text = ''; $U.BusyBar.IsIndeterminate = $true; $U.BtBusyCancel.IsEnabled = $false
        $U.AskRow.Visibility = 'Collapsed'; $script:InlineAsk = $false
        $U.BtBusyCancel.Visibility = 'Visible'; $U.BtBusyBack.Visibility = 'Collapsed'
        Show-Page 'Busy'; Set-NavEnabled $false
    }
    return $true
}

function Complete-Job {
    $j = $script:Job; $ps = $j.PS; $res = $null; $err = $null
    try { $out = $ps.EndInvoke($j.H); if ($out.Count) { $res = $out[$out.Count - 1] } } catch { $err = $_.Exception.InnerException; if (-not $err) { $err = $_.Exception } }
    if (-not $err -and $ps.Streams.Error.Count) { $err = $ps.Streams.Error[0].Exception }
    $stopped = $ps.InvocationStateInfo.State -eq 'Stopped'
    Drain-Log      # last lines still belong to this job
    if ($err -and -not $stopped) { Add-Log "  ERROR: $($err.Message)" }
    $ps.Dispose(); $script:Job = $null; $sync.AutoYes = $false; $sync.Mute = $false; $sync.Prog = $null
    if (-not $j.Quiet) {
        $U.BusyBar.IsIndeterminate = $false; $U.BusyBar.Value = 100; $U.BtBusyCancel.Visibility = 'Collapsed'; $U.BtBusyBack.Visibility = 'Visible'
        $U.BusyStatus.Text = ''
        $bad = $err -or @($script:JobLines | Where-Object { $_ -match '^\s*ERROR:' }).Count
        $U.BusyDone.Text = if ($stopped) { 'Cancelled - next time it picks up where it left off.' } elseif ($bad) { 'Stopped with an error - see above. Details in tool.log.' } else { 'Done.' }
        $U.BusyHint.Text = ''
        Set-NavEnabled $true
    }
    if ($j.Done) { & $j.Done $res $err }
}

function Add-Log([string]$t) {
    $t = Clean-Line $t
    [void]$script:SessionLog.AppendLine($t)
    if ($script:Job -and -not $script:Job.Quiet) { $script:JobLines.Add($t); $U.BusyLog.AppendText($t + "`r`n"); $U.BusyLog.ScrollToEnd() }
}
function Drain-Log { $t = $null; while ($sync.Log.TryDequeue([ref]$t)) { Add-Log $t } }

# common end of every job that changes something: take the new state
$OnState = { param($res, $err) if ($res -and $res.PSObject.Properties['Version']) { Set-State $res } }

# ---------------------------------------------------------------- pages and the bar
$Pages = @{ Lic = 'PgLic'; Load = 'PgLoad'; Rec = 'PgRec'; S1 = 'PgS1'; S2 = 'PgS2'; S3 = 'PgS3'; Sta = 'PgSta'; Act = 'PgAct'; Pf = 'PgPf'; Log = 'PgLog'; Busy = 'PgBusy'; Upd = 'PgUpd' }
$script:Page = 'Load'
function Show-Page([string]$p) {
    foreach ($k in $Pages.Keys) { $U[$Pages[$k]].Visibility = $(if ($k -eq $p) { 'Visible' } else { 'Collapsed' }) }
    $script:Page = $p
    if ($p -eq 'Log') { $U.LogBox.Text = $script:SessionLog.ToString(); $U.LogBox.ScrollToEnd() }
    Update-Bar
}
$script:NavOn = $false
function Set-NavEnabled([bool]$on) {
    $script:NavOn = $on
    foreach ($n in 'NavRec', 'NavS1', 'NavS2', 'NavS3', 'NavSw', 'NavPf', 'NavChk', 'NavLog', 'BtDetails') { $U[$n].IsEnabled = $on }
    Update-Bar
}
function Update-Bar {
    $p = $script:Page
    $lic = $p -eq 'Lic'
    $work = $p -in @('Load', 'Busy', 'Upd')
    foreach ($b in 'BtLicNo', 'BtLicOk') { $U[$b].Visibility = $(if ($lic) { 'Visible' } else { 'Collapsed' }) }
    $norm = -not $lic -and -not $work
    $U.BtRestore.Visibility = $(if ($norm) { 'Visible' } else { 'Collapsed' })
    $U.BtApply.Visibility = $(if ($norm) { 'Visible' } else { 'Collapsed' })
    $U.BtCust.Visibility = $(if ($norm -and $p -eq 'Rec') { 'Visible' } else { 'Collapsed' })
    $U.BtDiscard.Visibility = $(if ($norm -and $p -ne 'Rec') { 'Visible' } else { 'Collapsed' })
    $U.BtApply.Content = $(if ($p -eq 'Rec') { 'Apply recommended' } else { 'Apply' })
    $ready = $script:NavOn -and $null -ne $script:State -and -not $script:XpRunning
    $n = $script:Changes.Count
    $U.BtRestore.IsEnabled = $ready -and ($script:State.N -or $script:State.KnicksOn -or $script:State.Off -or $script:State.Hedges -ne 'default')
    $U.BtDiscard.IsEnabled = $script:NavOn -and $n -gt 0
    $U.BtApply.IsEnabled = $ready -and ($p -eq 'Rec' -or $n -gt 0)
    $U.BtCust.IsEnabled = $script:NavOn
    if ($lic) { $U.BarMsg.Text = 'Please read the license first.'; $U.BarMsg.Foreground = $W.Resources['Mut'] }
    elseif ($work) { $U.BarMsg.Text = '' }
    elseif ($script:XpRunning) { $U.BarMsg.Text = "$([char]0x26A0) Quit X-Plane first - nothing can be changed while it runs."; $U.BarMsg.Foreground = $W.Resources['WarnTxt'] }
    elseif ($p -eq 'Rec') { $U.BarMsg.Text = $script:RecShort; $U.BarMsg.Foreground = $W.Resources['Mut'] }
    else { $U.BarMsg.Text = $(if ($n) { "$n change$(if ($n -ne 1) { 's' }) ready - press Apply" } else { 'No changes - these settings are active.' }); $U.BarMsg.Foreground = $W.Resources['Mut'] }
}

function Fmt2([double]$v) { $v.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }
function Get-SpacingName([double]$x) { switch ($x) { 1.0 { 'As X-Plane' } 0.8 { 'Natural' } 0.7 { 'Dense' } 0.6 { 'Very dense' } default { "custom $(Fmt2 $x)" } } }
function Get-HeightName([double]$h) { switch ($h) { 1.0 { 'Original' } 0.8 { '20 % smaller' } 0.7 { '30 % smaller' } 0.6 { '40 % smaller' } default { "custom $(Fmt2 $h)" } } }
$KeyNames = [ordered]@{ de = 'Germany'; dk = 'Denmark'; bnl = 'Netherlands, Belgium, Luxembourg'; at = 'Austria'; ch = 'Switzerland'; fr = 'France'; gb = 'England and Wales'; cz = 'Czech Republic' }
$IsoKey = @{ DE = 'de'; DK = 'dk'; NL = 'bnl'; BE = 'bnl'; LU = 'bnl'; AT = 'at'; CH = 'ch'; FR = 'fr'; GB = 'gb'; CZ = 'cz'; XS = 'gb' }
# official hedge maps (data files of the tool) -> country key and German states they cover
$MapFileKey = @{ sh = 'de'; ni = 'de'; nrw = 'de'; by = 'de'; bb = 'de'; he = 'de'; th = 'de'; st = 'de'; sl = 'de'; dk = 'dk'; nl = 'bnl'; at = 'at'; fr = 'fr'; gb = 'gb'; cz = 'cz' }
$MapStates = @{ sh = @('SH'); ni = @('NI', 'HB', 'HH'); nrw = @('NW'); by = @('BY'); bb = @('BB'); he = @('HE'); th = @('TH'); st = @('ST'); sl = @('SL') }
$StateNames = @{ SH = 'Schleswig-Holstein'; NI = 'Lower Saxony'; HB = 'Bremen'; HH = 'Hamburg'; NW = 'North Rhine-Westphalia'; HE = 'Hesse'; RP = 'Rhineland-Palatinate'
                 SL = 'Saarland'; BW = 'Baden-Wuerttemberg'; BY = 'Bavaria'; BE = 'Berlin'; BB = 'Brandenburg'; MV = 'Mecklenburg-Vorpommern'; SN = 'Saxony'; ST = 'Saxony-Anhalt'; TH = 'Thuringia' }
# official map of a country (Belgium and Luxembourg share the key with the Netherlands but have no map)
$MapText = @{ DK = 'official map of hedgebanks (diger), whole country'; NL = 'official map of hedges, tree rows and single trees, whole country'
              AT = 'official map of hedges, field copses and single trees, whole country'; FR = 'official hedge map, whole country'
              GB = 'official map of single trees and small woods, England and Wales'
              CZ = 'official map of tree rows, hedges, field copses and single trees, whole country' }
$ContPos = @{ America = @(-95, 40); Europe = @(15, 52); Africa = @(20, 5); Asia = @(95, 48) }

function Add-Row($grid, [string]$k, [string]$v, [bool]$bold = $true) {
    $r = $grid.RowDefinitions.Count; $grid.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
    $a = New-Object Windows.Controls.TextBlock; $a.Text = $k; $a.Margin = '0,2'; $a.Foreground = $W.Resources['Mut']; [Windows.Controls.Grid]::SetRow($a, $r)
    $b = New-Object Windows.Controls.TextBlock; $b.Text = $v; $b.Margin = '0,2'; $b.TextWrapping = 'Wrap'
    if ($bold) { $b.FontWeight = [Windows.FontWeights]::SemiBold }
    [Windows.Controls.Grid]::SetRow($b, $r); [Windows.Controls.Grid]::SetColumn($b, 1)
    [void]$grid.Children.Add($a); [void]$grid.Children.Add($b)
}
function Clear-Grid($grid) { $grid.Children.Clear(); $grid.RowDefinitions.Clear() }
function Add-Line($panel, [string]$t, [string]$color = 'Txt', [double]$size = 12.5) {
    $b = New-Object Windows.Controls.TextBlock; $b.Text = $t; $b.TextWrapping = 'Wrap'; $b.FontSize = $size; $b.Margin = '0,0,0,4'
    $b.Foreground = $W.Resources[$color]; [void]$panel.Children.Add($b)
}

# ---------------------------------------------------------------- what is installed / applied
function Test-HedgeAvail($s) { [bool]($s.HasSh -or @($s.Maps).Count) }
function Get-MapKeys($s) { @(@($s.Maps) | ForEach-Object { $MapFileKey[$_] } | Where-Object { $_ } | Sort-Object -Unique) }
function Get-AvailKeys($s) {
    $k = @(Get-MapKeys $s) + @($s.ProCountries | ForEach-Object { $_.Key })
    @($KeyNames.Keys | Where-Object { $k -contains $_ })
}
function Get-AppliedOn($s) { [bool]($s.KnicksOn -or $s.Hedges -ne 'default') }
function Get-AppliedKeys($s) {
    # countries with hedges now. Tokens of the tool: Pro country keys ('de', 'bnl', ...; 'all'), and 'x<key>' for a
    # country whose official maps are left out (without it the maps of all countries are used, as in 1.6)
    $c = @($s.Countries)
    if (-not (Get-AppliedOn $s)) { return @() }
    $mk = @(Get-MapKeys $s)
    @(Get-AvailKeys $s | Where-Object { if ($mk -contains $_) { $c -notcontains "x$_" } else { $c -contains $_ -or $c -contains 'all' } })
}
function Get-NowText($s) {
    if ($s.Off) { return 'Original (Quick switch) - your tweak is kept' }
    if ($s.N) { "$(Get-SpacingName $s.X), $(Get-HeightName $s.H)" } else { 'original' }
}

# ---------------------------------------------------------------- state from the tool
function Set-State($s) {
    $script:State = $s
    if ($null -eq $script:PrevVer) { $script:PrevVer = [string](Get-GuiCfg).last }
    $U.VerText.Text = $s.Version; $W.Title = "XP12 Forest Tweak $($s.Version)"
    $avail = Test-HedgeAvail $s
    # start page
    Clear-Grid $U.RecGrid
    Add-Row $U.RecGrid 'Forest density' 'Dense - about 2x trees'
    Add-Row $U.RecGrid 'Tree height' '30 % smaller'
    if ($avail) {
        $names = @(Get-AvailKeys $s | ForEach-Object { $KeyNames[$_] })
        Add-Row $U.RecGrid 'Hedges & Knicks' $(if ($names.Count) { "On - $($names -join ', ')" } else { 'On' })
    } else { Add-Row $U.RecGrid 'Hedges & Knicks' 'not available (no hedge map or simHeaven for your scenery)' $false }
    if ($s.GF.Count) { Add-Row $U.RecGrid 'Global Forests v2' 'made denser too' }
    if ($s.FsConts.Count) { Add-Row $U.RecGrid 'Forests from' 'unchanged (step 1)' }
    $notes = @()
    if ($null -ne $s.Veg -and $s.Veg -lt 4) { $notes += "$Bul The vegetation slider in X-Plane is not at maximum - set it to maximum (Settings > Graphics) for the full effect." }
    if ($s.XPVer -and $s.TestedXP -and -not $s.XPVer.StartsWith($s.TestedXP)) { $notes += "$Bul Tested with X-Plane $($s.TestedXP).x, you have $($s.XPVer)." }
    if ($s.Both.Count) { $notes += "$Bul Free X-World and X-WORLD Pro are both on for $($s.Both -join ', ') - Apply offers to turn the free packs off." }
    if ($s.ProOff.Count) { $notes += "$Bul The X-WORLD Pro hedge pack is off in X-Plane - fine, the tool still builds its hedges from it." }
    $notes += "$Bul Quit X-Plane before Apply. Every changed file is backed up; Restore original puts everything back."
    $U.RecNote.Text = $notes -join "`n"
    Set-SettingsFrom $s
    Update-SideNow
    Update-Hints
    # status details
    Clear-Grid $U.StaGrid
    Add-Row $U.StaGrid 'X-Plane' ("$($s.XP)" + $(if ($s.XPVer) { "  ($($s.XPVer))" } else { '' }))
    foreach ($l in $s.Status) {
        $l = Clean-Line $l
        if (-not $l.Trim()) { continue }
        if ($l -match '^\s{2}(\S.{0,21}?)\s*:\s(.*)$') { Add-Row $U.StaGrid $Matches[1].Trim() $Matches[2].Trim() }
        else { Add-Row $U.StaGrid '' $l.Trim() $false }
    }
    Save-GuiCfg @{ last = $s.Version }
    Update-ActionPage
    Update-Running
    Request-Plan
    Request-RecPlan
}

function Update-SideNow {
    $s = $script:State; if (-not $s) { return }
    $U.SideNow.Children.Clear()
    Add-Line $U.SideNow "Forests: $(Get-NowText $s)"
    $on = Get-AppliedOn $s
    $k = @(Get-AppliedKeys $s)
    Add-Line $U.SideNow $(if ($on) { "Hedges & Knicks: on" + $(if ($k.Count) { " ($($k.Count) countr$(if ($k.Count -eq 1) { 'y' } else { 'ies' }))" } else { '' }) } else { 'Hedges & Knicks: off' })
    $sh = if ($s.Pro.Count) { 'simHeaven X-WORLD Pro' } elseif ($s.Free.Count -or $s.HedgeFiles) { 'simHeaven X-World' } else { '' }
    if ($sh) { Add-Line $U.SideNow "$sh $([char]0x2713)" 'Mut' 12 }
    if ($s.GF.Count) { Add-Line $U.SideNow "Global Forests v2 $([char]0x2713)" 'Mut' 12 }
    if (-not $sh -and -not $s.GF.Count) { Add-Line $U.SideNow 'X-Plane default forests' 'Mut' 12 }
    $U.SideXp.Text = $s.XP; $U.SideXp.ToolTip = $s.XP
    $foot = @()
    if ($null -ne $s.Veg -and $s.Veg -lt 4) { $foot += 'Vegetation slider in X-Plane is not at maximum.' }
    $U.SideFoot.Text = $foot -join "`n"
}

function Update-Hints {
    # header: at most two hints, the most important first
    $s = $script:State
    $show = @()
    if ($s) {
        $re = (-not $s.Off) -and (($s.N -and $s.NOld) -or $s.OverlayOld) -and -not $script:ReLater
        $U.TxRe.Text = $(if ($script:PrevVer -and $script:PrevVer -ne $s.Version) { "Updated to $($s.Version) - apply again?" } else { 'Made with an older version - apply again?' })
        $U.TxReset.Text = "An update reset $($s.NReset) forest files"
        $U.TxHint.Text = "Hedges: $($s.Hint -replace ' - run Check & repair.*$', '')"
        if ($s.Off) { $show += 'BnOff' }
        if (-not $s.Off -and $s.N -and $s.NReset) { $show += 'BnReset' }
        if ($re) { $show += 'BnRe' }
        # 1.7.1: new or changed official maps (e.g. a new country after an update): own hint, Build now builds only those tiles
        $nm = @($s.NewMaps | Where-Object { $KeyNames.Contains($_) } | ForEach-Object { $KeyNames[$_] })
        $maps = (-not $s.Off) -and -not $re -and $s.HedgeNew -gt 0 -and $nm.Count -and -not $script:MapsLater
        $U.TxMaps.Text = "New maps: $($nm -join ', ')"
        if ($maps) { $show += 'BnMaps' }
        if ($s.Hint -and -not $re -and -not $maps) { $show += 'BnHint' }
    }
    if ($script:UpdShow) { $show += 'BnUpd' }
    $show = @($show | Select-Object -First 2)
    foreach ($b in 'BnOff', 'BnReset', 'BnRe', 'BnMaps', 'BnHint', 'BnUpd') { $U[$b].Visibility = $(if ($show -contains $b) { 'Visible' } else { 'Collapsed' }) }
    $U.TxOk.Text = $(if ($s -and -not $show.Count) { "$([char]0x25CF) everything up to date" } else { '' })
}

# ---------------------------------------------------------------- maps
$Maps = $MapJson | ConvertFrom-Json
$script:EuShapes = @{}      # ISO -> list of Path
function New-MapPath([string]$data, $fill) {
    $p = New-Object Windows.Shapes.Path
    $p.Data = [Windows.Media.Geometry]::Parse('F1 ' + $data)
    $p.Fill = $fill; $p.Stroke = $Col.Edge; $p.StrokeThickness = 0.8
    return $p
}
function Build-EuMap {
    $U.EuMap.Children.Clear(); $script:EuShapes = @{}
    foreach ($c in $Maps.eu.c) {
        $p = New-MapPath $c.p $Col.None
        $p.Tag = $c.k; $p.ToolTip = $c.n
        $p.Add_MouseEnter({ param($o, $e) Show-EuInfo ([string]$o.Tag) })
        $p.Add_MouseLeave({ Show-EuInfo '' })
        $p.Add_MouseLeftButtonUp({ param($o, $e) Switch-Country ([string]$o.Tag) })
        [void]$U.EuMap.Children.Add($p)
        if (-not $script:EuShapes.ContainsKey($c.k)) { $script:EuShapes[$c.k] = New-Object System.Collections.ArrayList }
        [void]$script:EuShapes[$c.k].Add($p)
    }
    # hatch brush: world map, continents with mixed forest sources
    $hb = New-Object Windows.Media.DrawingBrush
    $hb.TileMode = 'Tile'; $hb.ViewportUnits = 'Absolute'; $hb.Viewport = [Windows.Rect]::new(0, 0, 5, 5)
    $gd = New-Object Windows.Media.GeometryDrawing; $gd.Pen = [Windows.Media.Pen]::new((Get-Brush '#A8E0B0'), 1.6)
    $gd.Geometry = [Windows.Media.Geometry]::Parse('M0,5 L5,0'); $hb.Drawing = $gd
    $script:HatchBrush = $hb
}
function Get-CountryShow([string]$iso) {
    # returns @(brush, clickable, text)
    $s = $script:State
    $name = @($Maps.eu.c | Where-Object { $_.k -eq $iso } | Select-Object -First 1).n
    $key = $IsoKey[$iso]
    $avail = @(Get-AvailKeys $s)
    $mk = @(Get-MapKeys $s)
    # 1.7.1: Scotland has no official map - with X-WORLD Pro its OpenStreetMap hedges (south) go with England and Wales
    if ($iso -eq 'XS') {
        $pc = @($s.ProCountries | Where-Object { $_.Key -eq 'gb' } | Select-Object -First 1)
        if ($pc.Count -and $avail -contains 'gb') {
            $on = $script:SelKeys.Contains('gb')
            return @($(if ($on) { $Col.Osm } else { $Col.Off }), $true, "$name - $(if ($on) { 'on' } else { 'off' }) $Dot OpenStreetMap hedges from simHeaven X-WORLD Pro (south of Scotland), together with England and Wales")
        }
        $key = $null
    }
    if ($key -and $avail -contains $key) {
        $on = $script:SelKeys.Contains($key)
        $what = @()
        if ($key -eq 'de' -and $mk -contains 'de') {
            $have = @(@($s.Maps) | Where-Object { $MapStates.ContainsKey($_) } | ForEach-Object { $MapStates[$_] })
            $miss = @($StateNames.Keys | Where-Object { $have -notcontains $_ } | ForEach-Object { $StateNames[$_] } | Sort-Object)
            $what += "official hedge maps for $($have.Count) of 16 states" + $(if ($miss.Count) { " (none for $($miss -join ', '))" } else { '' })
        }
        $hm = ($mk -contains $key) -and $MapText.ContainsKey($iso)
        if ($hm) { $what += $MapText[$iso] }
        $pc = @($s.ProCountries | Where-Object { $_.Key -eq $key } | Select-Object -First 1)
        if ($pc.Count) { $what += "OpenStreetMap hedges from simHeaven X-WORLD Pro ($($pc[0].Tiles) tiles)" }
        elseif ($s.Free.Count) { $what += 'OpenStreetMap hedges from simHeaven X-World' }
        $br = if (-not $on) { $Col.Off } elseif ($(if ($key -eq 'de') { $mk -contains 'de' } else { $hm })) { $Col.Map } else { $Col.Osm }
        return @($br, $true, "$name - $(if ($on) { 'on' } else { 'off' }) $Dot $($what -join ' + ')")
    }
    if ($s.Free.Count -and -not $s.Pro.Count) { return @($Col.Osm, $false, "$name $Dot OpenStreetMap hedges from simHeaven X-World (free), always with Hedges & Knicks") }
    return @($Col.None, $false, "$name $Dot no hedge data yet")
}
function Update-EuMap {
    $s = $script:State; if (-not $s) { return }
    foreach ($iso in @($script:EuShapes.Keys)) {
        $r = Get-CountryShow $iso
        foreach ($p in $script:EuShapes[$iso]) { $p.Fill = $r[0]; $p.Cursor = $(if ($r[1]) { [Windows.Input.Cursors]::Hand } else { $null }) }
    }
    $U.EuMap.Opacity = $(if ($U.SwHedge.IsChecked) { 1.0 } else { 0.45 })
    Show-EuInfo ''
}
function Show-EuInfo([string]$iso) {
    $s = $script:State; if (-not $s) { return }
    if ($iso) { $U.EuInfo.Text = (Get-CountryShow $iso)[2]; return }
    if (-not $U.SwHedge.IsChecked) { $U.EuInfo.Text = 'Hedges & Knicks is off.'; return }
    $on = @($KeyNames.Keys | Where-Object { $script:SelKeys.Contains($_) } | ForEach-Object { $KeyNames[$_] })
    $U.EuInfo.Text = $(if ($on.Count) { "On: $($on -join ', '). Point at a country for details." } elseif (@(Get-AvailKeys $s).Count) { 'No country chosen - click a green country.' } else { 'Point at a country for details.' })
}
function Switch-Country([string]$iso) {
    if (-not $U.SwHedge.IsChecked -or -not $script:NavOn) { return }
    $r = Get-CountryShow $iso; if (-not $r[1]) { return }
    $key = $IsoKey[$iso]
    if ($script:SelKeys.Contains($key)) { [void]$script:SelKeys.Remove($key) } else { [void]$script:SelKeys.Add($key) }
    Update-EuMap; Show-EuInfo $iso; Request-Plan
}

function Get-ContCells([string]$cont) {
    # 10 degree folders of the simHeaven X-WORLD Pro forest pack of a continent = where the choice applies
    $out = @()
    $d = Join-Path $script:State.XP "Custom Scenery\simHeaven_X-WORLD-Pro_$cont-10-forests\Earth nav data"
    if (Test-Path -LiteralPath $d) {
        foreach ($f in @(Get-ChildItem -LiteralPath $d -Directory)) { if ($f.Name -match '^([+-]\d\d)([+-]\d\d\d)$') { $out += ,@([int]$Matches[1], [int]$Matches[2]) } }
    }
    return ,$out
}
function Build-WorldMap {
    $s = $script:State
    $U.WorldMap.Children.Clear(); $script:ContShapes = @{}
    $w = $Maps.world
    $land = New-MapPath $w.land $Col.Land; $land.Stroke = $null; [void]$U.WorldMap.Children.Add($land)
    foreach ($e in @($s.FsConts)) {
        $cells = Get-ContCells $e.C
        if (-not $cells.Count) { continue }
        $g = New-Object Windows.Media.GeometryGroup
        foreach ($c in $cells) {
            $x0 = $w.ax * $c[1] + $w.bx; $x1 = $w.ax * ($c[1] + 10) + $w.bx
            $y0 = $w.ay * ($c[0] + 10) + $w.by; $y1 = $w.ay * $c[0] + $w.by
            $g.Children.Add([Windows.Media.RectangleGeometry]::new([Windows.Rect]::new($x0, $y0, $x1 - $x0, $y1 - $y0)))
        }
        $p = New-MapPath $w.land $Col.Sh; $p.Stroke = $null; $p.Clip = $g; $p.Tag = $e.C; $p.Cursor = [Windows.Input.Cursors]::Hand
        $p.ToolTip = $e.C
        $p.Add_MouseLeftButtonUp({ param($o, $ev) Switch-Cont ([string]$o.Tag) })
        $p.Add_MouseEnter({ param($o, $ev) Show-FsInfo ([string]$o.Tag) })
        $p.Add_MouseLeave({ Show-FsInfo '' })
        [void]$U.WorldMap.Children.Add($p); $script:ContShapes[$e.C] = $p
        if ($ContPos.ContainsKey($e.C)) {
            $t = New-Object Windows.Controls.TextBlock; $t.Text = $e.C; $t.FontSize = 10; $t.FontWeight = [Windows.FontWeights]::SemiBold; $t.Foreground = [Windows.Media.Brushes]::White; $t.IsHitTestVisible = $false
            [Windows.Controls.Canvas]::SetLeft($t, $w.ax * $ContPos[$e.C][0] + $w.bx - 20); [Windows.Controls.Canvas]::SetTop($t, $w.ay * $ContPos[$e.C][1] + $w.by - 7)
            [void]$U.WorldMap.Children.Add($t)
        }
    }
}
function Update-WorldMap {
    foreach ($k in @($script:ContShapes.Keys)) {
        $v = $script:SelFs[$k]
        $script:ContShapes[$k].Fill = $(if ($v -eq 'gfv2') { $Col.Gf } elseif ($v -eq 'simheaven') { $Col.Sh } else { $script:HatchBrush })
    }
    Show-FsInfo ''
}
function Show-FsInfo([string]$c) {
    if ($c) {
        $v = $script:SelFs[$c]
        $U.FsInfo.Text = $(if ($v -eq 'gfv2') { "$c - Global Forests v2 only." } elseif ($v -eq 'simheaven') { if ($c -ieq 'europe') { "$c - simHeaven forests only." } else { "$c - simHeaven forests, Global Forests v2 in the rest of the tile." } } else { "$c - mixed now (some packs above, some below Global Forests v2)." })
        return
    }
    $U.FsInfo.Text = 'Click a continent to switch. simHeaven: exact outlines from OpenStreetMap, also parks and gardens. Global Forests v2: satellite data, also remote areas.'
}
function Switch-Cont([string]$c) {
    if (-not $script:NavOn) { return }
    $script:SelFs[$c] = $(if ($script:SelFs[$c] -eq 'simheaven') { 'gfv2' } else { 'simheaven' })
    Update-WorldMap; Show-FsInfo $c; Request-Plan
}

# ---------------------------------------------------------------- settings of the steps
$script:Loading = $false
$script:SelKeys = New-Object 'System.Collections.Generic.HashSet[string]'
$script:SelFs = [ordered]@{}
$script:ContShapes = @{}
function Test-FsMap($s) { [bool]($s.FsCur -and $s.GF.Count -and @($s.FsConts).Count) }
function Set-SettingsFrom($s, [switch]$Current) {
    $script:Loading = $true
    $fresh = -not $Current -and -not $s.N -and -not (Get-AppliedOn $s)      # nothing applied yet: recommended values
    $x = if ($s.N) { [double]$s.X } elseif ($fresh) { 0.7 } else { 1.0 }
    $h = if ($s.N) { [double]$s.H } elseif ($fresh) { 0.7 } else { 1.0 }
    $dm = @{ 1.0 = 'D10'; 0.8 = 'D08'; 0.7 = 'D07'; 0.6 = 'D06' }; $hm = @{ 1.0 = 'H10'; 0.8 = 'H08'; 0.7 = 'H07'; 0.6 = 'H06' }
    if ($dm.ContainsKey($x)) { $U[$dm[$x]].IsChecked = $true } else { $U.DOwn.IsChecked = $true; $U.DVal.Text = Fmt2 $x }
    if ($hm.ContainsKey($h)) { $U[$hm[$h]].IsChecked = $true } else { $U.HOwn.IsChecked = $true; $U.HVal.Text = Fmt2 $h }
    # forests from
    $map = Test-FsMap $s
    $U.FsMapRow.Visibility = $(if ($map) { 'Visible' } else { 'Collapsed' })
    $U.FsSub.Visibility = $U.FsMapRow.Visibility
    $U.FsLine.Visibility = $(if ($map) { 'Collapsed' } else { 'Visible' })
    $U.FsLine.Text = if ($s.GF.Count -and ($s.Pro.Count -or $s.Free.Count)) { 'Forests: simHeaven and Global Forests v2 (both are made denser).' }
                     elseif ($s.GF.Count) { 'Forests: Global Forests v2 (detected) - made denser together with the X-Plane forests.' }
                     elseif ($s.Pro.Count) { 'Forests: simHeaven X-WORLD Pro.' } elseif ($s.Free.Count -or $s.HedgeFiles) { 'Forests: simHeaven X-World (free).' }
                     else { 'Forests: X-Plane default forests.' }
    $script:SelFs = [ordered]@{}; foreach ($e in @($s.FsConts)) { $script:SelFs[$e.C] = $e.V }
    if (-not $script:EuShapes.Count) { Build-EuMap }      # also makes the hatch brush the world map uses for "mixed"
    if ($map) { Build-WorldMap; Update-WorldMap }
    # hedges
    $avail = Test-HedgeAvail $s
    $U.SwHedge.IsEnabled = $avail
    $U.SwHedge.IsChecked = $(if (-not $avail) { $false } elseif ($fresh) { $true } else { Get-AppliedOn $s })
    $src = @()
    $mk = @(Get-MapKeys $s)
    if ($mk.Count) { $src += "Official hedge maps: $((@($KeyNames.Keys | Where-Object { $mk -contains $_ } | ForEach-Object { if ($_ -eq 'bnl') { 'Netherlands' } else { $KeyNames[$_] } })) -join ', ')." }
    if ($s.Pro.Count) { $src += 'OpenStreetMap hedges: simHeaven X-WORLD Pro (its flat hedge walls become 3D hedges).' }
    elseif ($s.Free.Count -or $s.HedgeFiles) { $src += 'OpenStreetMap hedges: simHeaven X-World, everywhere it has them.' }
    else { $src += 'Without simHeaven only the official maps are used.' }
    if (-not $avail) { $src = @('Not available: no official hedge map and no simHeaven X-World for your scenery.') }
    $U.HedgeSrc.Text = $src -join "`n"
    # 1.7: trees in towns (only maps with such trees: Great Britain); off unless applied before
    $U.StreetRow.Visibility = $(if (@($s.Maps) -contains 'gb') { 'Visible' } else { 'Collapsed' })
    $U.SwStreet.IsChecked = (-not $fresh) -and (Get-AppliedOn $s) -and (@($s.Countries) -contains 'towns')
    $U.SwStreet.IsEnabled = [bool]$U.SwHedge.IsChecked
    $script:SelKeys.Clear()
    $keys = if ($fresh) { @(Get-AvailKeys $s) } else { @(Get-AppliedKeys $s) }
    if (-not (Get-AppliedOn $s) -and -not $fresh) { $keys = @(Get-AvailKeys $s) }      # off: clicking On takes all countries
    foreach ($k in $keys) { [void]$script:SelKeys.Add($k) }
    $U.SwHedgeTxt.Text = $(if ($U.SwHedge.IsChecked) { 'On' } else { 'Off' })
    Update-EuMap
    $script:Loading = $false
    Request-Plan
}

function Parse-Own([string]$a, [double]$min) {
    $s = $a.Trim().Replace(',', '.').TrimEnd('%').Trim(); $v = 0.0
    if (-not [double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $null }
    if ($v -gt 1.0 -and $v -le 100.0) { $v = $v / 100.0 }
    $v = [Math]::Round($v, 3, [MidpointRounding]::AwayFromZero)
    if ($v -ge $min -and $v -le 1.0) { return $v }
    return $null
}

function Get-Chosen {
    # settings of the steps as @{ Fac; H; Hedges; Countries; UseGf; ForestSrc } or a string with what is wrong
    $s = $script:State
    $fac = if ($U.D10.IsChecked) { 1.0 } elseif ($U.D08.IsChecked) { 0.8 } elseif ($U.D07.IsChecked) { 0.7 } elseif ($U.D06.IsChecked) { 0.6 } else { Parse-Own $U.DVal.Text $s.MinFac }
    if ($null -eq $fac) { return "Forest density: type a spacing from $(Fmt2 $s.MinFac) to 1.0, e.g. 0.65" }
    $h = if ($U.H10.IsChecked) { 1.0 } elseif ($U.H08.IsChecked) { 0.8 } elseif ($U.H07.IsChecked) { 0.7 } elseif ($U.H06.IsChecked) { 0.6 } else { Parse-Own $U.HVal.Text $s.MinHeight }
    if ($null -eq $h) { return "Tree height: type a factor from $(Fmt2 $s.MinHeight) to 1.0, e.g. 0.75" }
    $on = (Test-HedgeAvail $s) -and [bool]$U.SwHedge.IsChecked
    $g = if ($on) { 'Knicks' } else { 'default' }
    $c = @()
    if ($on) {
        $mk = @(Get-MapKeys $s)
        foreach ($k in @(Get-AvailKeys $s)) { if ($script:SelKeys.Contains($k)) { $c += $k } elseif ($mk -contains $k) { $c += "x$k" } }
        if ((@($s.Maps) -contains 'gb') -and $U.SwStreet.IsChecked) { $c += 'towns' }
    }
    $fsv = $null
    if (Test-FsMap $s) {
        $fsv = [ordered]@{}
        foreach ($k in @($script:SelFs.Keys)) { if ($script:SelFs[$k] -in @('simheaven', 'gfv2')) { $fsv[$k] = $script:SelFs[$k] } }
        if (-not $fsv.Count) { $fsv = $null }
    }
    return @{ Fac = [double]$fac; H = [double]$h; Hedges = $g; Countries = @($c); UseGf = [bool]$s.GF.Count; ForestSrc = $fsv }
}

# what Apply will change, in words (side panel, step 3, bar)
$script:Changes = @()
function Get-Changes {
    $s = $script:State; if (-not $s) { return @() }
    $c = Get-Chosen; if ($c -is [string]) { return @($c) }
    $out = @()
    $x0 = if ($s.N) { [double]$s.X } else { 1.0 }; $h0 = if ($s.N) { [double]$s.H } else { 1.0 }
    if ($s.Off) { $out += 'Quick switch: back from original to your tweak' }
    if ($c.Fac -ne $x0) { $out += "Forest density: $(Get-SpacingName $x0) $([char]0x2192) $(Get-SpacingName $c.Fac)" }
    if ($c.H -ne $h0) { $out += "Tree height: $(Get-HeightName $h0) $([char]0x2192) $(Get-HeightName $c.H)" }
    $on0 = Get-AppliedOn $s; $on1 = $c.Hedges -ne 'default'
    if ($on0 -ne $on1) { $out += "Hedges & Knicks: $(if ($on0) { 'on' } else { 'off' }) $([char]0x2192) $(if ($on1) { 'on' } else { 'off' })" }
    if ($on1) {
        $k0 = @(Get-AppliedKeys $s); $k1 = @($c.Countries | Where-Object { $_ -notmatch '^x' -and $_ -ne 'towns' })
        $add = @($k1 | Where-Object { $k0 -notcontains $_ }); $rem = @($k0 | Where-Object { $k1 -notcontains $_ })
        if ($on0 -and $add.Count) { $out += "Hedges: + $((@($add | ForEach-Object { $KeyNames[$_] })) -join ', ')" }
        if ($on0 -and $rem.Count) { $out += "Hedges: - $((@($rem | ForEach-Object { $KeyNames[$_] })) -join ', ')" }
        if ($on0 -and $s.HedgeNew -gt 0 -and -not $add.Count -and -not $rem.Count) { $out += "New maps: $($s.HedgeNew) tile$(if ($s.HedgeNew -ne 1) { 's' }) to build" }
        $t0 = $on0 -and (@($s.Countries) -contains 'towns'); $t1 = @($c.Countries) -contains 'towns'
        if ($t0 -ne $t1) { $out += "Trees in towns: $(if ($t0) { 'on' } else { 'off' }) $([char]0x2192) $(if ($t1) { 'on' } else { 'off' })" }
        if (-not $on0 -and $k1.Count) { $out += "Hedges in: $((@($k1 | ForEach-Object { $KeyNames[$_] })) -join ', ')" }
        if (-not $k1.Count -and -not ($s.Free.Count -and -not $s.Pro.Count)) { $out += 'Hedges: no country chosen' }
    }
    if ($c.ForestSrc) {
        $nm = @{ simheaven = 'simHeaven'; gfv2 = 'Global Forests v2'; mixed = 'mixed' }
        foreach ($e in @($s.FsConts)) { if ($c.ForestSrc.Contains($e.C) -and $c.ForestSrc[$e.C] -ne $e.V) { $out += "Forests $($e.C): $($nm[$e.V]) $([char]0x2192) $($nm[$c.ForestSrc[$e.C]])" } }
    }
    return $out
}
function Update-Changes {
    $script:Changes = @(Get-Changes)
    $U.SideChg.Children.Clear(); $U.ChgList.Children.Clear()
    if ($script:Changes.Count) {
        foreach ($t in $script:Changes) { Add-Line $U.SideChg $t 'Acc' 12; Add-Line $U.ChgList "$Bul  $t" 'Txt' 13 }
    } else {
        Add-Line $U.SideChg 'Nothing - these settings are active.' 'Mut' 12
        Add-Line $U.ChgList 'Nothing to change - these settings are active in X-Plane.' 'Mut' 13
    }
    $U.SwHedgeTxt.Text = $(if ($U.SwHedge.IsChecked) { 'On' } else { 'Off' })
    Update-Bar
}

# live preview: worked out by the tool itself (same numbers as its summary), a moment after the last change
$script:PlanDue = $null; $script:RecPlanDue = $false; $script:RecShort = ''
function Request-Plan { if (-not $script:Loading) { Update-Changes; $script:PlanDue = [DateTime]::Now.AddMilliseconds(400) } }
function Request-RecPlan { $script:RecPlanDue = $true }
$PlanScript = @'
$sync.Mute = $true
try {
    Set-GuiTargets $JobArgs.UseGf
    $p = Invoke-ChooseSettings $xp $targets -PlanOnly -Quick:$JobArgs.Quick -Preset $JobArgs.Preset
    if ($p) { $p | Add-Member -NotePropertyName TimeText -NotePropertyValue (Format-TimeRange $p.Sec) -PassThru | Add-Member -NotePropertyName SizeText -NotePropertyValue $(if ($p.Bytes -ge 1GB) { '{0:N1} GB' -f ($p.Bytes / 1GB) } else { '{0:N0} MB' -f [Math]::Max(1, $p.Bytes / 1MB) }) -PassThru }
} finally { $sync.Mute = $false }
'@
function Format-Plan($p) {
    if (-not $p) { return '' }
    if ($p.Nothing) { return '' }
    $a = @()
    if ($p.Forest) { $a += "$($p.Files) forest files" }
    if ($p.Hedge -and $p.Tiles) { $a += $(if ($p.NewTiles) { "$($p.NewTiles) hedge tiles to build" } else { 'hedge library' }) }
    elseif ($p.Hedge) { $a += 'hedges' }
    if ($p.FsChange) { $a += $(if ($p.FsOff -or $p.FsOn) { "$($p.FsOff + $p.FsOn) simHeaven forest pack$(if ($p.FsOff + $p.FsOn -ne 1) { 's' })" } else { 'order of Global Forests v2' }) }
    return "$($a -join " $Dot ") $Dot $($p.TimeText) $Dot up to $($p.SizeText)"
}

# ---------------------------------------------------------------- profiles (1.7.1)
# <X-Plane>\ForestDensityTweak\profiles.json - same file for the window, the console version and macOS/Linux.
# A profile holds the settings of steps 1 and 2. countries: 'all' (every country with hedges, also ones added
# by later versions) or a list of country keys. forests: continent -> simheaven / gfv2 (empty: as it is).
# The two templates can be changed (saved under their name); Reset brings back their values.
$PfTemplates = @(
    [ordered]@{ name = 'VFR low'; template = 'vfr'; density = 0.7; height = 0.7; hedges = $true; countries = 'all'; towns = $false; forests = [ordered]@{} },
    [ordered]@{ name = 'Airliner'; template = 'airliner'; density = 0.8; height = 1.0; hedges = $false; countries = 'all'; towns = $false; forests = [ordered]@{} })
$script:Pfs = @()
function Get-PfPath { if ($script:State) { Join-Path $script:State.TweakDir 'profiles.json' } else { $null } }
function ConvertTo-Pf($o) {
    $fo = [ordered]@{}
    if ($o.forests) { foreach ($pr in $o.forests.PSObject.Properties) { if ([string]$pr.Value -in @('simheaven', 'gfv2')) { $fo[[string]$pr.Name] = [string]$pr.Value } } }
    if ($o.countries -is [string]) { $c = 'all' } else { $c = [string[]]@(@($o.countries) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    $t = [string]$o.template; if ($t -notin @('vfr', 'airliner')) { $t = '' }
    [ordered]@{ name = ([string]$o.name).Trim(); template = $t; density = [double]$o.density; height = [double]$o.height; hedges = [bool]$o.hedges
                countries = $c; towns = [bool]$o.towns; forests = $fo }
}
function Get-PfJson($p) { ([pscustomobject]$p | ConvertTo-Json -Depth 4 -Compress) }
function Read-Pfs {
    $file = @(); $p = Get-PfPath
    try {
        if ($p -and (Test-Path -LiteralPath $p)) {
            $j = [IO.File]::ReadAllText($p) | ConvertFrom-Json
            $file = @(@($j.profiles) | Where-Object { $_ -and $_.name -and [double]$_.density -gt 0 -and [double]$_.height -gt 0 } | ForEach-Object { ConvertTo-Pf $_ })
        }
    } catch { Add-Log "  profiles.json could not be read: $($_.Exception.Message)" }
    $out = New-Object System.Collections.ArrayList
    foreach ($t in $PfTemplates) { $f = @($file | Where-Object { $_.template -eq $t.template }) | Select-Object -First 1; [void]$out.Add($(if ($f) { $f } else { $t })) }
    foreach ($f in $file) { if (-not $f.template) { [void]$out.Add($f) } }
    return , $out
}
function Write-Pfs($list) {
    $p = Get-PfPath; if (-not $p) { return $false }
    $save = @(foreach ($f in $list) {
        $t = @($PfTemplates | Where-Object { $f.template -and $_.template -eq $f.template }) | Select-Object -First 1
        if (-not $t -or (Get-PfJson $f) -ne (Get-PfJson $t)) { [pscustomobject]$f }      # templates only when changed
    })
    try {
        $o = [ordered]@{ format = 1; app = "XP12 Forest Tweak $GuiVersion"; profiles = $save }
        [IO.File]::WriteAllText($p, ([pscustomobject]$o | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
        return $true
    } catch { Show-Ask "The profiles could not be saved: $($_.Exception.Message)" -Ok | Out-Null; return $false }
}
function Get-PfText($f) {
    $a = @($(if ($f.density -in @(1.0, 0.8, 0.7, 0.6)) { Get-SpacingName $f.density } else { "density $(Fmt2 $f.density)" }))
    $a += $(if ($f.height -eq 1.0) { 'original height' } elseif ($f.height -in @(0.8, 0.7, 0.6)) { Get-HeightName $f.height } else { "height $(Fmt2 $f.height)" })
    if (-not $f.hedges) { $a += 'no hedges' }
    elseif ($f.countries -is [string]) { $a += 'hedges: all countries' }
    elseif (@($f.countries).Count) { $a += "hedges: $((@($f.countries | ForEach-Object { if ($KeyNames.Contains($_)) { $KeyNames[$_] } else { $_ } })) -join ', ')" }
    else { $a += 'hedges: no country' }
    if ($f.hedges -and $f.towns) { $a += 'trees in towns' }
    if ($f.forests.Count) { $a += 'own forest sources' }
    $a -join " $Dot "
}
function Update-PfList([string]$select = '') {
    $script:Pfs = Read-Pfs
    if (-not $select -and $U.PfList.SelectedItem) { $select = $U.PfList.SelectedItem.Tag }
    $U.PfList.Items.Clear()
    foreach ($f in $script:Pfs) {
        $sp = New-Object Windows.Controls.StackPanel; $sp.Tag = $f.name
        $t = New-Object Windows.Controls.TextBlock; $t.Text = $f.name; $t.FontWeight = 'SemiBold'; $t.FontSize = 13; $t.TextTrimming = 'CharacterEllipsis'
        $d = New-Object Windows.Controls.TextBlock; $d.Text = Get-PfText $f; $d.Style = $W.Resources['Small']
        [void]$sp.Children.Add($t); [void]$sp.Children.Add($d)
        [void]$U.PfList.Items.Add($sp)
        if ($f.name -eq $select) { $U.PfList.SelectedItem = $sp }
    }
    if ($null -eq $U.PfList.SelectedItem -and $U.PfList.Items.Count) { $U.PfList.SelectedIndex = 0 }
    Update-PfButtons
}
function Get-PfSel { if ($U.PfList.SelectedItem) { $n = $U.PfList.SelectedItem.Tag; @($script:Pfs | Where-Object { $_.name -eq $n }) | Select-Object -First 1 } }
function Update-PfButtons {
    $f = Get-PfSel
    $U.BtPfLoad.IsEnabled = $script:NavOn -and [bool]$f
    $U.BtPfSave.IsEnabled = $script:NavOn -and $null -ne $script:State
    if ($f -and $f.template) {
        $t = @($PfTemplates | Where-Object { $_.template -eq $f.template })[0]
        $U.BtPfDel.Content = 'Reset'; $U.BtPfDel.IsEnabled = $script:NavOn -and ((Get-PfJson $f) -ne (Get-PfJson $t))
    } else { $U.BtPfDel.Content = 'Delete'; $U.BtPfDel.IsEnabled = $script:NavOn -and [bool]$f }
}
function Import-Pf($f) {
    $s = $script:State; if (-not $s) { return }
    $script:Loading = $true
    $dm = @{ 1.0 = 'D10'; 0.8 = 'D08'; 0.7 = 'D07'; 0.6 = 'D06' }; $hm = @{ 1.0 = 'H10'; 0.8 = 'H08'; 0.7 = 'H07'; 0.6 = 'H06' }
    if ($dm.ContainsKey($f.density)) { $U[$dm[$f.density]].IsChecked = $true } else { $U.DOwn.IsChecked = $true; $U.DVal.Text = Fmt2 $f.density }
    if ($hm.ContainsKey($f.height)) { $U[$hm[$f.height]].IsChecked = $true } else { $U.HOwn.IsChecked = $true; $U.HVal.Text = Fmt2 $f.height }
    $U.SwHedge.IsChecked = (Test-HedgeAvail $s) -and $f.hedges
    $ak = @(Get-AvailKeys $s)
    $script:SelKeys.Clear()
    foreach ($k in $ak) { if ($f.countries -is [string] -or @($f.countries) -contains $k) { [void]$script:SelKeys.Add($k) } }
    $U.SwStreet.IsChecked = [bool]$f.towns; $U.SwStreet.IsEnabled = [bool]$U.SwHedge.IsChecked
    if (Test-FsMap $s) {
        foreach ($k in @($f.forests.Keys)) { if ($script:SelFs.Contains($k)) { $script:SelFs[$k] = $f.forests[$k] } }
        Update-WorldMap
    }
    $U.SwHedgeTxt.Text = $(if ($U.SwHedge.IsChecked) { 'On' } else { 'Off' })
    Update-EuMap
    $script:Loading = $false
    Request-Plan
}
function Save-Pf {
    $c = Get-Chosen
    if ($c -is [string]) { Show-Ask $c -Ok | Out-Null; return }
    $sel = Get-PfSel
    $n = (Show-Ask 'Name of the profile (the same name replaces that profile):' -TextAnswer -Default $(if ($sel) { $sel.name } else { '' })).Trim()
    if (-not $n) { return }
    if ($n.Length -gt 40) { $n = $n.Substring(0, 40).Trim() }
    $s = $script:State
    $on = $c.Hedges -ne 'default'
    $keys = @(Get-AvailKeys $s | Where-Object { $script:SelKeys.Contains($_) })
    $all = $on -and $keys.Count -and $keys.Count -eq @(Get-AvailKeys $s).Count
    $fo = [ordered]@{}; if ($c.ForestSrc) { foreach ($k in @($c.ForestSrc.Keys)) { $fo[$k] = $c.ForestSrc[$k] } }
    $old = @($script:Pfs | Where-Object { $_.name -eq $n }) | Select-Object -First 1
    $new = [ordered]@{ name = $n; template = $(if ($old) { $old.template } else { '' }); density = $c.Fac; height = $c.H; hedges = $on
                       countries = 'all'; towns = $on -and [bool]$U.SwStreet.IsChecked -and (@($s.Maps) -contains 'gb'); forests = $fo }
    if ($on -and -not $all) { $new.countries = [string[]]$keys }
    $list = @(foreach ($f in $script:Pfs) { if ($f.name -eq $n) { $new } else { $f } })
    if (-not $old) { $list += $new }
    if (Write-Pfs $list) { Update-PfList $n; $U.PfMsg.Text = "Saved: $n" }
}
function Remove-Pf {
    $f = Get-PfSel; if (-not $f) { return }
    if ($f.template) {
        if ((Show-Ask "Reset the template $([char]0x201C)$($f.name)$([char]0x201D) to its original values?") -ne 'y') { return }
        $t = @($PfTemplates | Where-Object { $_.template -eq $f.template })[0]
        $list = @(foreach ($x in $script:Pfs) { if ($x.name -eq $f.name) { $t } else { $x } })
        if (Write-Pfs $list) { Update-PfList $t.name; $U.PfMsg.Text = "Reset: $($t.name)" }
        return
    }
    if ((Show-Ask "Delete the profile $([char]0x201C)$($f.name)$([char]0x201D)?") -ne 'y') { return }
    if (Write-Pfs @($script:Pfs | Where-Object { $_.name -ne $f.name })) { Update-PfList; $U.PfMsg.Text = "Deleted: $($f.name)" }
}

# ---------------------------------------------------------------- quick switch / check & repair
$script:ActKind = ''
function Update-ActionPage {
    $s = $script:State; if (-not $s) { return }
    switch ($script:ActKind) {
        'chk' { $U.ActTitle.Text = 'Check & repair'; $U.BtAct.Content = 'Run check'
                $U.ActText.Text = "Checks the backups and the log, removes leftovers and temp files, and finishes or updates the hedge tiles (after an interrupted build or a simHeaven update).`n`nRun it when something looks wrong, or after updating simHeaven."
                $U.ActState.Text = $(if ($s.Hint) { "Hedges: $($s.Hint -replace ' - run Check & repair.*$', '')" } else { '' }) }
        'sw'  { $U.ActTitle.Text = 'Quick switch'
                $U.ActText.Text = "Switches X-Plane between your tweak and the original forests and hedges in a few seconds, without losing your tweak - for example to compare, or to fly a scenery that should not be changed."
                if ($s.Off) { $U.BtAct.Content = 'Switch back to my tweak'; $U.ActState.Text = 'Now: original (your tweak is kept)' }
                else { $U.BtAct.Content = 'Switch to original'; $U.ActState.Text = "Now: forests $(Get-NowText $s)" } }
    }
    if ($script:ActKind -eq 'sw') { $U.BtAct.IsEnabled = -not $script:XpRunning -and ($s.Off -or $s.N -or $s.KnicksOn) } else { $U.BtAct.IsEnabled = -not $script:XpRunning }
}

# ---------------------------------------------------------------- X-Plane running
$script:XpRunning = $false
function Update-Running {
    $script:XpRunning = [bool](Get-Process -Name 'X-Plane' -ErrorAction SilentlyContinue)
    $ok = -not $script:XpRunning -and $null -ne $script:State
    foreach ($b in 'BtReApply', 'BtReset', 'BtHint', 'BtOffBack', 'BtMaps') { $U[$b].IsEnabled = $ok }
    Update-ActionPage
    Update-Bar
}
# ---------------------------------------------------------------- settings file of the window (in ForestDensityTweak)
function Get-GuiCfgPath { if ($script:State) { Join-Path $script:State.TweakDir 'window.json' } else { $null } }
function Get-GuiCfg {
    $p = Get-GuiCfgPath
    try { if ($p -and (Test-Path -LiteralPath $p)) { return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } } catch { }
    return [pscustomobject]@{}
}
function Save-GuiCfg([hashtable]$set) {
    $p = Get-GuiCfgPath; if (-not $p) { return }
    try {
        $c = @{}; $o = Get-GuiCfg; foreach ($pr in $o.PSObject.Properties) { $c[$pr.Name] = $pr.Value }
        foreach ($k in $set.Keys) { $c[$k] = $set[$k] }
        if (-not (Test-Path -LiteralPath (Split-Path -Parent $p))) { return }
        [IO.File]::WriteAllText($p, ($c | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
    } catch { }
}

# ---------------------------------------------------------------- update
function Get-VT([string]$s) { $n = @([regex]::Matches($s, '\d+') | Select-Object -First 3 | ForEach-Object { [int]$_.Value }); while ($n.Count -lt 3) { $n += 0 }; ($n[0] * 1000000 + $n[1] * 1000 + $n[2]) }
$script:Rel = $null; $script:UpdTask = $null
$Installed = Test-Path -LiteralPath (Join-Path $Here 'installed_by_setup.txt')
function Start-UpdCheck {
    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $c = New-Object Net.Http.HttpClient; $c.Timeout = [TimeSpan]::FromSeconds(8)
        $c.DefaultRequestHeaders.Add('User-Agent', 'xp12-forest-tweak')
        $script:UpdTask = $c.GetStringAsync("https://api.github.com/repos/$Repo/releases/latest")
    } catch { $script:UpdTask = $null }
}
function Test-UpdDone([bool]$manual) {
    $t = $script:UpdTask; if (-not $t -or -not $t.IsCompleted) { return }
    $script:UpdTask = $null
    if ($t.IsFaulted -or $t.IsCanceled) { if ($manual) { Show-Ask 'Could not reach GitHub - please try again later.' -Ok | Out-Null }; return }
    try { $r = $t.Result | ConvertFrom-Json } catch { return }
    $tag = [string]$r.tag_name
    if (-not $tag -or (Get-VT $tag) -le (Get-VT $GuiVersion)) { if ($manual) { Show-Ask "You have the latest version ($GuiVersion)." -Ok | Out-Null }; return }
    $script:Rel = $r
    $v = $tag.TrimStart('v', 'V')
    if (-not $manual -and [string](Get-GuiCfg).skip -eq $v) { return }
    $U.TxUpd.Text = "Version $v is available"
    $script:UpdShow = $true; Update-Hints
}

$sync2 = [hashtable]::Synchronized(@{ Step = 0; Pct = 0; Text = ''; Err = $null; Done = $false; File = '' })
$script:UpdPS = $null
$UpdScript = @'
param($url, $file, $size)
try {
    Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $c = New-Object Net.Http.HttpClient; $c.Timeout = [TimeSpan]::FromMinutes(10)
    $c.DefaultRequestHeaders.Add('User-Agent', 'xp12-forest-tweak')
    $resp = $c.GetAsync($url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).Result
    if (-not $resp.IsSuccessStatusCode) { throw "download failed ($([int]$resp.StatusCode))" }
    $in = $resp.Content.ReadAsStreamAsync().Result
    $out = [IO.File]::Create($file)
    try {
        $buf = New-Object byte[] 262144; $got = [long]0
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n); $got += $n
            if ($size -gt 0) { $sync2.Pct = [int](100 * $got / $size) }
            if ($sync2.Cancel) { throw 'cancelled' }
        }
    } finally { $out.Close(); $in.Close() }
    $sync2.Done = $true
} catch { $sync2.Err = $_.Exception.Message }
'@

function Start-Update {
    $r = $script:Rel; if (-not $r) { return }
    $v = ([string]$r.tag_name).TrimStart('v', 'V')
    $want = if ($Installed) { '*_Setup.exe' } else { '*_Windows.zip' }
    $asset = @($r.assets | Where-Object { $_.name -like $want }) | Select-Object -First 1
    $U.UpdTitle.Text = "Updating to $v"; $U.UpdErr.Visibility = 'Collapsed'; $U.UpdBar.Value = 0
    $U.U1a.Text = '... Download'; $U.U2a.Text = '... Check'; $U.U3a.Text = '... Install'
    $U.U2b.Text = ''; $U.U3b.Text = $(if ($Installed) { 'runs the new setup, then starts again' } else { 'replaces the files of the tool, then starts again' })
    $U.UpdNewT.Text = "What's new in $v"
    # only the bullets of the "New in ..." section (not the credits further down)
    $bl = @(([string]$r.body) -split "`r?`n"); $ni = -1
    for ($k = 0; $k -lt $bl.Count; $k++) { if ($bl[$k] -match '^\s*#+\s*New in') { $ni = $k; break } }
    if ($ni -ge 0) { $bl = @($bl[($ni + 1)..($bl.Count - 1)]); $end = 0; while ($end -lt $bl.Count -and $bl[$end] -notmatch '^\s*#') { $end++ }; $bl = @($bl | Select-Object -First $end) }
    $body = ($bl | Where-Object { $_ -match '^\s*[-*] ' } | Select-Object -First 7 | ForEach-Object { ($Bul + '  ') + (($_ -replace '^\s*[-*]\s+', '') -replace '\*\*|`|\[([^\]]+)\]\([^)]+\)', '$1') }) -join "`n"
    $U.UpdNew.Text = $(if ($body) { $body } else { 'See the changelog on GitHub.' })
    $U.BtUpdCancel.IsEnabled = $true; $U.BtUpdCancel.Content = 'Cancel'
    Show-Page 'Upd'; Set-NavEnabled $false
    if (-not $asset -or -not ([string]$asset.digest).StartsWith('sha256:')) { Fail-Update 'This release has no file with a checksum for in-app updates.'; return }
    $script:UpdAsset = $asset
    $U.U1b.Text = "$($asset.name) $Dot {0:N1} MB" -f ($asset.size / 1MB)
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('xp12ft_update_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    [void](New-Item -ItemType Directory -Path $dir)
    $sync2.Pct = 0; $sync2.Err = $null; $sync2.Done = $false; $sync2.Cancel = $false; $sync2.File = Join-Path $dir $asset.name
    $ps = [powershell]::Create(); $ps.Runspace = [runspacefactory]::CreateRunspace(); $ps.Runspace.Open()
    $ps.Runspace.SessionStateProxy.SetVariable('sync2', $sync2)
    [void]$ps.AddScript($UpdScript).AddArgument($asset.browser_download_url).AddArgument($sync2.File).AddArgument([long]$asset.size)
    $script:UpdPS = @{ PS = $ps; H = $ps.BeginInvoke() }
}
function Fail-Update([string]$msg) {
    $U.UpdErr.Visibility = 'Visible'
    $U.UpdErrT.Text = "$([char]0x26A0) $msg"
    $U.BtUpdCancel.Content = 'OK'; $U.BtUpdCancel.IsEnabled = $true
    try { if ($script:State) { Add-Log "  Update: $msg" } } catch { }
}
function Test-UpdProgress {
    $j = $script:UpdPS; if (-not $j) { return }
    $U.UpdBar.Value = $sync2.Pct
    if (-not $j.H.IsCompleted) { return }
    try { $j.PS.EndInvoke($j.H) | Out-Null } catch { }
    $j.PS.Runspace.Close(); $j.PS.Dispose(); $script:UpdPS = $null
    if ($sync2.Err) { if ($sync2.Err -ne 'cancelled') { Fail-Update "The download did not work ($($sync2.Err))." } else { Show-Page 'Rec'; Set-NavEnabled $true }; return }
    $U.U1a.Text = "$([char]0x2713) Download"
    $hash = (Get-FileHash -LiteralPath $sync2.File -Algorithm SHA256).Hash.ToLower()
    if ('sha256:' + $hash -ne ([string]$script:UpdAsset.digest).ToLower()) {
        Remove-Item -LiteralPath $sync2.File -ErrorAction SilentlyContinue
        $U.U2a.Text = "$([char]0x2717) Check"; $U.U2b.Text = 'SHA-256 does not match GitHub - file deleted, nothing was run'
        Fail-Update 'The downloaded file is not the one published on GitHub.'; return
    }
    $U.U2a.Text = "$([char]0x2713) Check"; $U.U2b.Text = 'SHA-256 matches GitHub'; $U.BtUpdCancel.IsEnabled = $false
    $U.U3a.Text = '... Install'; $W.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::Background)
    if ($Installed) { Install-Setup $sync2.File } else { Install-Zip $sync2.File }
}
function Restart-Window {
    $gui = Join-Path $Here 'XP12_ForestTweak_Gui.ps1'
    # 1.7: through conhost.exe, so the console stays hidden also when Windows Terminal is the default terminal
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'; $ch = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$gui`"")
    if (Test-Path -LiteralPath $ch) { Start-Process -FilePath $ch -ArgumentList (@("`"$ps`"") + $a) -WindowStyle Hidden }
    else { Start-Process -FilePath $ps -ArgumentList $a -WindowStyle Hidden }
    $script:Closing = $true; $W.Close()
}
function Install-Setup([string]$exe) {
    try {
        $script:SetupLog = Join-Path (Split-Path -Parent $exe) 'setup.log'
        $p = Start-Process -FilePath $exe -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/NOCANCEL', "/LOG=`"$($script:SetupLog)`"") -PassThru
        $null = $p.Handle      # keeps the handle, so the exit code can be read later
        $script:SetupProc = $p
    } catch { Fail-Update "The setup could not be started ($($_.Exception.Message)). Windows Smart App Control or your antivirus may block it."; return }
}
function Test-SetupDone {
    $p = $script:SetupProc; if (-not $p) { return }
    if (-not $p.HasExited) { return }
    $script:SetupProc = $null
    if ($p.ExitCode -ne 0) {
        # keep the setup log next to tool.log and show its last error line
        $why = ''; $keep = ''
        try {
            if ($script:State -and (Test-Path -LiteralPath $script:SetupLog)) {
                $keep = Join-Path $script:State.TweakDir 'setup_update.log'; Copy-Item -LiteralPath $script:SetupLog -Destination $keep -Force
                $e = @(Get-Content -LiteralPath $keep | Where-Object { $_ -match 'error|failed|abort|denied|in use' }) | Select-Object -Last 1
                if ($e) { $why = "`n" + (($e -replace '^\S+\s+\S+\s+', '').Trim()) }
            }
        } catch { }
        Fail-Update ("The setup could not finish (code $($p.ExitCode)).$why" + $(if ($keep) { "`nLog: $keep" } else { '' })); return
    }
    $U.U3a.Text = "$([char]0x2713) Install"; Restart-Window
}
function Install-Zip([string]$zip) {
    # replaces only the files of the tool; the old ones are kept in _update_backup until the new ones are in place
    $bk = Join-Path $Here "_update_backup\$GuiVersion"
    $done = New-Object System.Collections.Generic.List[object]
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $tmp = Join-Path (Split-Path -Parent $zip) 'x'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
        $root = @(Get-ChildItem -LiteralPath $tmp -Directory | Where-Object { $_.Name -like 'XP12_ForestTweak_v*_Windows' }) | Select-Object -First 1
        if (-not $root -or -not (Test-Path -LiteralPath (Join-Path $root.FullName 'XP12_ForestTweak.ps1'))) { throw 'the ZIP does not contain the Windows tool' }
        $base = $root.FullName.TrimEnd('\') + '\'
        $items = @(Get-ChildItem -LiteralPath $root.FullName -Recurse -File | ForEach-Object { @{ Src = $_.FullName; Rel = $_.FullName.Substring($base.Length) } })
        # the in-sim window too, where it is installed
        $lua = if ($script:State) { Join-Path $script:State.XP 'Resources\plugins\FlyWithLua\Scripts\ForestDensityToggle.lua' } else { '' }
        $newLua = Join-Path $root.FullName 'FlyWithLua\ForestDensityToggle.lua'
        foreach ($it in $items) {
            $dst = Join-Path $Here $it.Rel
            Copy-One $it.Src $dst (Join-Path $bk $it.Rel) $done
        }
        if ($lua -and (Test-Path -LiteralPath $lua) -and (Test-Path -LiteralPath $newLua)) { Copy-One $newLua $lua (Join-Path $bk 'FlyWithLua_Scripts\ForestDensityToggle.lua') $done }
        $U.U3a.Text = "$([char]0x2713) Install"
        Restart-Window
    } catch {
        # put the old files back
        for ($i = $done.Count - 1; $i -ge 0; $i--) {
            $d = $done[$i]
            try { if ($d.Bak) { Copy-Item -LiteralPath $d.Bak -Destination $d.Dst -Force } else { Remove-Item -LiteralPath $d.Dst -Force } } catch { }
        }
        Fail-Update "The files could not be replaced ($($_.Exception.Message)) - the old version is kept."
    }
}
function Copy-One([string]$src, [string]$dst, [string]$bak, $done) {
    $hadOld = Test-Path -LiteralPath $dst
    if ($hadOld) { $bd = Split-Path -Parent $bak; if (-not (Test-Path -LiteralPath $bd)) { [void](New-Item -ItemType Directory -Path $bd) }; Copy-Item -LiteralPath $dst -Destination $bak -Force }
    $dd = Split-Path -Parent $dst; if (-not (Test-Path -LiteralPath $dd)) { [void](New-Item -ItemType Directory -Path $dd) }
    Copy-Item -LiteralPath $src -Destination $dst -Force
    $done.Add(@{ Dst = $dst; Bak = $(if ($hadOld) { $bak } else { $null }) })
}

# ---------------------------------------------------------------- questions of the tool -> dialog
function Show-Ask([string]$q, [string]$ctx = '', [switch]$Ok, [switch]$TextAnswer, [string]$Default = '') {
    $d = [Windows.Markup.XamlReader]::Parse($AskXaml); $d.Owner = $W
    foreach ($k in @($W.Resources.Keys)) { $d.Resources[$k] = $W.Resources[$k] }
    $d.Background = $W.Resources['Panel']; $d.Foreground = $W.Resources['Txt']
    $c = $d.FindName('Ctx'); $qt = $d.FindName('Q'); $yes = $d.FindName('Yes'); $no = $d.FindName('No'); $in = $d.FindName('In')
    $c.Background = $W.Resources['LogBg']; $c.Foreground = $W.Resources['LogTxt']
    if ($ctx.Trim()) { $c.Text = $ctx.TrimEnd() } else { $c.Visibility = 'Collapsed' }
    $qt.Text = $q
    $yes.Style = $W.Resources['Pri']
    if ($Ok) { $yes.Content = 'OK'; $no.Visibility = 'Collapsed' }
    $res = @{ V = $null; Input = [bool]$TextAnswer }
    if ($TextAnswer) { $in.Visibility = 'Visible'; $in.Text = $Default; $yes.Content = 'OK'; $no.Content = 'Cancel'; $d.Add_ContentRendered({ [void]$in.Focus(); $in.SelectAll() }.GetNewClosure()) }
    $yes.Add_Click({ $res.V = $(if ($res.Input) { $in.Text } else { 'y' }); $d.Close() }.GetNewClosure())
    $no.Add_Click({ $res.V = $(if ($res.Input) { '' } else { 'n' }); $d.Close() }.GetNewClosure())
    $dark = $Dark
    $d.Add_SourceInitialized({ if ($dark) { try { if ('FdtWin' -as [type]) { [FdtWin]::DarkTitle(([Windows.Interop.WindowInteropHelper]::new($d)).Handle) } } catch { } } }.GetNewClosure())
    [void]$d.ShowDialog()
    if ($null -eq $res.V) { return $(if ($TextAnswer) { '' } else { 'n' }) }
    return $res.V
}

$script:InAsk = $false; $script:InlineAsk = $false
function Send-InlineAnswer([string]$a) {
    if (-not $script:InlineAsk) { return }
    $U.AskRow.Visibility = 'Collapsed'; $script:InlineAsk = $false
    Add-Log "  $($U.AskQ.Text)  -> $(if ($a -eq 'y') { 'Yes' } else { 'No' })"
    $sync.Answer = $a
}
function Test-Ask {
    $p = $sync.Ask
    if ($null -eq $p -or $script:InAsk -or $script:InlineAsk -or $null -ne $sync.Answer) { return }
    $script:InAsk = $true
    try {
        Drain-Log
        $ctx = (@($script:JobLines | Select-Object -Skip $script:AskFrom) -join "`n").Trim("`n")
        $script:AskFrom = $script:JobLines.Count
        $q = $p.Trim() -replace '\s*\[(Y/n|y/N)\]', ''
        if ($p -match 'Path to your X-Plane') {
            $fb = New-Object System.Windows.Forms.FolderBrowserDialog; $fb.Description = 'Choose your X-Plane 12 folder (contains X-Plane.exe)'
            $a = if ($fb.ShowDialog() -eq 'OK') { $fb.SelectedPath } else { '' }
            if (-not $a) { $script:Closing = $true; $W.Close(); return }
        } elseif ($p -match 'Apply now\?' -and $script:Job -and -not $script:Job.Quiet) {
            $a = 'y'      # started with Apply in the window: step 3 already showed what changes, no second question
        } elseif ($p -match '\[(Y/n|y/N)\]' -and $script:Job -and -not $script:Job.Quiet -and $script:Page -eq 'Busy') {
            # yes/no during a job: below the log of this page, no popup (the answer comes from AskYes/AskNo)
            $U.AskQ.Text = $q.Trim(); $U.AskRow.Visibility = 'Visible'; $U.BusyLog.ScrollToEnd()
            $script:InlineAsk = $true
            return
        } elseif ($p -match '\[(Y/n|y/N)\]') { $a = Show-Ask $q $ctx }
        else { $a = Show-Ask $q $ctx -TextAnswer }
        $sync.Answer = [string]$a
    } finally { $script:InAsk = $false }
}
# ---------------------------------------------------------------- jobs of the buttons
$InitScript = @'
$sync.Step = 'loading the tool (Windows prepares its fast C# part)'
. $CorePath
$sync.Step = 'looking for X-Plane 12'
# small window helpers: dark title bar, hide the console window behind the window
if (-not ('FdtWin' -as [type])) { try { Import-FdtType 'FdtWin' 'using System; using System.Runtime.InteropServices; public static class FdtWin { [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s); [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c); public static void DarkTitle(IntPtr h) { int on = 1; if (DwmSetWindowAttribute(h, 20, ref on, 4) != 0) DwmSetWindowAttribute(h, 19, ref on, 4); } public static void HideConsole() { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 0); } public static void ShowConsole() { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 5); } }' } catch { } }
$global:xp = (Get-Item -LiteralPath (Find-XPlane $XPArg)).FullName.TrimEnd('\', '/')
$script:ToolLog = Join-Path (Get-TweakDir $xp) 'tool.log'
$sync.Step = 'reading the forest files'
$global:gf = @(Find-GFv2 $xp)
$global:useGf = [bool]$gf.Count
$global:targets = @(Get-Targets $xp $gf $global:useGf)
$ver = Get-XPVersion $xp
TLog "start $Version (Windows window, PowerShell $($PSVersionTable.PSVersion)), X-Plane $($ver[1]) at $xp, folders: $((@($targets | ForEach-Object { Rel $xp $_ })) -join ', ')"
if ($script:FdtBinNote) { TLog $script:FdtBinNote }
foreach ($l in (Get-HmSourceReport $xp)) { TLog "simHeaven: $l" }
$script:StCache = $null
Get-GuiState
'@
function Wrap([string]$body) { "try {`n$body`n} catch { Write-Host `"  ERROR: `$(`$_.Exception.Message)`"; TLog `"ERROR: `$(`$_.Exception.Message)`" }`n`$script:StCache = `$null`nGet-GuiState" }

function Run-Apply([hashtable]$preset, [switch]$Quick) {
    $a = @{ Preset = $preset; Quick = [bool]$Quick; UseGf = $(if ($preset) { $preset.UseGf } else { $script:State.UseGF }) }
    [void](Start-Work $(if ($Quick) { 'Recommended setup' } else { 'Applying your settings' }) (Wrap @'
Set-GuiTargets $JobArgs.UseGf
if ($JobArgs.Quick) { Invoke-ChooseSettings $xp $targets -Quick } else { Invoke-ChooseSettings $xp $targets -Preset $JobArgs.Preset }
'@) $a $OnState)
}

# ---------------------------------------------------------------- events
$script:UpdShow = $false
$U.NavRec.Add_Checked({ Show-Page 'Rec' })
$U.NavS1.Add_Checked({ Show-Page 'S1' })
$U.NavS2.Add_Checked({ Show-Page 'S2' })
$U.NavS3.Add_Checked({ Show-Page 'S3' })
$U.NavChk.Add_Checked({ $script:ActKind = 'chk'; Update-ActionPage; Show-Page 'Act' })
$U.NavSw.Add_Checked({ $script:ActKind = 'sw'; Update-ActionPage; Show-Page 'Act' })
$U.NavLog.Add_Checked({ Show-Page 'Log' })
$U.NavPf.Add_Checked({ $U.PfMsg.Text = ''; Update-PfList; Show-Page 'Pf' })
$U.PfList.Add_SelectionChanged({ Update-PfButtons })
$LoadPf = { $f = Get-PfSel; if (-not $f -or -not $script:NavOn) { return }; Import-Pf $f; $U.PfMsg.Text = "Loaded: $($f.name) - see steps 1 and 2, then Apply." }
$U.PfList.Add_MouseDoubleClick($LoadPf)
$U.BtPfLoad.Add_Click($LoadPf)
$U.BtPfSave.Add_Click({ Save-Pf })
$U.BtPfDel.Add_Click({ Remove-Pf })
$U.BtDetails.Add_Click({ foreach ($n in 'NavRec', 'NavS1', 'NavS2', 'NavS3', 'NavSw', 'NavPf', 'NavChk', 'NavLog') { $U[$n].IsChecked = $false }; Show-Page 'Sta' })

foreach ($n in 'D10', 'D08', 'D07', 'D06', 'DOwn', 'H10', 'H08', 'H07', 'H06', 'HOwn') { $U[$n].Add_Checked({ Request-Plan }) }
$U.DVal.Add_GotFocus({ $U.DOwn.IsChecked = $true }); $U.HVal.Add_GotFocus({ $U.HOwn.IsChecked = $true })
$U.DVal.Add_TextChanged({ Request-Plan }); $U.HVal.Add_TextChanged({ Request-Plan })
$U.SwHedge.Add_Click({ $U.SwStreet.IsEnabled = [bool]$U.SwHedge.IsChecked; Update-EuMap; Request-Plan })
$U.SwStreet.Add_Click({ Request-Plan })

$U.BtCust.Add_Click({ $U.NavS1.IsChecked = $true })
$U.BtApply.Add_Click({
    if ($script:Page -eq 'Rec') { Run-Apply $null -Quick; return }
    $c = Get-Chosen
    if ($c -is [string]) { Show-Ask $c -Ok | Out-Null; return }
    if ($c.Hedges -ne 'default' -and -not @($c.Countries | Where-Object { $_ -notmatch '^x' }).Count -and -not ($script:State.Free.Count -and -not $script:State.Pro.Count)) {
        Show-Ask 'Hedges & Knicks is on, but no country is chosen on the map (step 2). Click a green country, or switch Hedges & Knicks off.' -Ok | Out-Null; return
    }
    Run-Apply $c
})
$U.BtDiscard.Add_Click({ if ($script:State) { Set-SettingsFrom $script:State -Current } })
$U.BtRestore.Add_Click({
    $q = 'Restore original? This puts back the exact original forest files and hedges and removes the tweak folders from Custom Scenery. Your settings are not kept - to compare only, use Quick switch.'
    if ((Show-Ask $q) -ne 'y') { return }
    [void](Start-Work 'Restore original' (Wrap 'Invoke-RestoreAll $xp $targets') $null $OnState -AutoYes)
})
$U.BtReApply.Add_Click({
    $s = $script:State
    Run-Apply @{ Fac = [double]$s.X; H = [double]$s.H; Hedges = $(if (Get-AppliedOn $s) { 'Knicks' } else { 'default' }); Countries = @($s.Countries); UseGf = [bool]$s.GF.Count; ForestSrc = $null }
})
$U.BtReLater.Add_Click({ $script:ReLater = $true; Update-Hints })
$U.BtMapsLater.Add_Click({ $script:MapsLater = $true; Update-Hints })
$U.BtMaps.Add_Click({      # 1.7.1: the settings as they are now (new countries included) - Apply builds only the new tiles
    Set-SettingsFrom $script:State -Current
    $c = Get-Chosen; if ($c -is [string]) { Show-Ask $c -Ok | Out-Null; return }
    Run-Apply $c
})
$U.BtReset.Add_Click({ [void](Start-Work 'Tweaking the reset files again' (Wrap 'Invoke-StartOffers $xp $targets (Get-ForestState $xp $targets)') $null $OnState -AutoYes) })
$U.BtHint.Add_Click({ [void](Start-Work 'Bringing the hedges up to date' (Wrap 'Repair-Hedges $xp; Write-Host ''  Hedges are up to date.''') $null $OnState) })
$U.BtOffBack.Add_Click({ [void](Start-Work 'Switching back to your tweak' (Wrap 'Invoke-SwitchMenu $xp $targets') $null $OnState -AutoYes) })
$U.BtAct.Add_Click({
    switch ($script:ActKind) {
        'chk' { [void](Start-Work 'Check & repair' (Wrap 'Invoke-CheckRepair $xp $targets') $null $OnState) }
        'sw'  { [void](Start-Work 'Quick switch' (Wrap 'Invoke-SwitchMenu $xp $targets') $null $OnState -AutoYes) }
    }
})
$U.AskYes.Add_Click({ Send-InlineAnswer 'y' }); $U.AskNo.Add_Click({ Send-InlineAnswer 'n' })
$U.BtBusyBack.Add_Click({ $W.Close() })      # done: close the app (the steps on the left stay usable)
$U.BtBusyCancel.Add_Click({ if ($script:Job) { $U.BtBusyCancel.IsEnabled = $false; $U.BusyStatus.Text = 'stopping after the current tile ...'; [void]$script:Job.PS.BeginStop($null, $null) } })

$U.BtUpdNow.Add_Click({ Start-Update })
$U.BtUpdLater.Add_Click({ if ($script:Rel) { Save-GuiCfg @{ skip = ([string]$script:Rel.tag_name).TrimStart('v', 'V') } }; $script:UpdShow = $false; Update-Hints })
$U.BtUpdCancel.Add_Click({ if ($script:UpdPS) { $sync2.Cancel = $true } else { Set-NavEnabled $true; $U.NavRec.IsChecked = $true; Show-Page 'Rec' } })
$U.BtUpdPage.Add_Click({ try { Start-Process "https://github.com/$Repo/releases/latest" } catch { } })
$U.BtStaUpd.Add_Click({ $script:ManualUpd = $true; Start-UpdCheck })
$U.BtStaRef.Add_Click({ [void](Start-Work 'Reading the status' (Wrap '') $null $OnState) })
$OpenToolLog = { if ($script:State) { $p = Join-Path $script:State.TweakDir 'tool.log'; if (Test-Path -LiteralPath $p) { Start-Process notepad.exe -ArgumentList "`"$p`"" } } }
$U.BtStaLog.Add_Click($OpenToolLog); $U.BtLogTool.Add_Click($OpenToolLog)
$U.BtStaXp.Add_Click({ if ($script:State) { Start-Process explorer.exe -ArgumentList "`"$($script:State.XP)`"" } })
$U.BtLogRd.Add_Click({ $p = Join-Path $Here 'README.txt'; if (Test-Path -LiteralPath $p) { Start-Process notepad.exe -ArgumentList "`"$p`"" } })
$U.BtLogGh.Add_Click({ try { Start-Process "https://github.com/$Repo" } catch { } })
$U.BtLogCon.Add_Click({
    if ($script:Job) { return }
    $bat = Join-Path $Here 'Start_ForestTweak_Console.bat'
    if (Test-Path -LiteralPath $bat) { Start-Process -FilePath $bat; $script:Closing = $true; $W.Close() }
})

$W.Add_SourceInitialized({ Set-DarkTitle $W })
$W.Add_Closing({
    param($s, $e)
    if ($script:Closing) { return }
    if ($script:Job -and -not $script:Job.Quiet) {
        $prog = $sync.Prog
        if ($prog -and $prog.A -eq 'Hedge tiles') {
            if ((Show-Ask 'The hedge tiles are being built. Stop and close? Next time it picks up where it left off.') -ne 'y') { $e.Cancel = $true; return }
            try { $script:Job.PS.Stop() } catch { }
        } else { Show-Ask 'Please wait until the tool has finished - the files are being changed right now.' -Ok | Out-Null; $e.Cancel = $true; return }
    }
    if ($script:UpdPS -or $script:SetupProc) { $e.Cancel = $true; return }
})

# ---------------------------------------------------------------- timer: log, progress, questions, jobs
$script:Tick = 0
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(150)
$timer.Add_Tick({
    try {
        Drain-Log
        $j = $script:Job
        if ($j -and -not $j.Quiet) {
            $p = $sync.Prog
            if ($p) {
                if ($p.P -ge 0) { $U.BusyBar.IsIndeterminate = $false; $U.BusyBar.Value = $p.P } else { $U.BusyBar.IsIndeterminate = $true }
                $rest = if ($p.R -gt 0) { if ($p.R -lt 90) { " $Dot $($p.R) s left" } else { " $Dot about $([Math]::Round($p.R / 60)) min left" } } else { '' }
                $U.BusyStatus.Text = "$($p.A): $($p.S)$rest"
                $hedge = $p.A -eq 'Hedge tiles'
                $U.BtBusyCancel.IsEnabled = $hedge -and $j.PS.InvocationStateInfo.State -eq 'Running'
                $U.BusyHint.Text = $(if ($hedge) { 'You can cancel - next time it picks up where it left off.' } else { '' })
            } elseif ($U.BusyBar.Value -ge 100 -or -not $U.BusyStatus.Text) { $U.BusyBar.IsIndeterminate = $true }
        } elseif ($j -and $j.Name -eq 'init') {
            $p = $sync.Prog
            if ($p -and $p.P -ge 0) { $U.LoadBar.IsIndeterminate = $false; $U.LoadBar.Value = $p.P; $U.LoadText.Text = "$($p.A) $($p.S)" }
            elseif ($sync.Ask) { $U.LoadText.Text = "waiting for an answer: $($sync.Ask)" }
            elseif ($j.PS.InvocationStateInfo.State -ne 'Running') { $U.LoadText.Text = "worker: $($j.PS.InvocationStateInfo.State)" }
            else { $U.LoadText.Text = "$($sync.Step)   ($([int]([DateTime]::Now - $script:T0).TotalSeconds) s)" }
        }
        Test-Ask
        if ($j -and $j.H.IsCompleted -and $null -eq $sync.Ask) { Complete-Job }
        # live previews (quiet jobs, only while nothing else runs)
        if (-not $script:Job -and $script:State) {
            if ($script:PlanDue -and [DateTime]::Now -ge $script:PlanDue) {
                $script:PlanDue = $null
                $c = Get-Chosen
                if ($c -is [string]) { $U.Preview.Text = $c; $U.SidePlan.Text = '' }
                elseif (-not $script:Changes.Count) { $U.Preview.Text = ''; $U.SidePlan.Text = '' }
                else {
                    $U.SidePlan.Text = 'working out what changes ...'
                    [void](Start-Work 'plan' $PlanScript @{ Preset = $c; Quick = $false; UseGf = $c.UseGf } { param($r, $e)
                        $t = $(if ($e) { '' } else { Format-Plan $r })
                        $U.SidePlan.Text = $t; $U.Preview.Text = $(if ($t) { "Changes $t. Backups are made first." } else { '' }) } -Quiet)
                }
            } elseif ($script:RecPlanDue) {
                $script:RecPlanDue = $false
                [void](Start-Work 'plan' $PlanScript @{ Preset = $null; Quick = $true; UseGf = [bool]$script:State.GF.Count } { param($r, $e)
                    $t = $(if ($e) { '' } elseif ($r -and $r.Nothing) { 'This setup is already active - nothing to change.' } elseif ($r) { "Changes $(Format-Plan $r). Backups are made first." } else { '' })
                    $U.RecPlan.Text = $t; $script:RecShort = $t; Update-Bar } -Quiet)
            }
        }
        if ($script:UpdTask) { Test-UpdDone ([bool]$script:ManualUpd); if (-not $script:UpdTask) { $script:ManualUpd = $false } }
        Test-UpdProgress
        Test-SetupDone
        $script:Tick++
        if ($script:Tick % 13 -eq 0) { Update-Running }
    } catch {
        # errors of the window itself: into window_errors.txt next to the tool, the first one also on screen
        $m = "$($_.Exception.Message) | $($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim())"
        try { [void]$script:SessionLog.AppendLine("  window: $m"); [IO.File]::AppendAllText((Join-Path $Here 'window_errors.txt'), "$(Get-Date -Format s)  $m`r`n$($_.ScriptStackTrace)`r`n") } catch { }
        if (-not $script:ErrShown) { $script:ErrShown = $true; try { Show-Fatal "Window error (please send a screenshot):`n`n$m" } catch { } }
    }
})

# ---------------------------------------------------------------- start
$AfterInit = {
    param($res, $err)
    if ($err -or -not $res) {
        $msg = if ($err) { $err.Message } else { 'unknown error' }
        $lines = $script:SessionLog.ToString().Trim()
        try { if ('FdtWin' -as [type]) { [FdtWin]::ShowConsole() } } catch { }
        Show-Ask "The tool could not start: $msg" $lines -Ok | Out-Null
        $script:Closing = $true; $W.Close(); return
    }
    Set-NavEnabled $true
    Set-State $res
    Set-DarkTitle $W
    $U.NavRec.IsChecked = $true
    Show-Page 'Rec'
    if ($UninstallRestore) {
        $s = $script:State
        if ($s.Off -or $s.N -or $s.KnicksOn -or $s.Hedges -ne 'default') {
            while ([bool](Get-Process -Name 'X-Plane' -ErrorAction SilentlyContinue)) {
                if ((Show-Ask 'X-Plane is running. Quit X-Plane, then click Yes to restore the original forests. No = uninstall without restoring.') -ne 'y') { $script:Closing = $true; $W.Close(); return }
            }
            [void](Start-Work 'Restore original' (Wrap 'Invoke-RestoreAll $xp $targets') $null { param($r, $e) if ($r) { Set-State $r }; $script:Closing = $true; $W.Close() } -AutoYes)
        } else { $script:Closing = $true; $W.Close() }
        return
    }
    Start-UpdCheck
}

$sync.Log.Enqueue("  XP12 Forest Tweak $GuiVersion - Windows")
Set-NavEnabled $false
Show-Page 'Load'
$script:T0 = [DateTime]::Now
$sync.Step = 'starting'
$LicMark = Join-Path $Here 'license_accepted.txt'
function Start-Init {
    try {
        $rs.SessionStateProxy.SetVariable('JobArgs', $null)
        $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript($WorkerBoot + "`n" + $InitScript)      # one script: AddStatement() hangs in Windows PowerShell 5.1
        $script:Job = @{ Name = 'init'; PS = $ps; H = $ps.BeginInvoke(); Done = $AfterInit; Quiet = $true }
        $timer.Start()
    } catch { Show-Fatal "The tool could not be started: $($_.Exception.Message)"; $script:Closing = $true; $W.Close() }
}
$U.CbLic.Add_Click({ $U.BtLicOk.IsEnabled = [bool]$U.CbLic.IsChecked })
$U.BtLicNo.Add_Click({ $script:Closing = $true; $W.Close() })
$U.BtLicOk.Add_Click({
    try { [IO.File]::WriteAllText($LicMark, "License accepted $(Get-Date -Format s) (XP12 Forest Tweak $GuiVersion)`r`n") } catch { }
    $script:T0 = [DateTime]::Now; Show-Page 'Load'; Start-Init
})
$W.Add_ContentRendered({
    # 1.7: the console window behind is hidden as soon as the window shows (it comes back only after a start error)
    try { if ('FdtWin' -as [type]) { [FdtWin]::HideConsole() } } catch { }
    # the license is asked once: by the setup, or here at the first start of the ZIP version
    if ($Installed -or $UninstallRestore -or (Test-Path -LiteralPath $LicMark)) { Start-Init; return }
    $lt = @('LICENSE.txt', 'LICENSE') | ForEach-Object { Join-Path $Here $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    $U.LicBox.Text = if ($lt) { [IO.File]::ReadAllText($lt) } else { 'CC BY-NC-SA 4.0 with additional permission - see https://github.com/E11i0t09/xp12-forest-tweak/blob/main/LICENSE' }
    Show-Page 'Lic'
})
[void]$W.ShowDialog()
$timer.Stop()
try { if ($script:Job) { $script:Job.PS.Stop() } } catch { }
try { $rs.Close() } catch { }
exit 0
