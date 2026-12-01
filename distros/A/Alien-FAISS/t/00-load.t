use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::FAISS;

alien_ok 'Alien::FAISS';
ok defined(Alien::FAISS->cflags), 'cflags is defined';
ok defined(Alien::FAISS->libs),   'libs is defined';

my $inline = Alien::FAISS->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{faiss\/IndexFlat\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
