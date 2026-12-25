use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::LiteRT;

alien_ok 'Alien::LiteRT';
my $inline = Alien::LiteRT->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{\Qtensorflow/lite/interpreter.h\E}, 'Inline AUTO_INCLUDE includes header';
done_testing;
