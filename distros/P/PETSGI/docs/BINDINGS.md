# Device bindings

## PETdisk MAX

`PETSGI::Binding::PETdiskMax` implements the stock `petdisk.php` contract.

| Wire request | PETSGI operation |
|---|---|
| `GET ?d=1&p=N` | `DIRECTORY` |
| `GET ?file=X&l=1` | `STAT` |
| `GET ?file=X&s=A&e=B` | `READ` |
| `PUT ?f=X&n=1` | `CREATE` |
| `PUT ?f=X` | `APPEND` |
| `PUT ?f=X&u=1&s=A&e=B` | `UPDATE` |

PUT bodies marked `b64=1` are decoded before the application sees them.
Directory results are encoded as newline-delimited uppercase names in pages no
larger than approximately 512 bytes. A page containing only `\n` marks the end.

## Meatloaf

`PETSGI::Binding::Meatloaf` implements two interfaces.

### Compatibility path interface

A normal Meatloaf URL load becomes a `RESOLVE` operation. The file application
determines whether the path names a directory or a file. Directory responses are
encoded in the same broad format as the published Meatloaf PHP listing script:

- Commodore load address
- directory header line
- optional URL/path information lines
- file/directory entries with 256-byte block counts
- `BLOCKS FREE`

### Explicit query interface

PETSGI applications may also use:

```text
?op=directory&path=/
?op=read&file=MENU.PRG
?op=stat&file=MENU.PRG
?op=create&file=POST.SEQ
?op=append&file=POST.SEQ
?op=update&file=DISK.D64&s=0&e=256
```

Use GET or HEAD for read operations and POST or PUT for write operations.
Explicit query parameters cannot override the method's read/write semantics.
Both default POST and PUT map to CREATE. The body is passed as raw bytes.
The binding rejects repeated query parameters and truncated writes.
For X16 applications, set the target on both the binding and application.
See [Meatloaf developer manual](../lib/PETSGI/Manual/Meatloaf.pod) for
the pinned firmware's explicit HTTP client, CGI probe, and form recipes.

This interface is intentionally CGI/query oriented rather than a general REST
router. The normalized application request is the stable boundary.

## Why these are not one binding

PETdisk MAX performs stat-before-range reads and blockwise PUT writes. Meatloaf
can retrieve a URL directly and expects directory listings as executable BASIC
programs. Treating them as one protocol would hide important behavior and make
both implementations less accurate.
