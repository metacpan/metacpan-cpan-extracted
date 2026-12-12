package Local::ZoneFiles;

# The zone files that the module was given when it was recorded at work on zone files
# (tools/lib/Capture/Module/ZoneFiles.pm), and that the test of that recording gives it
# again: a recorded request is found by what it carries, so both have to send the same.

use 5.014;
use strict;
use warnings;
use utf8;

use SimpleDNSPlus::ZoneFile;

our $VERSION = '0.001';

# The serial number of the zone file written by hand. The ones that are built have one so
# many above it.
my $FIRST_SERIAL = 2_026_010_101;

sub first_serial { return $FIRST_SERIAL }

# A zone file as someone would write it, with what a server may not understand and this
# module does: units of time, a directive that changes the origin, names relative to it, an
# SOA over several lines, and comments on lines of their own.
sub written_by_hand {
  my ($class, $zone) = @_;
  my @lines = (
    "; The zone $zone, written by hand",
    '$TTL 1h',
    '@       IN SOA  ns1 hostmaster (',
    "                $FIRST_SERIAL ; serial",
    '                2h 15m 2w 1h )',
    '        IN NS   ns1',
    '        IN NS   ns2.example.net.',
    '        IN MX   10 mail',
    'ns1     IN A    192.0.2.1',
    'mail    300 IN A 192.0.2.25 ; mail server',
    'www     IN CNAME @',
    q{},
    '; Hosts of a part of the zone',
    "\$ORIGIN sub.$zone.",
    'host    IN A    192.0.2.60',
    'text    IN TXT  "text with ; semicolon" "and \"quotes\""',
  );
  return join q{}, map { "$_\n" } @lines;
}

# A small zone file made record by record, with a serial number so many above the first one
# and a record that says which it is. Its comment has characters outside ASCII when it is
# for a server that keeps them.
sub built {
  my ($class, $zone, $step, $keeps_any_comment) = @_;
  my $serial = $FIRST_SERIAL + $step;
  my $file   = SimpleDNSPlus::ZoneFile->new(zone => $zone, default_ttl => 3600);
  $file->add_record(
    name => $zone,
    type => 'SOA',
    data => "ns1.$zone. hostmaster.$zone. $serial 7200 900 1209600 3600",
  );
  $file->add_record(name => $zone,       type => 'NS', data => "ns1.$zone.");
  $file->add_record(name => "ns1.$zone", type => 'A',  data => '192.0.2.1');
  $file->add_record(
    name    => "step.$zone",
    type    => 'TXT',
    ttl     => 300,
    data    => qq{"zone file $step"},
    comment => $keeps_any_comment ? 'señal de prueba' : 'test record',
  );
  return $file;
}

1;
