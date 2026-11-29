# Contributing to DateTime-TimeZone-Local-Win32

Bug reports and pull requests are welcome on GitHub:
<https://github.com/dapink/DateTime-TimeZone-Local-Win32>

For security problems, please follow [SECURITY.md](SECURITY.md) instead of
opening a public issue.

## Reporting a Bug

Please open an issue and include:

- the version of this module, of Perl and of DateTime::TimeZone
  (`perl -MDateTime::TimeZone -e "print DateTime::TimeZone->VERSION"`)
- your Windows version and build (run `winver`)
- your Windows time zone name, from
  `reg query "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v TimeZoneKeyName`
- what you expected, and what happened instead, including any error message

## How the Time Zone Mapping Works

This module maps the Windows time zone name to an IANA time zone name. The
offsets and daylight saving rules come from DateTime::TimeZone, so a change to
a country's rules only needs a new DateTime::TimeZone release. This module
only needs a change when Windows adds or renames a time zone.

When adding a Windows time zone to the table:

1. If the Windows zone ID itself names an IANA zone, use that zone.
2. Otherwise, use the IANA zone for a city listed in the Windows display name.
3. A Windows zone whose intent is a fixed offset keeps its offset mapping
   (for example, Greenwich Standard Time maps to `GMT`).
4. Never remove an entry. Older versions of Windows report older names, and a
   machine may still be set to a zone Microsoft has marked obsolete.

Add a new name to the list at the end of `t/03-mapping-table.t` as well. That
test fails if a name in the table is missing from the list, or a name in the
list is missing from the table.

Please don't change an existing mapping unless it gives a wrong result. CLDR's
[windowsZones.xml](https://github.com/unicode-org/cldr/blob/main/common/supplemental/windowsZones.xml)
is a useful reference for new zones.

## Building and Testing

The distribution is built with [Dist::Zilla](https://dzil.org/). On Windows:

    cpanm Dist::Zilla
    dzil authordeps --missing | cpanm
    dzil listdeps --author --missing | cpanm
    dzil test

`dzil test` sets `AUTHOR_TESTING`, so it checks every Windows time zone in
your registry against the table, loads the IANA time zone each one maps to,
and compares each time zone's offsets with DateTime::TimeZone. If your
DateTime::TimeZone is too old to load one of them, that test fails; upgrade
it first (`cpanm DateTime::TimeZone`). The tests only read the registry, so
they need no administrator prompt. `dzil test --release` adds the release
tests that `dzil release` runs.

`t/02-registry-paths.t` tests the registry lookup for every Windows version
against an in-memory registry, so it and `t/03-mapping-table.t` also run
without Windows (they need only Try::Tiny):

    prove -l t/02-registry-paths.t t/03-mapping-table.t

Pull requests are also tested on a Windows runner with GitHub Actions.
