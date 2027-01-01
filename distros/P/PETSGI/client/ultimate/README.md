# PETSGI 0.008 · Ultimate hardware preview

## Run CGI-generated BASIC directly in RAM

[PETSGI-UCI.PRG](https://petsgi.org/downloads/ultimate/PETSGI-UCI.PRG) is the standalone bootstrap for the C64 Ultimate and an original C64 with Ultimate-II+. The program asks a Perl CGI for a new tokenized BASIC V2 program each time you choose a page. No disk writes, REU, plug-in or custom firmware are needed. Use [PETSGI.PRG](https://petsgi.org/downloads/ultimate/PETSGI.PRG) for signing the Guestbook, changing Santa letters and measuring transfers.

### Install once with FTP

1. Connect both computers to the same trusted network. For the C64U use Ethernet or Wi-Fi. Open its menu with Commodore + RESTORE. For the Ultimate-II+ use Ethernet and the cartridge's middle button. Note the Ultimate's IP address.
2. Press F2 (Shift + F1). Set **Command Interface** to **Enabled** in Memory or Memory & ROMs. Enable **FTP File Service** in Network Services & Timezone or Network Settings and save. Keep the service on your LAN. It uses unencrypted FTP on port 21.
3. On Windows, open Command Prompt in a writable folder. Change the example IP below. For an Ultimate with a Network Password, add `--user petsgi` to the FTP commands so curl prompts for it. Never include a password in a public URL.

```bat
set "ULT=192.168.1.64"
curl.exe -fsS -o PETSGI-UCI.PRG https://petsgi.org/downloads/ultimate/PETSGI-UCI.PRG
curl.exe -fsS --disable-epsv -T PETSGI-UCI.PRG ftp://%ULT%/Temp/PETSGI-UCI.PRG
curl.exe -fsS --disable-epsv -o CHECK.PRG ftp://%ULT%/Temp/PETSGI-UCI.PRG
fc.exe /b PETSGI-UCI.PRG CHECK.PRG
```

Expect a byte-for-byte match. With a graphical FTP client, choose plain FTP, passive mode and binary transfer. Anonymous login works when no Network Password is configured. Use an ordinary username and the configured password otherwise.

**Temp is a RAM disk.** For persistence, use `/Flash/PETSGI-UCI.PRG` instead of `/Temp/PETSGI-UCI.PRG` in both FTP commands only if Flash is listed, writable, has free space and you can safely create that filename. Leave ROM and configuration files untouched. Otherwise use writable storage listed by your device. Select the PRG in Disk File Browser and choose **Run**. Disable FTP after transfer. Check persistence by power cycling and launching again.

### Physical checks at 1 MHz

- At startup choose **U** for built-in networking or **C** for the cartridge. **RETURN** accepts the suggested profile. Expect PETSGI PROGRAMS and the correct machine. If the probe fails, check the IP and Command Interface, then press **R**.
- **1** opens Hello. **B** brings back the menu. **2** shows UTC. Wait a few seconds and press **R**. Each refresh runs a new BASIC program with a later time.
- From the menu press **3**, **N**, **N**, **P**. Confirm the second slide reappears. **4** shows the latest Santa letter and **5** shows the latest postcard. These two pages are read-only.
- Press **U** on the downloaded menu to open a URL, or **L** on the startup screen. Enter `PETSGI.ORG/UCI/C64U/PRG?P=2` or `PETSGI.ORG/UCI/C64/PRG?P=2` and press RETURN. The loader folds input to lowercase. Only use trusted HTTP servers. The accepted form is `http://host[:port]/path[?p=0..7]`, up to 96 characters. The scheme may be omitted. The selected path supplies all following pages.
- Press **Q** for READY, then enter `PRINT 2+2`. Expect 4. Record machine, firmware, connection, PAL/NTSC, key sequence and any error. If you used RUN/STOP to interrupt BASIC, use `RUN` then **Q** for a clean exit or reset the computer.
- To test disk startup instead, mount the supplied D64 as drive 8 and enter `LOAD"PETSGI-UCI",8` followed by `RUN`. Only the bootstrap needs a local file. Downloaded page files rely on its resident SYS table.

The launcher's TCP connection uses plain HTTP. A strict BASIC grammar limits accepted code. It cannot authenticate the server. Do not send private information. See the [C64U manual](https://downloads.commodore.net/documentation/C64U/c64cu-user-guide-1.2.pdf#page=151) and [Ultimate-II+ guide](https://1541u-documentation.readthedocs.io/en/latest/quick_guide.html).

## Local data client and diagnostics

Start with PETSGI.PRG. It contains all six applications. Each app also has its own launcher. Each launcher is self-contained and includes the same network driver and a way back to the menu. No additional disk files are needed after startup.

1. Connect a stock Commodore 64 Ultimate to Ethernet or Wi-Fi, or connect an original C64 with an Ultimate-II+ cartridge to Ethernet. Allow time for DHCP.
2. In the Ultimate configuration enable **Command Interface**, usually under Memory or Memory & ROMs. The SoftIEC drive setting is separate. Leave remote control services off if you do not use them. No custom ROM, firmware, PC, Meatloaf, REU or turbo is required.
3. Put PETSGI.PRG on USB and run it from the Ultimate file browser. Alternatively mount PETSGI.d64 as drive 8, type `LOAD"PETSGI",8`, press RETURN, then type `RUN` and press RETURN. Use your actual drive number.
4. Check the machine shown at the top before signing. Press U for C64 Ultimate or C for C64 with Ultimate-II+. Unknown hardware prompts for this choice. Press 6 then T to verify connectivity.

| Key | Direct program | Test |
| --- | --- | --- |
| 1 | HELLO.PRG | Read the Perl greeting and machine name. |
| 2 | STATUS.PRG | Check UTC. R fetches an update. |
| 3 | CONFERENCE.PRG | N and P move between three pages. |
| 4 | SANTA.PRG | Browse, add, check twice, edit and inspect the workshop with W. |
| 5 | GUESTBOOK.PRG | Read postcards and sign the shared book. |
| 6 | UCIDIAG.PRG | See the model and local IP. T checks Hello and validates 257 and 4,096 bytes. R reconnects. |

B backs out of a screen. Q at the main menu returns to BASIC. Use cursor up/down and RETURN to read a record. N and P change pages. A adds a letter or greeting. Use RETURN after each field, DEL to erase a character, HOME to clear the field, RUN/STOP to cancel and Y to save. Enter letters, digits, spaces, periods, apostrophes or hyphens. Santa allows 22 characters per field and Guestbook allows 24. Use C and Y on your letter for each of two checks. E edits the letter and resets both checks after saving.

**These are live public lists over plain HTTP.** Use fictional data. Never send secrets. After an uncertain save press RETURN to look up just the receipt. Check the browser before trying again. On 409 reopen the current record. Verify via [Guestbook](https://petsgi.org/cgi-bin/web/guestbook.cgi) or [Santa](https://petsgi.org/cgi-bin/web/santa.cgi).

## Optional experiments

At the main menu K then Y reserves and overwrites 8 KiB of REU bank 0 ($C000–$DFFF). Only use disposable memory. K again disables caching. The previous bytes cannot be recovered. Only Conference uses this cache. Change two pages with N, then return with P. Compare REU ticks to R for a fresh TCP load. A missing or invalid cache falls back to ordinary reads.

In Diagnostics H then Y asks firmware with HTTP target $06 for one additional Hello GET. Leave this optional test until last. Older firmware has known problems with incomplete HTTP responses. The ordinary applications use TCP target $03 exclusively. No application sends a HEAD request. The driver supports plain HTTP. No code received over the network is run.

## Build and test

Requires Python 3.9+, cc65 including cl65 and ca65, and VICE c1541. Run from the kit root or PETSGI checkout, using a new output directory.

    python3 client/ultimate/build.py /tmp/ultimate-build
    cd /tmp/ultimate-build/build
    sha256sum -c SHA256SUMS.txt

The seven data client PRGs share a code image with a single startup selector byte. The builder checks $0801, the BASIC SYS entry and every PETSCII directory name, then reads every program back from the D64. The ZIP contains the complete client source. For the server, the private VICE integration fixture and full documentation use the [PETSGI source](https://github.com/oodler577/p5-PETSGI/tree/ultimate-008) and PETSGI::Manual::Ultimate. The driver notes are in `client/ultimate/README-net.md` inside the kit.

This is an experimental hardware preview. A successful simulated run cannot qualify a physical Ultimate. [Machine guides and printable test sheet](https://petsgi.org/uci/).

Copyright 2026 Brett Estrade. This PETSGI client is free software under the same terms as Perl 5. cc65 runtime components remain under their [upstream license](https://github.com/cc65/cc65/blob/master/LICENSE).
