# PETdisk MAX file service

The original firmware-facing PHP implementation is [Bitfixer's petdisk.php](https://github.com/bitfixer/petdisk-max/blob/main/www/petdisk.php). The PETSGI Perl equivalent is `cgi-bin/pet40/petdisk-max/petdisk.cgi`, backed by `PETSGI::App::PETdiskFiles` and the PETdisk MAX binding. It is an independent implementation of the wire protocol, not a copy of the PHP source.

Set `PETSGI_PETDISK_ROOT` to a dedicated directory outside the public document root. Populate a new directory with:

    perl tools/make-petdisk-demo.pl /path/to/petdisk-files

The file service exposes only flat PRG, SEQ and D64 file names using a restricted ASCII alphabet. Directory listing, case-insensitive length lookup, byte ranges, TIME, and optional sequential create/append and ranged updates are supported. Public instances default to read-only. Enable PUT only on an explicitly controlled private endpoint with `PETSGI_PETDISK_WRITE=1`; the protocol does not authenticate callers. Do not make the demo or the CGI source directory writable. This is not a general-purpose remote filesystem, and error handling and malformed requests intentionally differ from upstream.

Public reference endpoint: <http://89.40.31.51/cgi-bin/pet40/petdisk-max/petdisk.cgi>.

Configure unit 8 using the full example CFG at the [PET guide](http://89.40.31.51/pet40/petdisk-max/). At BASIC READY:

    LOAD"$",8
    LIST
    LOAD"HELLO",8
    RUN

Use the firmware-enabled VICE BAT or your physical PETdisk MAX with real Wi-Fi values. The local archive cannot include your Wi-Fi passwords. The other demo mappings remain unit 9 Santa, 10 conference, and 11 pilot. On physical hardware replace the unit 8 line with 8,SD0 if you need the local SD card instead. The modified VICE beta supports network units 8–11 only.

## Verification

`t/110-petdisk-file-service.t` exercises disposable files including read-only and method guards. A separate upstream comparison used PHP 8.4.27 and an unmodified upstream petdisk.php with SHA-256 `a996d9193436e7920e5c69073916d6ed810e624b60d6cb78bc25292850beb03f`. Seventeen valid directory/length/read/create/append/update requests matched exact status and body bytes, TIME matched its date format, and the resulting file contents matched. The comparison tool takes an upstream PHP file you obtained separately and uses a disposable Docker container and file roots. This does not establish equivalence for all PHP behavior or physical hardware interoperability.

    python3 tools/compare-petdisk-php.py --php /path/to/petdisk.php

The comparison is an optional maintainer test; Perl installation does not require Python, PHP, or Docker.
