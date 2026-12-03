#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/Perl-Critic-Distribution-PPI.t - the PPI helpers that policies share

=head1 DESCRIPTION

Each function in its own subtest, on documents parsed from strings.  The
statement or the word that a case asks about is the one named C<mark>.

=cut

use Test::More;
use PPI ();

use Perl::Critic::Distribution::PPI qw{ packages_in package_at passes_value_on };

my $mark_in = sub {
    my ($doc) = @_;
    return $doc->find_first( sub { $_[1]->isa('PPI::Token::Word') && $_[1]->content eq 'mark' } );
};

subtest 'packages_in and package_at' => sub {
    my %cases = (
        'no package statement'                         => [ 'main', q{mark();} ],
        'after a package statement'                    => [ 'A',    q{package A; mark();} ],
        'inside the block of a package'                => [ 'B',    q{package A; package B { mark(); } } ],
        'after that block, the statement before again' => [ 'A',    q{package A; package B { 1 } mark();} ],
        'after a later statement'                      => [ 'C',    q{package A; mark2(); package C; mark();} ],
        'before any package statement'                 => [ 'main', q{mark(); package A;} ],
        'on the line of the package statement'         => [ 'A',    q{package A; mark();} ],
    );
    foreach my $case ( sort keys %cases ) {
        my ( $expected, $source ) = @{ $cases{$case} };
        my $doc = PPI::Document->new( \$source );
        is( package_at( $mark_in->($doc), packages_in($doc) ), $expected, "package_at: $case" );
    }
    is_deeply( packages_in( PPI::Document->new( \q{1;} ) ), [], 'packages_in: a document with none gives an empty list' );
};

subtest 'passes_value_on' => sub {
    my %cases = (
        'the last statement of a sub'          => [ 1, q{sub f { first(); mark() }} ],
        'the last statement of an anon sub'    => [ 1, q{my $f = sub { mark() };} ],
        'the last statement of a do block'     => [ 1, q{my $x = do { mark() };} ],
        'the last statement of an eval block'  => [ 1, q{eval { mark() } or die;} ],
        'the last statement of a map block'    => [ 1, q{my @x = map { mark() } @y;} ],
        'a statement before the last'          => [ 0, q{sub f { mark(); last_one() }} ],
        'the last statement of the file'       => [ 0, q{first(); mark();} ],
        'the last statement of an if block'    => [ 0, q{if ($x) { mark() }} ],
        'the last statement of a foreach loop' => [ 0, q{foreach my $h (@h) { mark() }} ],
        'the last statement of a bare block'   => [ 0, q{{ mark() }} ],
    );
    foreach my $case ( sort keys %cases ) {
        my ( $expected, $source ) = @{ $cases{$case} };
        my $doc    = PPI::Document->new( \$source );
        my $passes = passes_value_on( $mark_in->($doc)->statement );
        is( $passes ? 1 : 0, $expected, "passes_value_on: $case" );
    }

    my $doc   = PPI::Document->new( \q{my $x = do { mark() };} );
    my $block = passes_value_on( $mark_in->($doc)->statement );
    is( $block && $block->sprevious_sibling->content, 'do', 'passes_value_on: returns the block that takes the value' );
};

done_testing;
