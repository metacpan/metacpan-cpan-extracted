# Run a program and list every top-level window that becomes visible while it
# runs -- the measurement behind "karrw.exe opens no console window".
#
#   powershell -ExecutionPolicy Bypass -File scripts\windows\visible-windows.ps1 `
#     -Exe C:\path\karrw.exe -Arguments 'sync','--pull' -WorkDir C:\repo -Out result.txt
#
# Run it in the logged-on desktop session: a service or ssh session has no
# desktop to show a window on, so it would report none there for any program.
# From ssh, a scheduled task with /it runs it in that session. Always take a
# control run with a program that does show one (a GUI build without the fix).
param(
  [Parameter(Mandatory)] [string]$Exe,
  [string[]]$Arguments = @(),
  [string]$WorkDir = (Get-Location).Path,
  [Parameter(Mandatory)] [string]$Out
)
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class Win {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  public static List<string> Visible() {
    var list = new List<string>();
    EnumWindows((h, l) => {
      if (IsWindowVisible(h)) {
        uint pid; GetWindowThreadProcessId(h, out pid);
        var cls = new StringBuilder(256); GetClassName(h, cls, 256);
        list.Add(h.ToInt64() + "|" + pid + "|" + cls);
      }
      return true;
    }, IntPtr.Zero);
    return list;
  }
}
'@
$seen = New-Object System.Collections.Generic.HashSet[string]
foreach ($w in [Win]::Visible()) { [void]$seen.Add($w.Split('|')[0]) }
$new = @()
$start = @{ FilePath = $Exe; WorkingDirectory = $WorkDir; PassThru = $true
            RedirectStandardOutput = "$Out.stdout"; RedirectStandardError = "$Out.stderr" }
if ($Arguments.Count) { $start.ArgumentList = $Arguments }
$p = Start-Process @start
$null = $p.Handle    # keeps ExitCode readable
while (-not $p.HasExited) {
  foreach ($w in [Win]::Visible()) {
    $hwnd, $owner, $class = $w.Split('|')
    if ($seen.Add($hwnd)) {
      $name = (Get-Process -Id $owner -ErrorAction SilentlyContinue).ProcessName
      $new += "  window class=$class process=$name"
    }
  }
  Start-Sleep -Milliseconds 5
}
@("$Exe $Arguments", "exit code: $($p.ExitCode)", "new visible windows: $($new.Count)") + $new |
  Set-Content $Out
