use strict;
use warnings;
use Test::More;
use Text::Chump;

my $tc = Text::Chump->new;

# Inside markup, \] \[ \| and \\ stand for ] [ | and \.
is( $tc->chump(q{[a \] b|http://x.com]}), q{<a href='http://x.com' >a ] b</a>}, '\] in a label' );
is( $tc->chump(q{[a \[ b|http://x.com]}), q{<a href='http://x.com' >a [ b</a>}, '\[ in a label' );
is( $tc->chump(q{[a \| b|http://x.com]}), q{<a href='http://x.com' >a | b</a>}, '\| in a label' );
is( $tc->chump(q{[back\\\\|http://x.com]}), q{<a href='http://x.com' >back\\</a>},
    '\\\\ for a label ending in a backslash' );
is( $tc->chump(q{+[x \| y|http://x.com/i.png]}),
    q{<img src='http://x.com/i.png' alt='x | y' title='x | y' border='0' />}, 'escapes in alt text' );

# Other backslashes are left alone, and so is text outside markup.
is( $tc->chump(q{[C:\dir|http://x.com]}), q{<a href='http://x.com' >C:\dir</a>}, 'other backslashes are kept' );
is( $tc->chump(q{a \] b \| c}), q{a \] b \| c}, 'escapes outside markup are left as they are' );

# An escaped ] doesn't end the markup.
is_deeply( [ $tc->_get_tokens(q{a [b \] c] d}) ], [ "a ", q{[b \] c]}, " d" ], 'an escaped ] does not close' );

# Markup that is switched off comes out as written.
is( $tc->chump( q{[a \] b|http://x.com]}, { links => 0 } ), q{[a \] b|http://x.com]}, 'unprocessed markup is unchanged' );

done_testing;
