package PETSGI::Target::IEC;
use strict;
use warnings;
use Util::H2O::More qw(baptise);
use PETSGI::Target::C64;
use PETSGI::Target::X16;

# Native BASIC profiles, independent of IEC hardware or firmware.
# Lab views use the common subset except explicit native BASIC 7 probes.
sub new {
    my ($class, %args) = @_;
    my $id = $args{id} // die "target id required\n";
    return PETSGI::Target::C64->new if $id eq 'c64';
    return PETSGI::Target::X16->new if $id eq 'x16';
    my %profile = (
        vic20 => ['VIC-20', 22, 23, 0x1001, 2, '6502'],
        c64u  => ['C64 Ultimate', 40, 25, 0x0801, 2, '6510-compatible'],
        c128  => ['Commodore 128', 40, 25, 0x1c01, 7, '8502'],
    );
    my $p = $profile{$id} or die "unknown IEC target: $id\n";
    my %self;
    @self{qw(name columns rows basic_start basic_version cpu)} = @$p;
    @self{qw(id default_device)} = ($id, 8);
    return baptise \%self, $class,
        qw(id name columns rows basic_start basic_version cpu default_device);
}
1;
