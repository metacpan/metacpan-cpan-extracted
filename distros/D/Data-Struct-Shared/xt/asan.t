use strict;
use warnings;
use Test::More;
use Data::Struct::Shared;

plan skip_all => 'run with an ASan build and ASAN_OPTIONS set' unless $ENV{ASAN_OPTIONS};

my $s = Data::Struct::Shared->new_memfd('asan', [message => 'str[4096]', data => 'u8[4097]']);
for my $len (0 .. 16, 4095, 4096) {
    my $bytes = "\0" x $len;
    $s->set(message => $bytes);
    is $s->get('message'), $bytes, "string bank boundary at $len bytes";
}
my $peer = Data::Struct::Shared->new_from_fd($s->memfd);
undef $s;
$peer->set_at('data', 4096, 255);
is substr($peer->get_bytes('data'), -1), "\xff", 'last byte in attached array';
my $p = eval { $peer->as_pdl_alias('data') };
if (!defined($p) && $@ !~ /(?:requires a build with PDL|PDL not loadable)/) { die $@ }
undef $peer;
is $p->at(4096), 255, 'PDL retains mapping after the last handle is dropped' if defined $p;

done_testing;
