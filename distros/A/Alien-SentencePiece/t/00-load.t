use strict;
use warnings;
use Test::More;
use Test::Alien;
use Alien::SentencePiece;

alien_ok 'Alien::SentencePiece';
ok defined(Alien::SentencePiece->cflags), 'cflags is defined';
ok defined(Alien::SentencePiece->libs),   'libs is defined';

my $inline = Alien::SentencePiece->Inline('CPP');
is ref($inline), 'HASH', 'Inline returns hashref';
like $inline->{AUTO_INCLUDE}, qr{sentencepiece_processor\.h}, 'Inline AUTO_INCLUDE includes header';

done_testing;
