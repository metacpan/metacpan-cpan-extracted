#!perl
use strict;
use warnings FATAL => 'all';

use re '/aa';

use 5.014;

=head1 NAME

t/Perl-Critic-Policy-Variables-ProhibitSliceDeleteUnderNoAutovivification.t - which deletes the policy reads as a slice whose keys can be empty or end in undef, under a no autovivification with the delete category

=head1 DESCRIPTION

Tables of snippets that must be reported and tables that must not.

A reported snippet deletes a slice, in any spelling, with a key list that is
not only literals, where a C<no autovivification> with the C<delete> category
is in scope.  The edges are an element against a slice, a list of literals
against a list that can be empty or end in undef, and the lexical scope and the
categories of the pragma.

=cut

use Test::More;
use Test::Warnings qw{warnings};

use Perl::Critic;

# Loaded so that a syntax error in it is a compile failure here rather than
# Perl::Critic reporting no such policy.  Named as a string below, which is
# what ProhibitUnusedImports cannot see.
use Perl::Critic::Policy::Variables::ProhibitSliceDeleteUnderNoAutovivification;    ## no critic (ProhibitUnusedImports)

# -profile => q{} because Perl::Critic otherwise walks up from cwd looking for a
# .perlcriticrc, finds this dist's own, and runs every policy in it against
# these snippets.  The anchored long name because -single-policy is a pattern.
my $POLICY = '^Perl::Critic::Policy::Variables::ProhibitSliceDeleteUnderNoAutovivification$';

my $critic = Perl::Critic->new( -profile => q{}, '-single-policy' => $POLICY, -severity => 1 );

sub check_table {
    my ( $label, %cases ) = @_;
    foreach my $case ( sort keys %cases ) {
        my ( $expected, $source ) = @{ $cases{$case} };
        is( scalar $critic->critique( \$source ), $expected, "$label: $case" ) or diag $source;
    }
    return;
}

my $NO = "no autovivification;\n";

check_table(
    'a slice delete that can take an empty list or an undef last key',
    'a hash slice'               => [ 1, $NO . q{delete @h{@k};} ],
    'an array slice'             => [ 1, $NO . q{delete @a[@k];} ],
    'a key/value slice'          => [ 1, $NO . q{delete %h{@k};} ],
    'a cast of a scalar'         => [ 1, $NO . q{delete @$r{@k};} ],
    'a cast of a block'          => [ 1, $NO . q{delete @{$r}{@k};} ],
    'a cast of an element'       => [ 1, $NO . q{delete @{ $x->{y} }{@k};} ],
    'a key/value cast'           => [ 1, $NO . q{delete %$r{@k};} ],
    'a postfix hash slice'       => [ 1, $NO . q{delete $r->@{@k};} ],
    'a postfix key/value slice'  => [ 1, $NO . q{delete $r->%{@k};} ],
    'a postfix array slice'      => [ 1, $NO . q{delete $r->@[@k];} ],
    'a postfix slice of an elem' => [ 1, $NO . q{delete $h{a}->@{@k};} ],
    'delete local'               => [ 1, $NO . q{delete local @h{@k};} ],
    'in parentheses'             => [ 1, $NO . q{delete( @h{@k} );} ],
    'in an assignment'           => [ 1, $NO . q{my @gone = delete @h{@k};} ],
    'with a statement modifier'  => [ 1, $NO . q{delete @h{@k} if $x;} ],
    'keys from a grep'           => [ 1, $NO . q{delete @h{ grep { !defined $h{$_} } keys %h };} ],
    'keys from a call'           => [ 1, $NO . q{delete @h{ stale() };} ],
    'a variable last'            => [ 1, $NO . q{delete @h{ 'a', $k };} ],
    'a scalar key'               => [ 1, $NO . q{delete @h{$k};} ],
    'an empty qw'                => [ 1, $NO . q{delete @h{qw()};} ],
    'an empty list'              => [ 1, $NO . q{delete @h{ () };} ],
    'a bareword in an array'     => [ 1, $NO . q{delete @a[FIRST];} ],
    'two in one statement'       => [ 2, $NO . q{delete( @h{@k} ), delete( @g{@k} );} ],
    'inside a sub that says it'  => [ 1, qq{sub f {\n${NO}delete \@h{\@k};\n}} ],
    'a nested block'             => [ 1, $NO . qq{if (\$x) {\nfor (1) { delete \@h{\@k} }\n}} ],
    'the delete category'        => [ 1, qq{no autovivification 'delete';\ndelete \@h{\@k};} ],
    'strict with delete'         => [ 1, qq{no autovivification strict => 'delete';\ndelete \@h{\@k};} ],
    'unreadable arguments'       => [ 1, qq{no autovivification \@categories;\ndelete \@h{\@k};} ],
);

check_table(
    'a slice delete whose keys are literals',
    'a qw list'          => [ 0, $NO . q{delete @h{qw(a b)};} ],
    'quoted strings'     => [ 0, $NO . q{delete @h{ 'a', "b" };} ],
    'an interpolation'   => [ 0, $NO . q{delete @h{"x$y"};} ],
    'a bareword key'     => [ 0, $NO . q{delete @h{a};} ],
    'numbers'            => [ 0, $NO . q{delete @a[ 0, 1 ];} ],
    'a qw key/value'     => [ 0, $NO . q{delete %h{qw(a b)};} ],
    'a qw postfix slice' => [ 0, $NO . q{delete $r->@{qw(a b)};} ],
    'a list in parens'   => [ 0, $NO . q{delete @h{ ( 'a', 'b' ) };} ],
    'a trailing comma'   => [ 0, $NO . q{delete @h{ 'a', 'b', };} ],
);

check_table(
    'a delete that is not of a slice',
    'a hash element'          => [ 0, $NO . q{delete $h{$k};} ],
    'two levels'              => [ 0, $NO . q{delete $h{$k}{$j};} ],
    'through a reference'     => [ 0, $NO . q{delete $r->{$k};} ],
    'a dollar cast'           => [ 0, $NO . q{delete $$r{$k};} ],
    'a block cast'            => [ 0, $NO . q{delete ${$r}{$k};} ],
    'an array element'        => [ 0, $NO . q{delete $a[$i];} ],
    'one key at a time'       => [ 0, $NO . q{delete $h{$_} for @k;} ],
    'a method named delete'   => [ 0, $NO . q{$o->delete( @h{@k} );} ],
    'a hash key named delete' => [ 0, $NO . q{my $x = $h{delete}; my %o = ( delete => @h{@k} );} ],
);

check_table(
    'where no delete category is in scope',
    'no pragma'             => [ 0, q{delete @h{@k};} ],
    'the fetch category'    => [ 0, qq{no autovivification 'fetch';\ndelete \@h{\@k};} ],
    'exists and store'      => [ 0, qq{no autovivification qw(exists store);\ndelete \@h{\@k};} ],
    'empty parens'          => [ 0, qq{no autovivification ();\ndelete \@h{\@k};} ],
    'before the pragma'     => [ 0, join "\n", q{delete @h{@k};}, q{no autovivification;} ],
    'outside the sub'       => [ 0, qq{sub f {\n${NO}}\ndelete \@h{\@k};} ],
    'use takes it away'     => [ 0, $NO . qq{use autovivification;\ndelete \@h{\@k};} ],
    'use takes delete away' => [ 0, $NO . qq{use autovivification 'delete';\ndelete \@h{\@k};} ],
    'use in an inner block' => [ 0, $NO . qq{{\nuse autovivification;\ndelete \@h{\@k};\n}} ],
);

subtest 'equivalent_modules' => sub {
    my $profile = join "\n", '[Variables::ProhibitSliceDeleteUnderNoAutovivification]', 'equivalent_modules = My::Kit', q{};
    my $kit     = Perl::Critic->new( -profile => \$profile, '-single-policy' => $POLICY, -severity => 1 );
    is( scalar $kit->critique( \"use My::Kit;\ndelete \@h{\@k};" ),    1, 'a use of an equivalent module turns the delete category on' );
    is( scalar $kit->critique( \"use Other::Kit;\ndelete \@h{\@k};" ), 0, 'a use of another module does not' );
};

subtest 'the violation' => sub {
    my ($violation) = $critic->critique( \( $NO . q{my $x = 1; delete @h{@k};} ) );
    is( $violation->line_number,   2,  'is on the line of the delete' );
    is( $violation->column_number, 12, 'starts at the delete' );
    ok( index( $violation->explanation, 'delete $h{$_} for LIST' ) >= 0, 'names the loop that replaces it' ) or diag $violation->explanation;
};

is_deeply( [ warnings { $critic->critique( \( $NO . q{delete @h{@k};} ) ) } ], [], 'critiques without a warning' );

done_testing();
