use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::Arrow;

alien_ok 'Alien::Arrow';
ok defined(Alien::Arrow->cflags), 'cflags is defined';
ok defined(Alien::Arrow->libs),   'libs is defined';

my $inline = Alien::Arrow->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{arrow\/api\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
