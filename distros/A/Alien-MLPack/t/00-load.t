use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::MLPack;

alien_ok 'Alien::MLPack';
ok defined(Alien::MLPack->cflags), 'cflags is defined';
ok defined(Alien::MLPack->libs),   'libs is defined';

my $inline = Alien::MLPack->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{mlpack\.hpp}, 'Inline AUTO_INCLUDE includes header';

done_testing;
