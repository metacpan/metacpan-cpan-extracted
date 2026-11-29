use strict;
use warnings;

use File::Spec;
use Test::More 0.88;

# Guards the Windows time zone names in the table in
# DateTime/TimeZone/Local/Win32.pm. The list after __DATA__ holds every name
# in the table, and it only grows:
#
#   * Never remove a name from the table. Older versions of Windows report
#     older names, and a machine may still be set to a time zone Microsoft has
#     since marked obsolete.
#   * When adding a name to the table, add it to this list too.
#
# Only the names are listed, so correcting a mapping needs no change here.
#
# The table is read from the module's source without loading the module, so
# this test needs neither DateTime nor the Win32 modules.

my $file = find_in_inc('DateTime/TimeZone/Local/Win32.pm');

my ( %in_table, @twice, @unparsed );
my $found_table;
open my $fh, '<', $file or die "Cannot read $file: $!";
while ( my $line = <$fh> ) {
    if ( !$found_table ) {
        $found_table = 1 if $line =~ /^\s*my %WinToIANA = \(\s*$/;
        next;
    }
    last if $line =~ /^\s*\);\s*$/;
    next if $line =~ /^\s*(?:#.*)?$/;

    if ( $line =~ /^\s*'([^']+)'\s*=>\s*'[^']*',\s*$/ ) {
        push @twice, $1 if $in_table{$1}++;
    }
    else {
        chomp $line;
        push @unparsed, $line;
    }
}
close $fh or die "Cannot close $file: $!";

my %frozen;
while ( my $line = <DATA> ) {
    chomp $line;
    $frozen{$line} = 1 if $line =~ /\S/;
}

ok( $found_table && %in_table, "found the table in $file" );
is( join( "\n", @unparsed ), q{}, 'every line of the table is read as a name and a mapping' );
is( join( ', ', @twice ), q{}, 'no Windows time zone name is in the table twice' );
is(
    join( ', ', grep { !$in_table{$_} } sort keys %frozen ), q{},
    'no Windows time zone name has been removed from the table'
);
is(
    join( ', ', grep { !$frozen{$_} } sort keys %in_table ), q{},
    'every Windows time zone name in the table is also listed in this test'
);

done_testing();

sub find_in_inc {
    my $relative = shift;

    foreach my $dir (@INC) {
        next if ref $dir;
        my $path = File::Spec->catfile( $dir, split m{/}, $relative );
        return $path if -f $path;
    }

    die "Cannot find $relative in \@INC\n";
}

__DATA__
Afghanistan
Afghanistan Standard Time
Alaskan
Alaskan Standard Time
Alberta Standard Time
Aleutian Standard Time
Altai Standard Time
Arab
Arab Standard Time
Arabian
Arabian Standard Time
Arabic Standard Time
Argentina Standard Time
Armenian Standard Time
Astrakhan Standard Time
Atlantic
Atlantic Standard Time
AUS Central
AUS Central Standard Time
Aus Central W. Standard Time
AUS Eastern
AUS Eastern Standard Time
Azerbaijan Standard Time
Azores
Azores Standard Time
Bahia Standard Time
Bangkok
Bangkok Standard Time
Bangladesh Standard Time
Beijing
Belarus Standard Time
Bougainville Standard Time
British Columbia Standard Time
Canada Central
Canada Central Standard Time
Cape Verde Standard Time
Caucasus
Caucasus Standard Time
Cen. Australia
Cen. Australia Standard Time
Central
Central America Standard Time
Central Asia
Central Asia Standard Time
Central Brazilian Standard Time
Central Europe
Central Europe Standard Time
Central European
Central European Standard Time
Central Pacific
Central Pacific Standard Time
Central Standard Time
Central Standard Time (Mexico)
Chatham Islands Standard Time
China
China Standard Time
Cuba Standard Time
Dateline
Dateline Standard Time
E. Africa
E. Africa Standard Time
E. Australia
E. Australia Standard Time
E. Europe
E. Europe Standard Time
E. South America
E. South America Standard Time
Easter Island Standard Time
Eastern
Eastern Standard Time
Eastern Standard Time (Mexico)
Egypt
Egypt Standard Time
Ekaterinburg
Ekaterinburg Standard Time
Fiji
Fiji Standard Time
FLE
FLE Standard Time
Georgian Standard Time
GFT
GFT Standard Time
GMT
GMT Standard Time
Greenland Standard Time
Greenwich
Greenwich Standard Time
GTB
GTB Standard Time
Haiti Standard Time
Hawaiian
Hawaiian Standard Time
India
India Standard Time
Iran
Iran Standard Time
Israel
Israel Standard Time
Jordan Standard Time
Kaliningrad Standard Time
Kamchatka Standard Time
Korea
Korea Standard Time
Libya Standard Time
Line Islands Standard Time
Lord Howe Standard Time
Magadan Standard Time
Magallanes Standard Time
Manitoba Standard Time
Marquesas Standard Time
Mauritius Standard Time
Mexico
Mexico Standard Time
Mexico Standard Time 2
Mid-Atlantic
Mid-Atlantic Standard Time
Middle East Standard Time
Montevideo Standard Time
Morocco Standard Time
Mountain
Mountain Standard Time
Mountain Standard Time (Mexico)
Myanmar Standard Time
N. Central Asia Standard Time
Namibia Standard Time
Nepal Standard Time
New Zealand
New Zealand Standard Time
Newfoundland
Newfoundland Standard Time
Norfolk Standard Time
North Asia East Standard Time
North Asia Standard Time
North Korea Standard Time
Omsk Standard Time
Pacific
Pacific SA
Pacific SA Standard Time
Pacific Standard Time
Pacific Standard Time (Mexico)
Pakistan Standard Time
Paraguay Standard Time
Prague Bratislava
Qyzylorda Standard Time
Romance
Romance Standard Time
Russia Time Zone 10
Russia Time Zone 11
Russia Time Zone 3
Russian
Russian Standard Time
SA Eastern
SA Eastern Standard Time
SA Pacific
SA Pacific Standard Time
SA Western
SA Western Standard Time
Saint Pierre Standard Time
Sakhalin Standard Time
Samoa
Samoa Standard Time
Sao Tome Standard Time
Saratov Standard Time
Saudi Arabia
Saudi Arabia Standard Time
SE Asia
SE Asia Standard Time
Singapore
Singapore Standard Time
South Africa
South Africa Standard Time
South Sudan Standard Time
Sri Lanka
Sri Lanka Standard Time
Sudan Standard Time
Syria Standard Time
Sydney Standard Time
Taipei
Taipei Standard Time
Tasmania
Tasmania Standard Time
Tocantins Standard Time
Tokyo
Tokyo Standard Time
Tomsk Standard Time
Tonga Standard Time
Transbaikal Standard Time
Turkey Standard Time
Turks And Caicos Standard Time
Ulaanbaatar Standard Time
US Eastern
US Eastern Standard Time
US Mountain
US Mountain Standard Time
UTC
UTC+13
UTC+12
UTC-02
UTC-08
UTC-09
UTC-11
Venezuela Standard Time
Vladivostok
Vladivostok Standard Time
Volgograd Standard Time
W. Australia
W. Australia Standard Time
W. Central Africa Standard Time
W. Europe
W. Europe Standard Time
W. Mongolia Standard Time
Warsaw
West Asia
West Asia Standard Time
West Bank Standard Time
West Pacific
West Pacific Standard Time
Western Brazilian Standard Time
Yakutsk
Yakutsk Standard Time
Yukon Standard Time
