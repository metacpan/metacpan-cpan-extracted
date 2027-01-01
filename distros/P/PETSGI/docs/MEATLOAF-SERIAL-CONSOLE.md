# Meatloaf Serial Console Setup

## Why configure Meatloaf on a separate IEC unit?

A common Commodore setup is a real floppy drive on its traditional device number 8, plus Meatloaf as a second drive on device 10. This is especially useful with a C128 and 1571 or 1581: fetch programs from the internet through Meatloaf, then keep your own source code, documents and local software on physical disks. No need to unplug the real drive or change its device number. PETSGI is optional; this guide works for Meatloaf users generally.

An ordinary IEC LOAD or OPEN addresses a numbered peripheral, not an HTTP server directly. Meatloaf converts its own disk operations into network requests. The PETSGI C64 and native C128 Santa and Guestbook programs capture the last KERNAL IEC device number when they start with `U=PEEK(186)`, then use that number for subsequent `LOAD Z$,U` and explicit HTTP POSTs through `OPEN 2,U,2,Z$`. They do not require unit 10 specifically. If you load on 10 and RUN immediately, they use 10 for both reading and writing. They do not automatically identify which physical peripheral is Meatloaf. If the last unit falls outside 8–15, these clients default to 8. Do not perform unrelated disk I/O between LOAD and RUN. Other clients may have their own configured unit; check their setup instructions. On a system with a real drive on 8, never point a network write at 8 by mistake.

## Before connecting

**Make sure your USB cable supports data transfer.** A power-only cable can light the LEDs and power the device while leaving it invisible to your computer. Connector shape alone tells you nothing about data support. Test a known working data cable before investigating drivers or recovery. Meatloaf hardware may use USB-C, Micro-USB or another connector.

The configuration and power-cycle test reported by PETSGI's author on December 30, 2026 used Windows 10, an ESP32-S3 Meatloaf with 16 MB flash, 8 MB PSRAM, native USB Serial/JTAG, a USB-C data cable, COM3 and the browser serial monitor. Your port and hardware can differ. Leave the Commodore and floppy drive disconnected from the IEC bus while making the initial address changes.

## Method A — Browser serial monitor (recommended)

This is the confirmed physical hardware method. Use Chrome or Edge with Web Serial support and open [Flash Meatloaf](https://flash.meatloaf.cc/). The firmware site also provides a serial terminal; **you do not need to flash or select firmware to configure your existing device.**

1. Connect the data cable to Meatloaf and your computer.
2. Open the site and click **Connect!**.
3. Select the port (COM3 in the tested installation) and grant access.
4. Wait for hardware identification to finish.
5. Click **Start Serial Monitor**. Do not click Bake Meatloaf or select a firmware update.
6. Press ENTER to activate the console. Wait for the prompt.
7. Type a command and press ENTER. Read its response before entering the next command.

Example prompt:

```text
06:50:08p meatloaf[/]#
```

Use the monitor's stop/close controls and disconnect when finished. Close the tab if needed to release the serial port. The current website markup contains Connect! and Start Serial Monitor; placement and labels can change. The successful hardware session establishes that entering the terminal without flashing works. No firmware upgrade is necessary.

## Method B — PuTTY for Windows

Use the [official PuTTY download](https://www.chiark.greenend.org.uk/~sgtatham/putty/latest.html). Before starting, disconnect the browser monitor. One application can hold a serial port at a time.

In Windows Device Manager inspect Ports (COM & LPT). Unplug and reconnect the device to identify the port. In Windows PowerShell you can also run:

```powershell
Get-PnpDevice -PresentOnly |
    Where-Object {
        $_.Class -eq 'Ports' -or
        $_.InstanceId -match 'VID_303A'
    } |
    Format-List Status,FriendlyName,InstanceId
```

In PuTTY select Serial, enter the port and speed, then under Connection > Serial set:

| Setting | Value |
| --- | --- |
| Connection type | Serial |
| Serial line | COM3 (example) |
| Speed | 115200 |
| Data bits | 8 |
| Stop bits | 1 |
| Parity | None |
| Flow control | None |

Click Open, then press ENTER for the console. With PuTTY installed in its standard location, the PowerShell equivalent is:

```powershell
& "C:\Program Files\PuTTY\putty.exe" -serial COM3 -sercfg "115200,8,n,1,N"
```

Change COM3 to your actual port. Native ESP32-S3 USB Serial/JTAG implements a USB CDC serial interface, not an external UART. Its configured line speed does not determine the USB link speed. With older USB-to-UART bridge devices, the terminal baud must actually match the firmware UART setting; 115200 is a starting point, not a guarantee for every build. See the [Espressif USB Serial/JTAG guide](https://docs.espressif.com/projects/esp-idf/en/stable/esp32s3/api-guides/usb-serial-jtag-console.html). PuTTY is an alternative procedure, not the method confirmed by the author's physical test.

## Connection troubleshooting

| Symptom | What to try first |
| --- | --- |
| LEDs on, no USB device | Use a known data-capable cable. Power-only cables and damaged cables can look identical. |
| Intermittent connection | Try another cable and direct USB port, without a hub. |
| Unknown USB Device / Device Descriptor Request Failed | Disconnect, try another cable/port, then reconnect; check Device Manager. |
| No COM port | Check Device Manager and PowerShell, identify native USB vs bridge hardware. |
| Access denied | Disconnect the browser monitor, PuTTY or other program holding the port. |
| Wrong COM port | Use disconnect/reconnect to identify the port that appears. |
| Blank terminal | Press ENTER; confirm the port and serial parameters; wait for boot. |
| Device in bootloader | Disconnect and power-cycle normally, without holding BOOT. Follow board-specific reset guidance. |
| CP210x bridge | Use [Silicon Labs VCP drivers](https://www.silabs.com/software-and-tools/usb-to-uart-bridge-vcp-drivers) if the board actually uses this bridge. Other bridges need their own driver. Native Espressif USB is different. |

Do not reflash firmware as the first troubleshooting step. Start by checking the cable and port. Consult the hardware vendor if the board stays in bootloader mode.

## Inspect the configuration

The following are **Meatloaf serial console commands**, not Commodore BASIC or PowerShell.

```text
sysinfo
ifconfig
date
iec
config preferences.timezone
config devices.iec
```

These report board/system information, network information, local time, the IEC devices, and the selected configuration keys. To inspect storage use:

```text
pwd
ls -la /
ls -la /.sys
ls -la /sd
ls -la /sd/.sys
cat /.sys/devices.json
cat /sd/.sys/devices.json
```

Missing SD paths are normal when there is no mounted card. The internal flash filesystem uses the root path. The optional microSD is mounted at /sd. The general system settings are in config.json; device settings are also stored separately in devices.json. In the upstream source reviewed for this guide, each file is loaded from SD preferentially when mounted and readable, with internal flash as fallback; a valid separate devices file replaces the devices section. Changed settings are saved automatically to the mounted SD when present or to flash otherwise, not routinely mirrored. Adding/removing a card may change which config takes effect. Inspect both locations if a setting seems to revert. See the upstream [configuration implementation](https://github.com/idolpx/meatloaf/blob/2e925425c3c0631b886e750f620ab019b9ea8dbf/lib/config-ml/mlConfig.cpp#L246-L347).

**Do not publicly post complete configuration files or full console dumps.** They may contain Wi-Fi credentials or other sensitive values. Share only the keys needed for a question.

## Set the time zone

First inspect the existing settings:

```text
date
config preferences.timezone
```

The tested device initially reported America/New_York. To change to Central time:

```text
config preferences.timezone America/Chicago
config load
date
```

Named zones handle seasonal daylight-saving transitions according to the firmware's time-zone data. Choose your actual zone.

| US region | Identifier |
| --- | --- |
| Eastern | America/New_York |
| Central | America/Chicago |
| Mountain | America/Denver |
| Pacific | America/Los_Angeles |
| Arizona (most of state) | America/Phoenix |
| Alaska (most of state) | America/Anchorage |
| Hawaii | Pacific/Honolulu |

SNTP obtains network time. The named zone controls local display and UTC offset; it does not set the network clock. The optional Commodore IEC clock peripheral is a separate function and need not be enabled for network time synchronization. The author's actual boot console confirmed:

```text
SNTP time sync event: Wed Dec 30, 18:50:06 2026 -0600
```

The -0600 offset is Central Standard Time in December.

## Move Meatloaf from device 8 to device 10 permanently

The author's intended native C128 configuration is:

| IEC unit | Device |
| --- | --- |
| 8 | Physical Commodore 1571 |
| 10 | Meatloaf virtual drive |
| 16 | Meatloaf network device |
| 30 | Meatloaf control device |

Ensure no other IEC peripheral uses 10. Keep the real 1571 disconnected until Meatloaf's virtual 8 has been disabled and verified. Inspect first:

```text
iec
config devices.iec
```

Enable virtual drive 10 and confirm it is active:

```text
config devices.iec.10.enabled 1
config load
iec
```

Then turn off only Meatloaf's virtual 8:

```text
config devices.iec.8.enabled 0
config load
iec
```

A setting is written automatically when changed. The reload command reads the saved configuration and applies it to the live devices, including enabled flags and mounted URLs. If a URL restore is deferred until Wi-Fi is connected, wait for network connectivity. Check the output after each step. A mistyped dotted key can create an unrelated key; use the exact spelling and inspect after writing. Refer to the upstream [config command source](https://github.com/idolpx/meatloaf/blob/2e925425c3c0631b886e750f620ab019b9ea8dbf/lib/console/Commands/SystemCommands.cpp#L307-L397).

The same pattern works for supported virtual drive numbers listed by iec. Do not change printer, clock, network or control devices just to move the virtual drive. Each virtual drive may have its own mounted URL and working directory. Changes to one drive do not assign its mounted URL to another.

To return Meatloaf to unit 8, first disconnect or otherwise move your physical unit 8, then type:

```text
config devices.iec.8.enabled 1
config load
iec
config devices.iec.10.enabled 0
config load
iec
```

## Verify after a full power cycle

Disconnect and power-cycle Meatloaf normally. Reopen the serial console. The author confirmed that device 8 stayed disabled and device 10 stayed active after power cycling. Actual device listing:

```text
IEC bus: enabled
 #4 : printer   active
 #8 : drive     inactive
 #9 : drive     inactive
 #10: drive     active
 #11: drive     inactive
 #12: drive     inactive
 #13: drive     inactive
 #14: drive     inactive
 #15: drive     inactive
 #16: network   active
 #29: other     active
 #30: meatloaf  active
```

Your unrelated device list may differ. Leave those settings alone. Confirm:

```text
date
iec
iec 10
config devices.iec.8.enabled
config devices.iec.10.enabled
```

Expect 8 inactive/0, 10 active/1, and a correct local time if network synchronization was successful. The individual IEC query shows the virtual drive's current details. If the values changed back, verify which storage volume the config was read from, check errors in the save/reload response, and repeat the verification with the same card state.

## Test from the Commodore

Connect the IEC devices only after verifying their distinct numbers. Use native C128 BASIC 7 (not the serial console):

```basic
DIRECTORY U8
DIRECTORY U10
LOAD"ML:C128GUESTBOOK",10
RUN
```

For C64 or C128 GO64, the equivalent is:

```basic
LOAD"$",8
LIST
LOAD"$",10
LIST
LOAD"ML:C64GUESTBOOK",10
RUN
```

The directory depends on the current mount. On Commander X16 use LOAD"$",10 and LIST on an IEC-enabled configuration, then LOAD"ML:X16HELLO",10 and RUN. A physical X16 requires compatible IEC hardware; the emulator has its own Meatloaf integration. Direct URL alternatives (replace 10 if your actual unit differs):

```basic
LOAD"HTTP://PETSGI.ORG/ML/C128/GUESTBOOK",10
RUN
```

Use the C64 or X16 platform path for those machines. The shortcodes and direct PRG downloads were checked over HTTP; actual execution with this specific device arrangement is a hardware verification step. The author successfully retrieved Guestbook through physical Meatloaf. Stock VICE regression tests loaded and ran native clients on emulated device 10 with a separate disk on device 8, captured the exact POST command sequence for signing and Santa add/edit/check, and confirmed the device-8 disk was byte-for-byte unchanged (C64, native C128 40 and 80 columns). This is IEC routing evidence with local fixture disks and canned HTTP status, not an end-to-end Meatloaf firmware test. The physical dual-drive HTTP write remains a separate test.

## Use a physical disk for Perl128 and p8vi

PETSGI distributes Perl128 and p8vi, but neither depends on PETSGI at runtime. See [Perl128 distribution](https://petsgi.org/perl128.cgi), [Perl128 wiki](https://github.com/oodler577/perl128/wiki) and [p8vi upstream](https://github.com/p8ug/p8vi). On native C128 you can retrieve the menu with LOAD"ML:PERL128MENU",10 followed by RUN, or use the long URL. The interpreter alone is available as LOAD"ML:PERL128",10,1 and RUN. The editor alone is available as LOAD"ML:P8VI128",10,1 and RUN. A remote LOAD does not install a complete local environment.

For reliable local development, obtain the complete kit.d71 or kit.d81 from the distribution page, write it to a spare physical disk with your normal disk-image transfer tool, and boot the matching utilities from device 8. This keeps the interpreter, its chainloaded utilities, editor and working files together. The C128x editor also needs its supplied font.

```basic
LOAD"P8VI-C128.PRG",8,1
RUN
```

In p8vi press physical ESC for normal mode and the unshifted colon key to enter commands. Type each command followed by RETURN:

```text
:e hello.pl
:set ascii
:set lf
```

Press i, type print 42;, then ESC to leave insert mode. Enter :w and wait for the confirmation, then :q. The file should be ASCII SEQ, not a tokenized BASIC program. The physical ESC issue reported by the author is still a separate p8vi hardware test; RUN/STOP is an alternate escape documented for the editor. Don't assume a remote-loaded editor automatically writes to device 8: boot the local copy as above.

```basic
DIRECTORY U8
LOAD"PERL128.PRG",8,1
RUN
```

At the Perl128 prompt type:

```text
perl hello.pl
```

The expected output is 42. Working files stay on physical unit 8. Quit the editor before starting Perl128 because both may use bank 1. The workflow is proposed for the author's physical dual-device configuration, not yet a confirmed p8vi keyboard/save or Perl128 physical run.

## Network troubleshooting

Use ifconfig in the serial console to see the current IPv4 address. Try [http://meatloaf.local/](http://meatloaf.local/) or enter http:// followed by the assigned IPv4 address in your browser. The .local name uses multicast DNS (mDNS); some clients or networks block it. The direct address bypasses mDNS. Confirm the computer and Meatloaf are on the same reachable network. Wi-Fi association, an assigned IP address, HTTP/WebDAV access, mDNS discovery and SNTP time synchronization are distinct checks. On the tested device the HTTP server, WebDAV, mDNS, TCP console and SNTP initialized, and the device fetched Guestbook; the Windows browser could not yet reach its web interface. The USB terminal remained usable regardless. Do not publish your actual network addresses or credentials.

## Printable quick reference

| Task | Meatloaf serial console command |
| --- | --- |
| Connect | USB data cable → flash.meatloaf.cc → Connect! → Start Serial Monitor → ENTER |
| Inspect network | ifconfig |
| System details | sysinfo |
| Time and zone | date; config preferences.timezone |
| Central zone | config preferences.timezone America/Chicago |
| List IEC devices | iec |
| Enable drive 10 | config devices.iec.10.enabled 1 |
| Disable virtual drive 8 | config devices.iec.8.enabled 0 |
| Apply after each change | config load |
| Verify after power cycling | iec; iec 10; date |
| Restore device 8 (no other unit 8 attached) | config devices.iec.8.enabled 1; config load |
| Disable 10 again | config devices.iec.10.enabled 0; config load |

Enter each semicolon-separated entry as separate commands. FROM C128 BASIC use DIRECTORY U8 and DIRECTORY U10. LOAD an application from unit 10 and RUN; save your own source files on unit 8.

## Upstream resources and evidence

Meatloaf is the work of its upstream project and contributors. PETSGI is an independent Perl CGI application framework that uses its existing IEC-to-HTTP facilities.

- [Meatloaf firmware and documentation](https://github.com/idolpx/meatloaf)
- [Flash Meatloaf browser tool](https://flash.meatloaf.cc/)
- [IEC shell commands (reviewed source)](https://github.com/idolpx/meatloaf/blob/2e925425c3c0631b886e750f620ab019b9ea8dbf/lib/console/Commands/IECCommands.cpp)
- [PETSGI Meatloaf development POD](https://metacpan.org/pod/PETSGI::Manual::Meatloaf)
- [PETSGI Meatloaf device guide](https://petsgi.org/devices/meatloaf/)

The default settings, persistence and reload behavior were reviewed against upstream source commit 2e925425c3c0631b886e750f620ab019b9ea8dbf. The browser serial console and persistent unit 10/time zone were confirmed by the author on physical S3 hardware. PuTTY, third-party board variants, dual-drive application writes, and the local p8vi workflow require separate verification. No firmware or protocol change is required.
