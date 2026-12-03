# Farcall installer for Windows, published with each release as install.ps1
# (tool/publish_release.sh); the twin of tool/install/install.sh. From the
# README, in PowerShell:
#
#   irm https://github.com/eamon831/farcall-releases/releases/latest/download/install.ps1 | iex
#
# Downloads farcall-windows.zip from the newest release, checks its SHA-256
# against that release's windows.json, installs into
# %LOCALAPPDATA%\Programs\Farcall (this account only, no admin), adds a
# Start menu entry and opens it; the app's setup takes over. A file
# PowerShell downloads has no "from the internet" mark, so SmartScreen does
# not stop the unsigned app (UNVERIFIED on a real PC; CI has no SmartScreen).
# The app's Update button runs this same script (app/lib/desktop/desktop_update.dart).
#
# Runs inside `iex`: `exit` would close the user's PowerShell window, so an
# error is reported and the block returns instead.
# FARCALL_DEST (a folder): the app's Update passes its own; tests too.
# FARCALL_LOG (a file): every line also goes there. The app's Update passes
# one and shows the lines in its window: it starts this script with no
# console, where nothing printed was ever seen (Update "showed nothing" on a
# colleague's PC, 2026-10-13). With no console Write-Host may throw, so a
# failed print is ignored: the log line is already written.
# FARCALL_ZIP_URL, FARCALL_ZIP_SHA256 (and FARCALL_VERSION, FARCALL_BUILD for
# the messages): the app's Update passes the zip's address and checksum from
# the feed it has VERIFIED (signed with the owner's key), after checking this
# script's own hash against that feed. Set, they are used and windows.json is
# not read again, so a feed swapped in between changes nothing. Unset (the
# README's `irm | iex`, a first install) the feed is read as before.
# Tests only: FARCALL_BASE (a URL), FARCALL_NO_OPEN=1.

& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue' # Invoke-WebRequest is many times slower with the bar
  # Windows PowerShell started from PowerShell 7 (or a Farcall opened from a
  # pwsh window) inherits 7's PSModulePath and cannot load its own
  # Get-FileHash or Expand-Archive ("not recognized", Windows CI, 2026-10-14).
  # A folder Windows does not know is left out: an Administrator window whose
  # account has no Documents folder got '' from GetFolderPath, and Join-Path
  # stopped the whole install with "Cannot bind argument to parameter 'Path'
  # because it is an empty string" (a user's PC, 2026-11-02; reproduced in
  # pwsh with an empty folder, and this guard passes it).
  if ($PSVersionTable.PSEdition -eq 'Desktop') {
    $mods = @()
    $docs = [Environment]::GetFolderPath('MyDocuments')
    if ($docs) { $mods += Join-Path $docs 'WindowsPowerShell\Modules' }
    if ($env:ProgramFiles) { $mods += Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules' }
    if ($PSHOME) { $mods += Join-Path $PSHOME 'Modules' }
    $env:PSModulePath = $mods -join ';'
  }
  $base = if ($env:FARCALL_BASE) { $env:FARCALL_BASE } else { 'https://github.com/eamon831/farcall-releases/releases/latest/download' }
  # A line that cannot be written is tried again, then kept beside it: on
  # Nusrat's PC (2026-11-02) every line after "stopping the running Farcall"
  # was lost although the update installed, so how it ended was unknowable.
  function Emit($m, $color) {
    if ($env:FARCALL_LOG) {
      $line = "$((Get-Date).ToString('s')) $m"
      $done = $false
      for ($i = 0; $i -lt 5 -and -not $done; $i++) {
        try { Add-Content -Path $env:FARCALL_LOG -Value $line -Encoding UTF8 -ErrorAction Stop; $done = $true }
        catch { Start-Sleep -Milliseconds 300 }
      }
      if (-not $done) { try { Add-Content -Path "$($env:FARCALL_LOG).spill" -Value $line -Encoding UTF8 } catch {} }
    }
    try { if ($color) { Write-Host $m -ForegroundColor $color } else { Write-Host $m } } catch {}
  }
  function Say($m) { Emit "[farcall] $m" }
  function Fail($m) { Emit "[farcall] error: $m" Red }

  if (-not [Environment]::Is64BitOperatingSystem -or [Environment]::OSVersion.Version.Major -lt 10) {
    return Fail 'Farcall needs 64-bit Windows 10 or later'
  }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('farcall-' + [guid]::NewGuid())
  New-Item -ItemType Directory $tmp | Out-Null
  try {
    if ($env:FARCALL_ZIP_URL -and $env:FARCALL_ZIP_SHA256) {
      Say 'using the release the app has verified'
      $feed = [pscustomobject]@{ url = $env:FARCALL_ZIP_URL; sha256 = $env:FARCALL_ZIP_SHA256
        version = $env:FARCALL_VERSION; build = $env:FARCALL_BUILD }
    } else {
      Say 'checking the newest release'
      $feed = Invoke-RestMethod "$base/windows.json"
    }
    if (-not $feed.url -or "$($feed.sha256)".Length -ne 64) { return Fail 'windows.json is not what was expected' }
    Say "downloading Farcall $($feed.version) ($($feed.build))"
    $zip = Join-Path $tmp 'farcall-windows.zip'
    Invoke-WebRequest $feed.url -OutFile $zip -UseBasicParsing
    $got = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLower()
    if ($got -ne $feed.sha256) { return Fail "the download does not match its checksum (got $got)" }
    Say "checksum ok (SHA-256 $($got.Substring(0, 12))...)"
    Expand-Archive $zip (Join-Path $tmp 'x')
    $new = Join-Path $tmp 'x\Farcall'
    if (-not (Test-Path (Join-Path $new 'Farcall.exe'))) { return Fail 'no Farcall\Farcall.exe in the download' }

    $dest = if ($env:FARCALL_DEST) { $env:FARCALL_DEST } else { Join-Path $env:LOCALAPPDATA 'Programs\Farcall' }
    # Only this copy: the window and the bridge tree it runs (its supervisor,
    # bridge and tailscaled all live under $dest). Stopped by path, never by
    # name, so another account's or another folder's Farcall is left alone.
    $mine = { @(Get-CimInstance Win32_Process | Where-Object {
          $_.ExecutablePath -and $_.ExecutablePath.StartsWith("$dest\", [StringComparison]::OrdinalIgnoreCase) }) }
    $running = & $mine
    if ($running.Count -gt 0) {
      Say "stopping the running Farcall in $dest ($($running.Count) process(es))"
      $running | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
      for ($i = 0; $i -lt 20 -and (& $mine).Count -gt 0; $i++) { Start-Sleep -Milliseconds 500 }
    }
    New-Item -ItemType Directory $dest -Force | Out-Null
    robocopy $new $dest /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { return Fail "could not copy into $dest (robocopy exit $LASTEXITCODE)" }

    # The Start menu entry is a nicety: it can never stop Farcall from opening.
    # On an account whose known folders Windows does not report, GetFolderPath
    # gave '' (Documents, 2026-11-02) and a Join-Path on it would throw AFTER
    # the copy, so an update left the new Farcall installed but never started
    # (Nusrat's PC after the forced 212).
    $menu = 'Start menu: Farcall'
    try {
      $programs = [Environment]::GetFolderPath('Programs')
      if (-not $programs) { throw 'Windows reports no Start menu folder for this account' }
      $sc = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $programs 'Farcall.lnk'))
      $sc.TargetPath = Join-Path $dest 'Farcall.exe'
      $sc.WorkingDirectory = $dest
      $sc.Save()
    } catch {
      $menu = "no Start menu entry: $($_.Exception.Message)"
    }
    Say "installed $dest ($menu); opening it: follow the setup in its window"
    if (-not $env:FARCALL_NO_OPEN) {
      # The new window inherits this and writes "started by the installer" to
      # update.log (app crash.dart noteWindowStart): a start by hand says so.
      $env:FARCALL_OPENED_BY_INSTALLER = $feed.build
      Start-Process (Join-Path $dest 'Farcall.exe')
      Say 'opened the new Farcall'
    }
  } catch {
    Fail $_.Exception.Message
  } finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
  }
}
