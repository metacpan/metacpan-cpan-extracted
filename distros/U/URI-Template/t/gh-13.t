use strict;
use warnings;

use Test::More tests => 149;

use URI::Template;

# RFC 6570 section 2.3: lists and associative arrays with no members are
# considered undefined, so they must expand exactly like an undefined variable.

my %expect = (
    ''  => [ 'X', 'X1' ],
    '+' => [ 'X', 'X1' ],
    '#' => [ 'X', 'X#1' ],
    '.' => [ 'X', 'X.1' ],
    '/' => [ 'X', 'X/1' ],
    ';' => [ 'X', 'X;a=1' ],
    '?' => [ 'X', 'X?a=1' ],
    '&' => [ 'X', 'X&a=1' ],
);

my @values = ( [ 'undef', undef ], [ 'empty list', [] ], [ 'empty hash', {} ] );

for my $op ( sort keys %expect ) {
    my ( $alone, $with_a ) = @{ $expect{ $op } };

    for my $explode ( '', '*' ) {
        for my $case ( @values ) {
            my ( $name, $value ) = @$case;
            my %vars = ( a => 1, e => $value );

            for my $test (
                [ "X{${op}e$explode}",   $alone ],
                [ "X{${op}a,e$explode}", $with_a ],
                [ "X{${op}e$explode,a}", $with_a ],
                )
            {
                my ( $template, $result ) = @$test;
                is( URI::Template->new( $template )->process_to_string( \%vars ),
                    $result, "$template with $name" );
            }
        }
    }
}

# defaults apply to empty values, as they do for undefined ones
for my $case ( @values ) {
    my ( $name, $value ) = @$case;
    is( URI::Template->new( 'X{;e=foo}' )->process_to_string( e => $value ),
        'X;e=foo', "default used for $name" );
}

# an empty string is defined, as is a list containing one
is( URI::Template->new( 'X{;e}' )->process_to_string( e => '' ),
    'X;e', 'empty string is still expanded' );
is( URI::Template->new( 'X{/e}' )->process_to_string( e => [ '' ] ),
    'X/', 'list with an empty string is still expanded' );
