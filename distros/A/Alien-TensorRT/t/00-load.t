use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::TensorRT;

alien_ok 'Alien::TensorRT';
my $inline = Alien::TensorRT->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{\QNvInfer.h\E}, 'Inline AUTO_INCLUDE includes header';
done_testing;
