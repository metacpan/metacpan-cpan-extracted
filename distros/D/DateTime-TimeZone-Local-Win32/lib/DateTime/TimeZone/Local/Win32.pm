package DateTime::TimeZone::Local::Win32;
$DateTime::TimeZone::Local::Win32::VERSION = '2.10';
use 5.006;

use strict;
use warnings;

use Try::Tiny;
use Win32::TieRegistry 0.27 ( 'KEY_READ', Delimiter => q{/} );

use parent 'DateTime::TimeZone::Local';

sub Methods { return qw( FromEnv FromRegistry ) }

sub EnvVars { return 'TZ' }

{
    # This list comes (mostly) in the zipball for the Chronos project
    # - a Smalltalk datetime library. Thanks, Chronos!
    #
    # Never remove an entry from this table. Older versions of Windows
    # report older zone names (for example 'Pacific' or 'Tasmania',
    # without 'Standard Time'), and a machine may still be set to a zone
    # Microsoft has since marked obsolete. Only add or correct entries.
    my %WinToIANA = (
        'Afghanistan'                     => 'Asia/Kabul',
        'Afghanistan Standard Time'       => 'Asia/Kabul',
        'Alaskan'                         => 'America/Anchorage',
        'Alaskan Standard Time'           => 'America/Anchorage',
        'Alberta Standard Time'           => 'America/Edmonton',
        'Aleutian Standard Time'          => 'America/Adak',
        'Altai Standard Time'             => 'Asia/Barnaul',
        'Arab'                            => 'Asia/Riyadh',
        'Arab Standard Time'              => 'Asia/Riyadh',
        'Arabian'                         => 'Asia/Muscat',
        'Arabian Standard Time'           => 'Asia/Muscat',
        'Arabic Standard Time'            => 'Asia/Baghdad',
        'Argentina Standard Time'         => 'America/Argentina/Buenos_Aires',
        'Armenian Standard Time'          => 'Asia/Yerevan',
        'Astrakhan Standard Time'         => 'Europe/Astrakhan',
        'Atlantic'                        => 'America/Halifax',
        'Atlantic Standard Time'          => 'America/Halifax',
        'AUS Central'                     => 'Australia/Darwin',
        'AUS Central Standard Time'       => 'Australia/Darwin',
        'Aus Central W. Standard Time'    => 'Australia/Eucla',
        'AUS Eastern'                     => 'Australia/Sydney',
        'AUS Eastern Standard Time'       => 'Australia/Sydney',
        'Azerbaijan Standard Time'        => 'Asia/Baku',
        'Azores'                          => 'Atlantic/Azores',
        'Azores Standard Time'            => 'Atlantic/Azores',
        'Bahia Standard Time'             => 'America/Bahia',
        'Bangkok'                         => 'Asia/Bangkok',
        'Bangkok Standard Time'           => 'Asia/Bangkok',
        'Bangladesh Standard Time'        => 'Asia/Dhaka',
        'Beijing'                         => 'Asia/Shanghai',
        'Belarus Standard Time'           => 'Europe/Minsk',
        'Bougainville Standard Time'      => 'Pacific/Bougainville',
        'British Columbia Standard Time'  => 'America/Vancouver',
        'Canada Central'                  => 'America/Regina',
        'Canada Central Standard Time'    => 'America/Regina',
        'Cape Verde Standard Time'        => 'Atlantic/Cape_Verde',
        'Caucasus'                        => 'Asia/Yerevan',
        'Caucasus Standard Time'          => 'Asia/Yerevan',
        'Cen. Australia'                  => 'Australia/Adelaide',
        'Cen. Australia Standard Time'    => 'Australia/Adelaide',
        'Central'                         => 'America/Chicago',
        'Central America Standard Time'   => 'America/Tegucigalpa',
        'Central Asia'                    => 'Asia/Bishkek',
        'Central Asia Standard Time'      => 'Asia/Bishkek',
        'Central Brazilian Standard Time' => 'America/Cuiaba',
        'Central Europe'                  => 'Europe/Prague',
        'Central Europe Standard Time'    => 'Europe/Prague',
        'Central European'                => 'Europe/Belgrade',
        'Central European Standard Time'  => 'Europe/Warsaw',
        'Central Pacific'                 => 'Pacific/Guadalcanal',
        'Central Pacific Standard Time'   => 'Pacific/Guadalcanal',
        'Central Standard Time'           => 'America/Chicago',
        'Central Standard Time (Mexico)'  => 'America/Mexico_City',
        'Chatham Islands Standard Time'   => 'Pacific/Chatham',
        'China'                           => 'Asia/Shanghai',
        'China Standard Time'             => 'Asia/Shanghai',
        'Cuba Standard Time'              => 'America/Havana',
        'Dateline'                        => '-1200',
        'Dateline Standard Time'          => '-1200',
        'E. Africa'                       => 'Africa/Nairobi',
        'E. Africa Standard Time'         => 'Africa/Nairobi',
        'E. Australia'                    => 'Australia/Brisbane',
        'E. Australia Standard Time'      => 'Australia/Brisbane',
        'E. Europe'                       => 'Europe/Helsinki',
        'E. Europe Standard Time'         => 'Europe/Chisinau',
        'E. South America'                => 'America/Sao_Paulo',
        'E. South America Standard Time'  => 'America/Sao_Paulo',
        'Easter Island Standard Time'     => 'Pacific/Easter',
        'Eastern'                         => 'America/New_York',
        'Eastern Standard Time'           => 'America/New_York',
        'Eastern Standard Time (Mexico)'  => 'America/Cancun',
        'Egypt'                           => 'Africa/Cairo',
        'Egypt Standard Time'             => 'Africa/Cairo',
        'Ekaterinburg'                    => 'Asia/Yekaterinburg',
        'Ekaterinburg Standard Time'      => 'Asia/Yekaterinburg',
        'Fiji'                            => 'Pacific/Fiji',
        'Fiji Standard Time'              => 'Pacific/Fiji',
        'FLE'                             => 'Europe/Helsinki',
        'FLE Standard Time'               => 'Europe/Helsinki',
        'Georgian Standard Time'          => 'Asia/Tbilisi',
        'GFT'                             => 'Europe/Athens',
        'GFT Standard Time'               => 'Europe/Athens',
        'GMT'                             => 'Europe/London',
        'GMT Standard Time'               => 'Europe/London',
        'Greenland Standard Time'         => 'America/Godthab',
        'Greenwich'                       => 'GMT',
        'Greenwich Standard Time'         => 'GMT',
        'GTB'                             => 'Europe/Athens',
        'GTB Standard Time'               => 'Europe/Athens',
        'Haiti Standard Time'             => 'America/Port-au-Prince',
        'Hawaiian'                        => 'Pacific/Honolulu',
        'Hawaiian Standard Time'          => 'Pacific/Honolulu',
        'India'                           => 'Asia/Calcutta',
        'India Standard Time'             => 'Asia/Kolkata',
        'Iran'                            => 'Asia/Tehran',
        'Iran Standard Time'              => 'Asia/Tehran',
        'Israel'                          => 'Asia/Jerusalem',
        'Israel Standard Time'            => 'Asia/Jerusalem',
        'Jordan Standard Time'            => 'Asia/Amman',
        'Kaliningrad Standard Time'       => 'Europe/Kaliningrad',
        'Kamchatka Standard Time'         => 'Asia/Kamchatka',
        'Korea'                           => 'Asia/Seoul',
        'Korea Standard Time'             => 'Asia/Seoul',
        'Libya Standard Time'             => 'Africa/Tripoli',
        'Line Islands Standard Time'      => 'Pacific/Kiritimati',
        'Lord Howe Standard Time'         => 'Australia/Lord_Howe',
        'Magadan Standard Time'           => 'Asia/Magadan',
        'Magallanes Standard Time'        => 'America/Punta_Arenas',
        'Manitoba Standard Time'          => 'America/Winnipeg',
        'Marquesas Standard Time'         => 'Pacific/Marquesas',
        'Mauritius Standard Time'         => 'Indian/Mauritius',
        'Mexico'                          => 'America/Mexico_City',
        'Mexico Standard Time'            => 'America/Mexico_City',
        'Mexico Standard Time 2'          => 'America/Mazatlan',
        'Mid-Atlantic'                    => 'Atlantic/South_Georgia',
        'Mid-Atlantic Standard Time'      => 'Atlantic/South_Georgia',
        'Middle East Standard Time'       => 'Asia/Beirut',
        'Montevideo Standard Time'        => 'America/Montevideo',
        'Morocco Standard Time'           => 'Africa/Casablanca',
        'Mountain'                        => 'America/Denver',
        'Mountain Standard Time'          => 'America/Denver',
        'Mountain Standard Time (Mexico)' => 'America/Mazatlan',
        'Myanmar Standard Time'           => 'Asia/Rangoon',
        'N. Central Asia Standard Time'   => 'Asia/Novosibirsk',
        'Namibia Standard Time'           => 'Africa/Windhoek',
        'Nepal Standard Time'             => 'Asia/Katmandu',
        'New Zealand'                     => 'Pacific/Auckland',
        'New Zealand Standard Time'       => 'Pacific/Auckland',
        'Newfoundland'                    => 'America/St_Johns',
        'Newfoundland Standard Time'      => 'America/St_Johns',
        'Norfolk Standard Time'           => 'Pacific/Norfolk',
        'North Asia East Standard Time'   => 'Asia/Irkutsk',
        'North Asia Standard Time'        => 'Asia/Krasnoyarsk',
        'North Korea Standard Time'       => 'Asia/Pyongyang',
        'Omsk Standard Time'              => 'Asia/Omsk',
        'Pacific'                         => 'America/Los_Angeles',
        'Pacific SA'                      => 'America/Santiago',
        'Pacific SA Standard Time'        => 'America/Santiago',
        'Pacific Standard Time'           => 'America/Los_Angeles',
        'Pacific Standard Time (Mexico)'  => 'America/Tijuana',
        'Pakistan Standard Time'          => 'Asia/Karachi',
        'Paraguay Standard Time'          => 'America/Asuncion',
        'Prague Bratislava'               => 'Europe/Prague',
        'Qyzylorda Standard Time'         => 'Asia/Qyzylorda',
        'Romance'                         => 'Europe/Paris',
        'Romance Standard Time'           => 'Europe/Paris',
        'Russia Time Zone 10'             => 'Asia/Srednekolymsk',
        'Russia Time Zone 11'             => 'Asia/Anadyr',
        'Russia Time Zone 3'              => 'Europe/Samara',
        'Russian'                         => 'Europe/Moscow',
        'Russian Standard Time'           => 'Europe/Moscow',
        'SA Eastern'                      => 'America/Cayenne',
        'SA Eastern Standard Time'        => 'America/Cayenne',
        'SA Pacific'                      => 'America/Bogota',
        'SA Pacific Standard Time'        => 'America/Bogota',
        'SA Western'                      => 'America/Guyana',
        'SA Western Standard Time'        => 'America/Guyana',
        'Saint Pierre Standard Time'      => 'America/Miquelon',
        'Sakhalin Standard Time'          => 'Asia/Sakhalin',
        'Samoa'                           => 'Pacific/Apia',
        'Samoa Standard Time'             => 'Pacific/Apia',
        'Sao Tome Standard Time'          => 'Africa/Sao_Tome',
        'Saratov Standard Time'           => 'Europe/Saratov',
        'Saudi Arabia'                    => 'Asia/Riyadh',
        'Saudi Arabia Standard Time'      => 'Asia/Riyadh',
        'SE Asia'                         => 'Asia/Bangkok',
        'SE Asia Standard Time'           => 'Asia/Bangkok',
        'Singapore'                       => 'Asia/Singapore',
        'Singapore Standard Time'         => 'Asia/Singapore',
        'South Africa'                    => 'Africa/Harare',
        'South Africa Standard Time'      => 'Africa/Harare',
        'South Sudan Standard Time'       => 'Africa/Juba',
        'Sri Lanka'                       => 'Asia/Colombo',
        'Sri Lanka Standard Time'         => 'Asia/Colombo',
        'Sudan Standard Time'             => 'Africa/Khartoum',
        'Syria Standard Time'             => 'Asia/Damascus',
        'Sydney Standard Time'            => 'Australia/Sydney',
        'Taipei'                          => 'Asia/Taipei',
        'Taipei Standard Time'            => 'Asia/Taipei',
        'Tasmania'                        => 'Australia/Hobart',
        'Tasmania Standard Time'          => 'Australia/Hobart',
        'Tocantins Standard Time'         => 'America/Araguaina',
        'Tokyo'                           => 'Asia/Tokyo',
        'Tokyo Standard Time'             => 'Asia/Tokyo',
        'Tomsk Standard Time'             => 'Asia/Tomsk',
        'Tonga Standard Time'             => 'Pacific/Tongatapu',
        'Transbaikal Standard Time'       => 'Asia/Chita',
        'Turkey Standard Time'            => 'Europe/Istanbul',
        'Turks And Caicos Standard Time'  => 'America/Grand_Turk',
        'Ulaanbaatar Standard Time'       => 'Asia/Ulaanbaatar',
        'US Eastern'                      => 'America/Indianapolis',
        'US Eastern Standard Time'        => 'America/Indianapolis',
        'US Mountain'                     => 'America/Phoenix',
        'US Mountain Standard Time'       => 'America/Phoenix',
        'UTC'                             => 'UTC',
        'UTC+13'                          => '+1300',
        'UTC+12'                          => '+1200',
        'UTC-02'                          => '-0200',
        'UTC-08'                          => '-0800',
        'UTC-09'                          => '-0900',
        'UTC-11'                          => '-1100',
        'Venezuela Standard Time'         => 'America/Caracas',
        'Vladivostok'                     => 'Asia/Vladivostok',
        'Vladivostok Standard Time'       => 'Asia/Vladivostok',
        'Volgograd Standard Time'         => 'Europe/Volgograd',
        'W. Australia'                    => 'Australia/Perth',
        'W. Australia Standard Time'      => 'Australia/Perth',
        'W. Central Africa Standard Time' => 'Africa/Luanda',
        'W. Europe'                       => 'Europe/Berlin',
        'W. Europe Standard Time'         => 'Europe/Berlin',
        'W. Mongolia Standard Time'       => 'Asia/Hovd',
        'Warsaw'                          => 'Europe/Warsaw',
        'West Asia'                       => 'Asia/Karachi',
        'West Asia Standard Time'         => 'Asia/Tashkent',
        'West Bank Standard Time'         => 'Asia/Gaza',
        'West Pacific'                    => 'Pacific/Guam',
        'West Pacific Standard Time'      => 'Pacific/Guam',
        'Western Brazilian Standard Time' => 'America/Rio_Branco',
        'Yakutsk'                         => 'Asia/Yakutsk',
        'Yakutsk Standard Time'           => 'Asia/Yakutsk',
        'Yukon Standard Time'             => 'America/Whitehorse',
    );

    sub _WindowsToIANA {
        my $class = shift;

        my $win_name = shift;

        # On Windows 2008 Server, there is additional junk after a
        # null character.
        $win_name =~ s/\0.*$//s
            if defined $win_name;

        return unless defined $win_name;

        return $WinToIANA{$win_name};
    }

    sub FromRegistry {
        my $class = shift;

        my $win_name = $class->_FindWindowsTZName();

        return unless defined $win_name;

        # On Windows 2008 Server, there is additional junk after a
        # null character. Strip it here too, so that the errors below
        # show only the name.
        $win_name =~ s/\0.*$//s;

        return if $win_name eq q{};

        # If this returns nothing, TimeZone() in DateTime::TimeZone::Local
        # dies with only "Cannot determine local time zone". Say what is
        # wrong and how to fix it instead, starting with the same words.
        my $iana = $class->_WindowsToIANA($win_name);

        die 'Cannot determine local time zone: the Windows time zone'
            . " '$win_name' is not known to "
            . __PACKAGE__ . q{ } . _VersionOf(__PACKAGE__)
            . '. Install the latest version (cpanm ' . __PACKAGE__ . ')'
            . ' or, in your program, set $ENV{TZ} to an IANA time zone'
            . ' name such as America/New_York (see the documentation of'
            . ' this module). If the latest version does'
            . ' not know it either, please report it at'
            . " https://github.com/dapink/DateTime-TimeZone-Local-Win32/issues\n"
            unless defined $iana;

        my $tz;
        if ( $class->_IsValidName($iana) ) {
            $tz = try {
                local $SIG{__DIE__};
                DateTime::TimeZone->new( name => $iana );
            };
        }

        die 'Cannot determine local time zone: the Windows time zone'
            . " '$win_name' maps to the IANA time zone '$iana', which"
            . ' DateTime::TimeZone ' . _VersionOf('DateTime::TimeZone')
            . ' cannot load. A newer DateTime::TimeZone may be needed'
            . ' (cpanm DateTime::TimeZone); or, in your program, set'
            . ' $ENV{TZ} to an IANA time zone name it knows (see the'
            . ' documentation of ' . __PACKAGE__ . ").\n"
            unless $tz;

        return $tz;
    }
}

# The version of a loaded module, for error messages. In a source
# checkout Dist::Zilla has not added $VERSION yet.
sub _VersionOf {
    my $module = shift;

    my $version = $module->VERSION();

    return defined $version ? $version : 'in development';
}

sub _FindWindowsTZName {
    my $class = shift;

    my $LMachine = $Registry->Open( 'LMachine/', { Access => KEY_READ } )
        or return;

    my $TimeZoneInfo = $LMachine->{
        'SYSTEM/CurrentControlSet/Control/TimeZoneInformation/'}
        or return;

    # Windows Vista, Windows 2008 Server and newer
    my $key_name = $TimeZoneInfo->{'/TimeZoneKeyName'};
    if ( defined $key_name ) {

        # On Windows 2008 Server, there is additional junk after a
        # null character.
        $key_name =~ s/\0.*$//s;

        return $key_name if $key_name ne q{};
    }

    my $standard_name = $TimeZoneInfo->{'/StandardName'};
    $standard_name =~ s/\0.*$//s
        if defined $standard_name;

    return unless defined $standard_name && $standard_name ne q{};

    my $AllTimeZones =

        # Windows NT, Windows 2000, Windows XP, Windows 2003 Server
        $LMachine->{
        'SOFTWARE/Microsoft/Windows NT/CurrentVersion/Time Zones/'}

        # Windows 95, Windows 98, Windows Millennium Edition
        || $LMachine->{
        'SOFTWARE/Microsoft/Windows/CurrentVersion/Time Zones/'}
        or return;

    foreach my $zone ( $AllTimeZones->SubKeyNames() ) {

        # MUI_Std is for Windows Vista and newer with no TimeZoneKeyName,
        # where StandardName is a resource string such as "@tzres.dll,-112".
        foreach my $value (qw( Std MUI_Std )) {
            my $name = $AllTimeZones->{"$zone/$value"};

            return $zone
                if defined $name && $name eq $standard_name;
        }
    }

    return;
}

1;

# ABSTRACT: Determine the local system's time zone on Windows

__END__

=pod

=encoding UTF-8

=head1 NAME

DateTime::TimeZone::Local::Win32 - Determine the local system's time zone on Windows

=head1 VERSION

version 2.10

=head1 SYNOPSIS

  my $tz = DateTime::TimeZone->new( name => 'local' );

  my $tz = DateTime::TimeZone::Local->TimeZone();

=head1 DESCRIPTION

This module provides methods for determining the local time zone on a
Windows platform.

=head1 REQUIREMENTS

This module is used by DateTime::TimeZone, which lists it as a
prerequisite on Windows, so it is installed with DateTime::TimeZone. It
does not list DateTime::TimeZone as a prerequisite,
because that would be circular: install DateTime (which installs
DateTime::TimeZone) to use it. Until DateTime is installed, the tests
that need it are skipped.

=head1 HOW THE TIME ZONE IS DETERMINED

This class tries the following methods of determining the local time
zone:

=over 4

=item * $ENV{TZ}

It checks C<< $ENV{TZ} >>. A time zone name that DateTime::TimeZone
accepts is used. Anything else, such as a POSIX rule string like
C<CET-1CEST,M3.5.0,M10.5.0/3>, is ignored and the registry is used.

=item * Windows Registry

When using the registry, we look for the Windows time zone and use a
mapping to translate this to an IANA time zone name.

=over 8

=item * Windows Vista, 2008 Server and newer Windows operating systems

We read the value TimeZoneKeyName in
"SYSTEM/CurrentControlSet/Control/TimeZoneInformation/". If it is set,
we use it to look up the IANA time zone name in our mapping. On Windows
2008 Server the value has extra data after a null character, which we
remove.

=item * Windows NT, Windows 2000, Windows XP, Windows 2003 Server

We look in "SOFTWARE/Microsoft/Windows NT/CurrentVersion/Time Zones/"
and loop through all of its sub keys.

For each sub key, we compare its Std value with the value
StandardName in "SYSTEM/CurrentControlSet/Control/TimeZoneInformation/".
The sub key that matches gives us the I<English> name of the Windows
time zone, which we use to look up the IANA time zone name.

On Windows Vista and newer without TimeZoneKeyName, StandardName is a
resource string such as "@tzres.dll,-112", so we compare it with each
sub key's MUI_Std value as well.

=item * Windows 95, Windows 98, Windows Millennium Edition

The algorithm is the same as for NT, but we loop through the sub keys
of "SOFTWARE/Microsoft/Windows/CurrentVersion/Time Zones/"

=back

=back

The name of the returned time zone can differ from the name in our
mapping, because DateTime::TimeZone resolves links. For example,
Greenland Standard Time maps to America/Godthab, and DateTime::TimeZone
2.39 and newer name that time zone America/Nuuk. Windows time zones
that are a fixed offset, such as Dateline Standard Time, have an offset
as their name, such as C<-1200>.

=head1 IF THE TIME ZONE CANNOT BE DETERMINED

If Windows is set to a time zone that this module does not know, or
whose IANA time zone the installed DateTime::TimeZone cannot load, the
lookup dies with a message that starts with "Cannot determine local
time zone", names the Windows time zone, and says what to upgrade.
This usually means Windows has a time zone that is newer than this
module or than DateTime::TimeZone. To see which Windows time zone this
machine is set to:

  reg query "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v TimeZoneKeyName

If the message does not name a Windows time zone, this module may have
failed to load; this command shows why:

  perl -MDateTime::TimeZone::Local::Win32 -e1

If you cannot upgrade yet, name the time zone in your program. Either
pass an IANA name instead of "local":

  my $tz = DateTime::TimeZone->new( name => 'America/New_York' );

or set C<TZ> only while the local time zone is looked up. C<TZ> is
checked before the registry:

  my $tz = do {
      local $ENV{TZ} = 'America/New_York';
      DateTime::TimeZone->new( name => 'local' );
  };

Do not set C<TZ> to an IANA name for the whole machine or in a Command
Prompt. The Windows C runtime reads C<TZ> in its own format (such as
EST5EDT) and does not understand IANA names, so Perl's own
C<localtime>, and other programs started from that prompt, show the
wrong time.

=head1 AUTHORS

=over 4

=item *

David Pinkowitz <dapink_cpan@pinkowitz.com>

=item *

Dave Rolsky <autarch@urth.org>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2007-2014 Dave Rolsky <autarch@urth.org>
Copyright (C) 2014-2026 by David Pinkowitz <dapink_cpan@pinkowitz.com>

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
