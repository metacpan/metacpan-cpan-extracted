# Area Sections From the CMDB

A system's `areas` var says what the rows of area sections from other
distros should hold, such as a poudriere jail's version. Nothing sets
it up, `cmdb drift` only checks it. It works for any section, with a
[table of its own](../inventory.md#tables-of-their-own) or not.

```json
{ "areas": {
    "poudriere_jails": {
      "builder": { "version": "14.1-RELEASE", "arch": "amd64" } },
    "bastille_jails": {
      "db": { "ip": "192.0.2.20", "state": "running" } } } }
```

- Sections :: By name, as `inventory list -t` takes them.
- Rows :: By key, the values of the section's key fields joined by `|`,
  as the row's key shows it without the section, such as `builder` for
  `poudriere_jails|builder`, and `jail/www|nginx` for
  `jail/www|services|nginx`, a row inside a OSLVM.
- Fields :: Names to values. Values are compared as text, true and
  false as `1` and `0`, and a list as its items sorted and joined by
  commas.

A field that differs or is not set, or a row the instance does not
have, is drift. A section the last inventory skipped is unknown.
