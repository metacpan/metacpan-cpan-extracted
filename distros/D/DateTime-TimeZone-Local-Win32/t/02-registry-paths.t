use strict;
use warnings;

use Test::More 0.88;

# Exercises every registry lookup path of _FindWindowsTZName (Vista and
# newer, NT/2000/XP/2003, 95/98/ME) against an in-memory registry, so the
# paths for Windows versions nobody can test any more run on every machine,
# without administrator rights and without touching the real registry.
#
# It also runs when DateTime::TimeZone is not installed yet, which is the
# normal case on a new machine: DateTime::TimeZone lists this distribution
# as a prerequisite on Windows, so this distribution is installed first.

use File::Spec;
use lib File::Spec->catdir( File::Spec->curdir, 't', 'lib' );

use Local::FakeRegistry
    qw( fake_registry have_datetime_timezone why_no_datetime_timezone );

use DateTime::TimeZone::Local::Win32;

my $class    = 'DateTime::TimeZone::Local::Win32';
my $HaveDTTZ = have_datetime_timezone();
my $NoDTTZ   = $HaveDTTZ ? q{}
    : 'needs DateTime and DateTime::TimeZone (' . why_no_datetime_timezone() . ')';

my $TZI   = 'SYSTEM/CurrentControlSet/Control/TimeZoneInformation';
my $NT    = 'SOFTWARE/Microsoft/Windows NT/CurrentVersion/Time Zones';
my $Win9x = 'SOFTWARE/Microsoft/Windows/CurrentVersion/Time Zones';

# The zone keys of an English Windows XP, a German Windows XP (the key names
# stay English, the Std values are translated) and Windows 98 (short names).
my %xp_zones = (
    'Eastern Standard Time'   => { Std => 'Eastern Standard Time' },
    'Pacific Standard Time'   => { Std => 'Pacific Standard Time' },
    'W. Europe Standard Time' => { Std => 'W. Europe Standard Time' },
);
my %xp_german_zones = (
    'Eastern Standard Time'   => { Std => 'Eastern Normalzeit' },
    'W. Europe Standard Time' => { Std => 'Westeurop. Normalzeit' },
);
my %win98_zones = (
    'Eastern' => { Std => 'Eastern Standard Time' },
    'Pacific' => { Std => 'Pacific Standard Time' },
    'Tokyo'   => { Std => 'Tokyo Standard Time' },
);

# Vista and newer keep language-neutral resource strings in StandardName and
# MUI_Std, and the name itself in TimeZoneKeyName.
my %vista_zones = (
    'Eastern Standard Time' => {
        Std     => 'Eastern Standard Time',
        MUI_Std => '@tzres.dll,-112',
        'Dynamic DST' => { FirstEntry => '0x000007D6' },
    },
    'Pacific Standard Time' => {
        Std     => 'Pacific Standard Time',
        MUI_Std => '@tzres.dll,-212',
    },
);

# What Windows Server 2008 returns: the name, a null and leftover bytes.
my $with_junk = "Mountain Standard Time\0\n\0\0R\0\0\0\@tzres.dll,-192\0\0";

my @cases = (
    {
        desc     => 'Vista and newer: TimeZoneKeyName',
        registry => fake_registry(
            $TZI => {
                TimeZoneKeyName => 'Eastern Standard Time',
                StandardName    => '@tzres.dll,-112',
            },
            $NT => \%vista_zones,
        ),
        windows => 'Eastern Standard Time',
        iana    => 'America/New_York',
    },
    {
        desc     => 'Server 2008: junk after a null in TimeZoneKeyName',
        registry => fake_registry(
            $TZI => {
                TimeZoneKeyName => $with_junk,
                StandardName    => '@tzres.dll,-192',
            },
            $NT => \%vista_zones,
        ),
        windows => 'Mountain Standard Time',
        iana    => 'America/Denver',
    },
    {
        desc     => 'Vista and newer: a fixed offset zone',
        registry => fake_registry(
            $TZI => { TimeZoneKeyName => 'Dateline Standard Time' },
            $NT  => \%vista_zones,
        ),
        windows => 'Dateline Standard Time',
        iana    => '-1200',
    },
    {
        desc     => 'NT/2000/XP/2003: StandardName matches a Std value',
        registry => fake_registry(
            $TZI => { StandardName => 'Pacific Standard Time' },
            $NT  => \%xp_zones,
        ),
        windows => 'Pacific Standard Time',
        iana    => 'America/Los_Angeles',
    },
    {
        desc     => 'XP in German: translated Std value, English key name',
        registry => fake_registry(
            $TZI => { StandardName => 'Westeurop. Normalzeit' },
            $NT  => \%xp_german_zones,
        ),
        windows => 'W. Europe Standard Time',
        iana    => 'Europe/Berlin',
    },
    {
        desc     => 'NT path is used when TimeZoneKeyName is an empty string',
        registry => fake_registry(
            $TZI => {
                TimeZoneKeyName => q{},
                StandardName    => 'Eastern Standard Time',
            },
            $NT => \%xp_zones,
        ),
        windows => 'Eastern Standard Time',
        iana    => 'America/New_York',
    },
    {
        desc     => '95/98/ME: zones under Windows/CurrentVersion, short names',
        registry => fake_registry(
            $TZI   => { StandardName => 'Tokyo Standard Time' },
            $Win9x => \%win98_zones,
        ),
        windows => 'Tokyo',
        iana    => 'Asia/Tokyo',
    },
    {
        desc     => 'NT: StandardName matches no zone',
        registry => fake_registry(
            $TZI => { StandardName => 'No Such Standard Time' },
            $NT  => \%xp_zones,
        ),
        windows => undef,
    },

    # The cases below are the ones the hardened _FindWindowsTZName fixes.
    {
        desc     => 'no TimeZoneKeyName and no Time Zones key at all',
        registry => fake_registry( $TZI => { StandardName => 'Eastern Standard Time' } ),
        windows  => undef,
    },
    {
        desc     => 'no TimeZoneKeyName and no StandardName',
        registry => fake_registry(
            $TZI => { Bias => '0x0000012C' },
            $NT  => { 'Broken Zone' => {}, %xp_zones },
        ),
        windows => undef,
    },
    {
        desc     => 'a zone key without a Std value is skipped',
        registry => fake_registry(
            $TZI => { StandardName => 'Pacific Standard Time' },
            $NT  => { 'Broken Zone' => {}, %xp_zones },
        ),
        windows => 'Pacific Standard Time',
        iana    => 'America/Los_Angeles',
    },
    {
        desc     => 'no TimeZoneInformation key',
        registry => fake_registry( $NT => \%xp_zones ),
        windows  => undef,
    },
    {
        desc     => 'HKEY_LOCAL_MACHINE cannot be opened',
        registry => fake_registry(),
        windows  => undef,
    },
    {
        desc     => 'Vista and newer without TimeZoneKeyName: MUI_Std matches',
        registry => fake_registry(
            $TZI => { StandardName => '@tzres.dll,-212' },
            $NT  => \%vista_zones,
        ),
        windows => 'Pacific Standard Time',
        iana    => 'America/Los_Angeles',
    },
);

foreach my $case (@cases) {
    my @warnings;

    # Only warnings from this module count. DateTime::TimeZone can warn for
    # reasons of its own (for example a time zone module from a different
    # release of the time zone data), which no release of this module fixes.
    local $SIG{__WARN__} = sub {
        if ( $_[0] =~ m{Local[\\/]Win32\.pm line \d} ) { push @warnings, @_ }
        else                                           { warn @_ }
    };

    ## no critic (Variables::ProhibitPackageVars)
    local $DateTime::TimeZone::Local::Win32::Registry = $case->{registry};

    my $desc = $case->{desc};

    my $windows = eval { $class->_FindWindowsTZName() };
    is( $@, q{}, "$desc - _FindWindowsTZName does not die" );

    is( $windows, $case->{windows}, "$desc - Windows name" );

    if ( $case->{iana} ) {
        is( $class->_WindowsToIANA($windows), $case->{iana}, "$desc - mapping" );
    }

SKIP: {
        skip $NoDTTZ, 1 unless $HaveDTTZ;

        my $tz = eval { $class->FromRegistry() };
        my $error = $@;

        # The exact name comes from DateTime::TimeZone, so it is checked
        # only for the author.
        if ( $case->{iana} && $ENV{'AUTHOR_TESTING'} ) {
            is(
                $tz && $tz->name(), $case->{iana},
                "$desc - FromRegistry returns $case->{iana}"
            ) or diag($error);
        }
        elsif ( $case->{iana} ) {

            # A name the installed DateTime::TimeZone cannot load is not this
            # module's fault, so it is shown, not failed (as in t/01).
            my $unloadable = !$tz
                && $error =~ /, which DateTime::TimeZone .* cannot load\./;
            diag($error) if $unloadable;

            ok( $tz || $unloadable, "$desc - FromRegistry returns a time zone" )
                or diag($error);
        }
        else {
            ok( !$tz, "$desc - FromRegistry finds no time zone" );
        }
    }

    is( "@warnings", q{}, "$desc - no warnings" );
}

# Which TZ values DateTime::TimeZone accepts is its own behaviour, so these
# run only for the author.
SKIP: {
    skip $NoDTTZ, 3 unless $HaveDTTZ;
    skip '$ENV{TZ} checks (author testing only)', 3
        unless $ENV{'AUTHOR_TESTING'};

    ## no critic (Variables::ProhibitPackageVars)
    local $DateTime::TimeZone::Local::Win32::Registry = fake_registry(
        $TZI => { TimeZoneKeyName => 'Pacific Standard Time' },
        $NT  => \%vista_zones,
    );

    # The same loop as DateTime::TimeZone::Local->TimeZone(), which only
    # uses this class when $^O is MSWin32.
    my $local_tz = sub {
        foreach my $method ( $class->Methods() ) {
            my $tz = $class->$method();
            return $tz->name() if $tz;
        }
        return;
    };

    {
        local $ENV{TZ} = 'Europe/Paris';
        is( $local_tz->(), 'Europe/Paris',
            'a valid $ENV{TZ} is used before the registry' );
    }

    # What Cygwin, MSYS or a setting meant for C programs can leave in TZ.
    foreach my $posix_tz ( 'CET-1CEST,M3.5.0,M10.5.0/3', 'UTC0' ) {
        local $ENV{TZ} = $posix_tz;
        is( $local_tz->(), 'America/Los_Angeles',
            "\$ENV{TZ} of $posix_tz is ignored and the registry is used" );
    }
}

# A Windows time zone that is not in the table. This needs no
# DateTime::TimeZone: FromRegistry dies before it would load a time zone.
{
    ## no critic (Variables::ProhibitPackageVars)
    local $DateTime::TimeZone::Local::Win32::Registry = fake_registry(
        $TZI => { TimeZoneKeyName => 'Brand New Standard Time' },
        $NT  => \%vista_zones,
    );

    my $tz = eval { $class->FromRegistry() };
    ok( !$tz, 'a Windows time zone that is not in the table gives no time zone' );
    like(
        $@,
        qr/\ACannot determine local time zone: the Windows time zone 'Brand New Standard Time' is not known to DateTime::TimeZone::Local::Win32 /,
        'and the error names the Windows time zone'
    );
}

done_testing();
