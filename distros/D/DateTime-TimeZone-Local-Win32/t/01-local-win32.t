use strict;
use warnings;

use constant {
    # The first DateTime::TimeZone that no longer ships its own copy of
    # this module.
    DT_TZ_FLOOR => '1.80',
    SECONDS_PER_HOUR => 60 * 60,
    MINUTES_PER_HOUR => 60,
};

use Test::More 0.88;

# DateTime::TimeZone installs this module on Windows, so on a new machine this
# module is tested before DateTime is installed. Skip only in that case.
eval {
    require DateTime;
    require DateTime::TimeZone::Local;
    1;
} or do {
    # First line only, without the long @INC list.
    ( my $why = $@ ) =~ s/(?: in \@INC|\n).*//s;
    plan skip_all =>
        "These tests run only when DateTime and DateTime::TimeZone are present ($why).";
};

# Outside the eval, so that a module that does not load fails the test.
require DateTime::TimeZone::Local::Win32;

{
    # A git checkout of DateTime::TimeZone has no version; treat it as new
    # enough.
    my $dt_tz_version = DateTime::TimeZone->VERSION();
    if ( defined $dt_tz_version
        && !eval { DateTime::TimeZone->VERSION(DT_TZ_FLOOR); 1 } ) {
        plan skip_all => "These tests need DateTime::TimeZone "
            . DT_TZ_FLOOR . " or newer; $dt_tz_version is installed.";
    }
}

my $Registry;

use Win32::TieRegistry 0.27 ( TiedRef => \$Registry, Delimiter => q{/} );

# The test only reads the registry. It never changes this machine's time zone
# setting, so it needs no administrator rights.

my $WindowsTZKey;
my $TZDataDifference;

# Windows time zones whose IANA time zone the installed DateTime::TimeZone
# cannot load, reported once after all the zones are tested.
my %Unloadable;

# This machine's own time zone, looked up the way DateTime::TimeZone does. If
# Windows has a time zone newer than this module, that should not fail an
# ordinary install, so it is a diag except for the author.
{
    my $tz = eval { DateTime::TimeZone::Local::Win32->FromRegistry() };
    my $error = $@;

    if ($tz) {
        pass( "this machine's Windows time zone gives the IANA time zone '"
                . $tz->name() . q{'} );
    }
    else {
        $error = "Cannot determine local time zone: no Windows time zone was found in the registry.\n"
            if $error eq '';
        diag( "On this machine: $error" );
        fail("this machine's Windows time zone gives an IANA time zone")
            if $ENV{'AUTHOR_TESTING'};
    }
}

{
    foreach my $win_tz_name ( windows_tz_names() ) {
        SKIP: {
            unless ( $ENV{'AUTOMATED_TESTING'}
                || $ENV{'RELEASE_TESTING'}
                || $ENV{'AUTHOR_TESTING'} ) {
                skip (
                    "$win_tz_name - Windows time zone in the table (automated, release or author testing only)",
                    4
                );
            }
            test_windows_zone( $win_tz_name, undef );
        }
    }

    my $denver_time_zone_with_newlines = join( '', "Mountain Standard Time", map { chr } qw(  0 10 0 0 0 0 0 0
        82 0 0 0 63 32 0 0 63 120 0 0 32 0 0 0 72 0 0 0 64 116 122 114 101 115
        46 100 108 108 44 45 49 57 50 0 0 0 0 0 1 0 0 0 63 13 0 0 63 63 63 0 63
        13 0 0 1 0 0 0 64 116 122 114 101 115 46 100 108 108 44 45 49 57 49 0 72
        0 0 0 0 0 0 0 63 120 0 0 213 63 63 0 0 0 0 0 0 ) );

    # We test these explicitly because we want to make sure that at
    # least a few known names do work, rather than just relying on
    # looping through a list.
    foreach my $pair (
        [ 'Eastern Standard Time',  'America/New_York' ],
        [ 'Dateline Standard Time', '-1200' ],
        [ 'Israel Standard Time',   'Asia/Jerusalem' ],
        [ $denver_time_zone_with_newlines, 'America/Denver' ],
        ) {
        test_windows_zone( @{$pair} );
    }
}

# Without TimeZoneKeyName, _FindWindowsTZName compares StandardName with each
# time zone's Std and MUI_Std values. On Windows Vista and newer StandardName
# is a resource string such as "@tzres.dll,-112", so check that it equals the
# MUI_Std of the time zone that TimeZoneKeyName names. Read only.
SKIP: {
    skip( 'StandardName and MUI_Std check (author testing only)', 1 )
        unless $ENV{'AUTHOR_TESTING'};

    my $tzi = $Registry->Open(
        'LMachine/SYSTEM/CurrentControlSet/Control/TimeZoneInformation/',
        { Access => Win32::TieRegistry::KEY_READ() }
    );
    my $key_name      = $tzi && $tzi->{'/TimeZoneKeyName'};
    my $standard_name = $tzi && $tzi->{'/StandardName'};
    foreach ( $key_name, $standard_name ) {
        s/\0.*$//s if defined;
    }

    my $mui_std = $WindowsTZKey && defined $key_name && $key_name ne ''
        ? $WindowsTZKey->{"$key_name/MUI_Std"}
        : undef;

    skip( 'StandardName and MUI_Std check needs TimeZoneKeyName and MUI_Std (Windows Vista or newer)', 1 )
        unless defined $mui_std;

    if ( defined $standard_name && $standard_name =~ /^\@/ ) {
        is( $standard_name, $mui_std, "StandardName is the MUI_Std of '$key_name'" );
    }
    else {
        # Text instead of a resource string: whatever set this machine's time
        # zone wrote it that way. Nothing in this module can change that, so
        # it is reported, not failed.
        pass("StandardName is not a resource string, so it is not compared with MUI_Std");
        diag( "StandardName is '"
                . ( defined $standard_name ? $standard_name : '(none)' )
                . "', not a resource string such as '$mui_std'. Without TimeZoneKeyName,"
                . " this machine's time zone would be found only if that text is the Std"
                . " value of a time zone." );
    }

    # Shared values would make that comparison pick the first of them. Not a
    # failure: it only matters on a machine without TimeZoneKeyName.
    my %zones_by_mui_std;
    foreach my $zone ( $WindowsTZKey->SubKeyNames() ) {
        my $value = $WindowsTZKey->{"$zone/MUI_Std"};
        push @{ $zones_by_mui_std{$value} }, $zone if defined $value;
    }
    my @shared = grep { @{ $zones_by_mui_std{$_} } > 1 } sort keys %zones_by_mui_std;
    diag(
        join "\n",
        'These Windows time zones share a MUI_Std value:',
        map { "    $_: " . join( ', ', @{ $zones_by_mui_std{$_} } ) } @shared
    ) if @shared;
}

report_unloadable();

# FromRegistry says which Windows time zone it could not use, and why. These
# replace the registry lookup, so they change nothing on the machine.
{
    no warnings qw( once redefine );

    my $version = qr/(?:\d[\d._]*|in development)/;

    local *DateTime::TimeZone::Local::Win32::_FindWindowsTZName
        = sub { "No Such Standard Time\0trailing data" };

    eval { DateTime::TimeZone::Local::Win32->FromRegistry() };
    like(
        $@,
        qr/\ACannot determine local time zone: the Windows time zone 'No Such Standard Time' is not known to DateTime::TimeZone::Local::Win32 $version\. Install the latest version \(cpanm DateTime::TimeZone::Local::Win32\)/,
        'FromRegistry names a Windows time zone that is not in the table'
    );

    local *DateTime::TimeZone::Local::Win32::_WindowsToIANA
        = sub { 'Pacific/No_Such_Zone' };

    eval { DateTime::TimeZone::Local::Win32->FromRegistry() };
    like(
        $@,
        qr/\ACannot determine local time zone: the Windows time zone 'No Such Standard Time' maps to the IANA time zone 'Pacific\/No_Such_Zone', which DateTime::TimeZone $version cannot load\./,
        'FromRegistry names an IANA time zone that DateTime::TimeZone cannot load'
    );
}

done_testing();

# One message for all the Windows time zones whose IANA time zone the
# installed DateTime::TimeZone cannot load. A newer DateTime::TimeZone fixes
# that, not a new release of this module, so it fails only for the author.
sub report_unloadable {
    my @names = sort keys %Unloadable;

    if (@names) {
        diag(
            join "\n",
            'DateTime::TimeZone '
                . ( DateTime::TimeZone->VERSION() || 'in development' )
                . ' cannot load the IANA time zones that these Windows time zones map to:',
            ( map { "    $_ => $Unloadable{$_}" } @names ),
            'Only the Windows time zones in the registry of this machine were checked.',
            'A machine set to one of them cannot determine its local time zone until',
            'DateTime::TimeZone is upgraded (cpanm DateTime::TimeZone). If this module',
            'is being installed as part of a DateTime::TimeZone upgrade, that upgrade',
            'may already fix this.',
        );
    }

    if ( $ENV{'AUTHOR_TESTING'} ) {
        ok(
            !@names,
            'DateTime::TimeZone can load the IANA time zone of every Windows time zone tested'
        );
    }
}

sub get_dt_by_week_and_day {
    my $year = shift;
    my $month = shift;
    my $day_of_week = shift || 7; # Windows representation of Sunday is 0 while DateTime is 7
    my $week = shift;
    my $hour = shift;
    my $minute = shift;
    my $second = shift;
    my $millisecond = shift;
    my $time_zone = shift;

    my $dt = DateTime->last_day_of_month(
        time_zone => $time_zone,
        year => $year,
        month => $month,
        hour => 12 # setting to noon local time to avoid any time invalid times (will be updated later in this subroutine)
    );

    # The last $day_of_week of the month: 0 to 6 days before its last day.
    my $day = $dt->day() - ( $dt->day_of_week() - $day_of_week ) % 7;

    # Week 5 means the last one in the month; otherwise count whole weeks
    # from the first one.
    if ( $week != 5 ) {
        $day = ( $day - 1 ) % 7 + 1 + ( $week - 1 ) * 7;
    }

    eval {
        $dt->set(
            day => $day,
            hour => $hour,
            minute => $minute,
            second => $second,
            nanosecond => $millisecond * 1_000_000
        );
    };
    if ($@ =~ /^Invalid local time/) {
        # The transition time falls in the hour skipped when daylight time
        # starts. Move forward one hour in floating time so that a transition
        # at 23:00 (e.g. Greenland) rolls over to 00:00 the next day instead
        # of trying to set hour 24.
        my $time_zone = $dt->time_zone();
        $dt->set_time_zone('floating');
        $dt->set(
            day => $day,
            hour => $hour,
            minute => $minute,
            second => $second,
            nanosecond => $millisecond * 1_000_000
        );
        $dt->add( hours => 1 );
        $dt->set_time_zone($time_zone);
    }
    elsif ($@) {
        die $@;
    }

    return $dt;
}

sub get_windows_timezone_offsets {
    my $windows_tz_name = shift;
    my @dates = @_;

    my @offsets;

    foreach my $date ( @dates ) {
        my $windows_tz_info = get_windows_tz_info( $windows_tz_name, $date->year() );

        # Daylight Savings Time not configured for this time zone in this year
        if ( $windows_tz_info->{'standardMonth'} == 0 ) {
            push @offsets, $windows_tz_info->{'bias'} * -1;
            next;
        }

        # standard time
        my $standard_date = get_dt_by_week_and_day(
            $date->year(),
            $windows_tz_info->{'standardMonth'},
            $windows_tz_info->{'standardDayOfWeek'},
            $windows_tz_info->{'standardWeekOfMonth'},
            $windows_tz_info->{'standardHour'},
            $windows_tz_info->{'standardMinute'},
            $windows_tz_info->{'standardSecond'},
            $windows_tz_info->{'standardMilliseconds'},
            $date->time_zone_long_name(),
        );

        # daylight time
        my $daylight_date = get_dt_by_week_and_day(
            $date->year(),
            $windows_tz_info->{'daylightMonth'},
            $windows_tz_info->{'daylightDayOfWeek'},
            $windows_tz_info->{'daylightWeekOfMonth'},
            $windows_tz_info->{'daylightHour'},
            $windows_tz_info->{'daylightMinute'},
            $windows_tz_info->{'daylightSecond'},
            $windows_tz_info->{'daylightMilliseconds'},
            $date->time_zone_long_name(),
        );

        my $bias = $windows_tz_info->{'bias'};
        if ( DateTime->compare( $standard_date, $daylight_date ) < 0 ) {
            if (
                    ( DateTime->compare( $standard_date, $date ) <= 0 )
                    && ( DateTime->compare( $date, $daylight_date ) < 0 )
                ) {
                $bias += $windows_tz_info->{'standardBias'};
            }
            else {
                $bias += $windows_tz_info->{'daylightBias'};
            }
        }
        else {
            if (
                    ( DateTime->compare( $daylight_date, $date ) <= 0 )
                    && ( DateTime->compare( $date, $standard_date ) < 0 )
                ) {
                $bias += $windows_tz_info->{'daylightBias'};
            }
            else {
                $bias += $windows_tz_info->{'standardBias'};
            }
        }
        $bias *= -1;
        push @offsets, $bias;
    }

    return @offsets;
}

sub get_windows_tz_info {
    my $windows_tz_name = shift;
    my $year = shift;

    # TZI holds a single rule. In a year when a time zone changes, it can
    # describe only that year, so prefer the rule Windows keeps for each year
    # under "Dynamic DST" (FirstEntry to LastEntry). Years before or after that
    # range use the first or last entry. Use TZI when there is no Dynamic DST.
    my $tzi = $WindowsTZKey->{"${windows_tz_name}/TZI"};

    my $dynamic_dst = $WindowsTZKey->{"${windows_tz_name}/Dynamic DST/"};
    if (   $dynamic_dst
        && defined $dynamic_dst->{'/FirstEntry'}
        && defined $dynamic_dst->{'/LastEntry'} ) {
        my $first_entry = registry_dword( $dynamic_dst->{'/FirstEntry'} );
        my $last_entry  = registry_dword( $dynamic_dst->{'/LastEntry'} );

        $year = $first_entry if $year < $first_entry;
        $year = $last_entry  if $year > $last_entry;

        # use the closest earlier year if a year has no entry of its own
        for ( my $entry = $year; $entry >= $first_entry; $entry-- ) {
            if ( defined $dynamic_dst->{"/$entry"} ) {
                $tzi = $dynamic_dst->{"/$entry"};
                last;
            }
        }
    }

    # Windows time zone offsets are defined in a structure defined here and offsets are in minutes):
    #     https://msdn.microsoft.com/en-us/library/windows/desktop/ms725481(v=vs.85).aspx
    my $windows_tz_info = {};
    @{$windows_tz_info}{
            'bias',
            'standardBias',
            'daylightBias',
            'standardYear',
            'standardMonth',
            'standardDayOfWeek',
            'standardWeekOfMonth',
            'standardHour',
            'standardMinute',
            'standardSecond',
            'standardMilliseconds',
            'daylightYear',
            'daylightMonth',
            'daylightDayOfWeek',
            'daylightWeekOfMonth',
            'daylightHour',
            'daylightMinute',
            'daylightSecond',
            'daylightMilliseconds'
        } = unpack("lllvvvvvvvvvvvvvvvv", $tzi);

    return $windows_tz_info;
}

# Windows' TzVersion registry value appears to follow IANA's release
# numbering: 0x07EA0006 is 2026, release 6, i.e. IANA 2026f. When Windows and
# the IANA data used by DateTime::TimeZone are different releases, their
# offsets can legitimately differ (e.g. a Windows update that hasn't been
# installed yet), so mismatches are reported as TODO instead of failures.
# Older Windows has no TzVersion; then the releases cannot be compared, so
# mismatches are TODO too. Returns '' only when the releases match.
sub tz_data_version_difference {
    my $tz_version = $WindowsTZKey->{'/TzVersion'};
    my $iana_release = DateTime::TimeZone->new( name => 'America/New_York' )->olson_version;

    unless ( defined $tz_version ) {
        diag( "Windows TzVersion not found; IANA time zone data $iana_release" );
        return "Windows has no TzVersion, so its time zone data cannot be compared with IANA $iana_release";
    }

    $tz_version = registry_dword( $tz_version );
    my $release = $tz_version & 0xFFFF;
    my $windows_release = ( $tz_version >> 16 )
        . ( $release >= 1 && $release <= 26 ? chr( ord('a') + $release - 1 ) : ".$release" );

    diag( "Windows time zone data $windows_release, IANA time zone data $iana_release" );

    return '' if $windows_release eq $iana_release;
    return "Windows time zone data $windows_release differs from IANA $iana_release used by DateTime::TimeZone";
}

# Win32::TieRegistry returns REG_DWORD values as hex strings, e.g. "0x000007EB"
sub registry_dword {
    my $value = shift;

    return $value =~ /^0x/i ? hex $value : $value;
}

# A Windows time zone name as test names show it. The Windows 2008 Server case
# has binary data after a null, which would garble the test output.
sub shown_name {
    my $name = shift;

    return '(none)' unless defined $name;

    ( my $shown = $name ) =~ s/\0.*//s;
    $shown .= ' (with trailing data after a null)' if $shown ne $name;

    return $shown;
}

sub get_next_first_of_month {
    my $now = shift;
    my $month = shift;

    my $dt = DateTime->new(
        time_zone => $now->time_zone(),
        year => $now->year(),
        month => $month,
        day => 1,
    );
    $dt->add( years => 1 ) if DateTime->compare( $dt, $now ) < 0;

    return $dt;
}

sub windows_tz_names {
    $WindowsTZKey = $Registry->Open(
        'LMachine/SOFTWARE/Microsoft/Windows NT/CurrentVersion/Time Zones/',
        { Access => Win32::TieRegistry::KEY_READ() }
    );

    $WindowsTZKey ||= $Registry->Open(
        'LMachine/SOFTWARE/Microsoft/Windows/CurrentVersion/Time Zones/',
        { Access => Win32::TieRegistry::KEY_READ() }
    );

    return unless $WindowsTZKey;

    return $WindowsTZKey->SubKeyNames();
}

sub test_windows_zone {
    my $windows_tz_name = shift;
    my $iana_name      = shift;
    my %KnownBad = map { $_ => 1 } ();

    my $shown = shown_name( $windows_tz_name );

    # A mapped IANA time zone that the installed DateTime::TimeZone cannot
    # load is reported by report_unloadable().
    my $mapped = DateTime::TimeZone::Local::Win32->_WindowsToIANA( $windows_tz_name );
    my $tz = defined $mapped
        && DateTime::TimeZone->is_valid_name( $mapped )
        && DateTime::TimeZone->new( name => $mapped );
    $Unloadable{$shown} = $mapped if defined $mapped && !$tz;

    ok(
        defined $mapped,
        "$shown - in the table"
            . ( defined $mapped ? " (maps to '$mapped')" : '' )
    );

    if ( defined $iana_name ) {
        my $desc = "$shown was mapped to $iana_name";
        if ($tz) {
            is( $tz->name(), $iana_name, $desc );
        }
        else {
            is( $mapped, $iana_name, "$desc (table only)" );
        }
    }
    else {
        SKIP: {
            unless ( $ENV{'AUTHOR_TESTING'} ) {
                skip (
                    "$shown - Windows offset matches IANA offset (author testing only)",
                    3
                );
            }
            unless ($tz) {
                skip (
                    "Time Zone display for $shown not testable",
                    3
                );
            }
            my $dt = DateTime->now(
                time_zone => $tz->name(),
            );

            # typical times always Winter or Summer time depending on hemisphere if daylight savings in use
            # and attempting to avoid Ramadan as Morocco suspends daylight savings during Ramadan
            # Windows doesn't keep a history of its rules, so test the next
            # February 1 and August 1 rather than dates that may be in the past.
            my $feb_dt = get_next_first_of_month( $dt, 2 );
            my $aug_dt = get_next_first_of_month( $dt, 8 );

            my ($windows_offset, $windows_feb_offset, $windows_aug_offset) =
                get_windows_timezone_offsets( $windows_tz_name, $dt, $feb_dt, $aug_dt );

            # offsets in DateTime::TimeZone are in seconds
            my $dt_offset = $dt->offset();
            my $feb_dt_offset = $feb_dt->offset();
            my $aug_dt_offset = $aug_dt->offset();

            # convert offsets from seconds or minutes before or after UTC to hours
            $dt_offset /= SECONDS_PER_HOUR;
            $feb_dt_offset /= SECONDS_PER_HOUR;
            $aug_dt_offset /= SECONDS_PER_HOUR;
            $windows_offset /= MINUTES_PER_HOUR;
            $windows_feb_offset /= MINUTES_PER_HOUR;
            $windows_aug_offset /= MINUTES_PER_HOUR;

            unless ( defined $TZDataDifference ) {
                $TZDataDifference = tz_data_version_difference();
            }

            my $obsolete = defined $WindowsTZKey->{"${windows_tz_name}/IsObsolete"}
                && $WindowsTZKey->{"${windows_tz_name}/IsObsolete"} eq "0x00000001";

            if ( $KnownBad{$windows_tz_name} ) {
            TODO: {
                    local $TODO
                        = "Microsoft has some out-of-date time zones relative to IANA";

                    is(
                        $windows_offset, $dt_offset,
                        "$shown - Windows offset matches IANA offset for current time"
                    );

                    is(
                        $windows_feb_offset, $feb_dt_offset,
                        "$shown - Windows offset matches IANA offset for time set February 1"
                    );

                    is(
                        $windows_aug_offset, $aug_dt_offset,
                        "$shown - Windows offset matches IANA offset for time set August 1"
                    );
                    return;
                }
            }
            elsif ( $obsolete ) {
                skip (
                    "$shown - deprecated by Microsoft",
                    3
                );
            }
            else {
                is_windows_offset( $shown, 'current time', $windows_offset, $dt_offset );
                is_windows_offset( $shown, 'time set February 1', $windows_feb_offset, $feb_dt_offset );
                is_windows_offset( $shown, 'time set August 1', $windows_aug_offset, $aug_dt_offset );
            }
        }
    }
}

# Compares one Windows offset with IANA's. A mismatch is reported as TODO,
# not a failure, only when Windows and DateTime::TimeZone are using different
# releases of the time zone data; matching offsets are always plain passes.
sub is_windows_offset {
    my ( $windows_tz_name, $when, $windows_offset, $iana_offset ) = @_;

    local $TODO;
    $TODO = $TZDataDifference
        if $TZDataDifference ne '' && $windows_offset != $iana_offset;

    is(
        $windows_offset, $iana_offset,
        "$windows_tz_name - Windows offset matches IANA offset for $when"
    );
}
