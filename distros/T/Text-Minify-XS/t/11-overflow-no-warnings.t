use v5.14;
use warnings;

use Test2::V0;
use Test2::Tools::Exception qw( dies );

use Text::Minify::XS qw( minify_utf8 );

# t/10-overflow.t runs under `use warnings`.  The malformed-UTF-8 guard relies
# on utf8_to_uvchr_buf() reporting -1, which perl does only when the calling
# scope has `utf8` warnings enabled.  The same inputs with those warnings
# disabled must still throw instead of writing past the output buffer.

for my $n ( 10, 11, 100, 101, 1000, 1001 ) {

    like(
        dies {
            no warnings 'utf8';
            minify_utf8( chr(0xfe) x $n );
        },
        qr/Malformed UTF-8/,
        "got exception with utf8 warnings off (n=$n)"
    );

}

like(
    dies {
        no warnings;
        minify_utf8( "\x80" x 100 );
    },
    qr/Malformed UTF-8/,
    'lone continuation bytes, all warnings off'
);

like(
    dies {
        no warnings 'utf8';
        minify_utf8( "\xe2\x80" x 50 );
    },
    qr/Malformed UTF-8/,
    'truncated sequences, utf8 warnings off'
);

{
    no warnings 'utf8';
    is minify_utf8("\n  smile \x{263a}  \n"), "smile \x{263a}\n", 'well-formed input unchanged';
}

done_testing;
