use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::libonnxruntime;

alien_ok 'Alien::libonnxruntime';
ok defined(Alien::libonnxruntime->cflags), 'cflags is defined';
ok defined(Alien::libonnxruntime->libs),   'libs is defined';

my $inline = Alien::libonnxruntime->Inline('C');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{onnxruntime_c_api\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
