#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/App-fperlcritic-Index.t - the find of the index against the find of PPI

=head1 DESCRIPTION

The contract of the index is that C<find> and C<find_first> give what PPI
gives.  So the main subtest asks every node of each document the same
queries, once through the subs of PPI that the index replaces, and once
through the installed index, and compares the elements found by identity.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use PPI          ();
use Scalar::Util ();

my %original = map { $_ => PPI::Node->can($_) } qw{ find find_first };

use App::fperlcritic::Index;

my $fixture = <<'PERL';
package Fixture;
use strict;
my %h = ( a => [ 1, 2 ], b => { c => sub { return shift } } );
sub outer {
    my ($x) = @_;
    for my $i ( 0 .. $#{$x} ) { next if !$i; print $x->[$i] }
    if ( $x ) { { local $_ = 1; } } elsif ( !$x ) { die } else { return [ map { $_ * 2 } grep { $_ } @$x ] }
    my @empty = ();
    return ( $h{a}[0], qw{ q w }, "s$x", ${ \ 'ref' } );
}
=pod

Text.

=cut
sub inner { outer( [ 3, 4 ] ) }
1;
__END__
data
PERL

# Each query, with a name for its assertion.  The code queries cover a match
# on every element, a prune of each block, and code that dies part of the way.
my %queries = (
    'a class with its prefix'    => 'PPI::Token::Word',
    'a class without its prefix' => 'Token::Symbol',
    'a class with subclasses'    => 'PPI::Structure',
    'the class of every token'   => 'PPI::Token',
    'the class of every element' => 'PPI::Element',
    'a class that is not there'  => 'PPI::Token::HereDoc',
    'code that takes everything' => sub { 1 },
    'code that prunes blocks'    => sub { $_[1]->isa('PPI::Structure::Block') ? undef : $_[1]->isa('PPI::Token::Operator') },
    'code that dies'             => sub { die "stop\n" if $_[1]->isa('PPI::Token::Number'); $_[1]->isa('PPI::Token::Word') },
);

# What a query gives, as a list of addresses, or a scalar for '' and undef.
my $summary = sub {
    my ($found) = @_;
    return 'undef'    if !defined $found;
    return "'$found'" if !ref $found;
    if ( ref $found eq 'ARRAY' ) {
        my @addresses;
        foreach my $element (@$found) { push @addresses, Scalar::Util::refaddr($element) }
        return \@addresses;
    }
    return Scalar::Util::refaddr($found);
};

my $answers = sub {
    my ( $doc, $find, $find_first ) = @_;
    my @nodes = ( $doc, @{ $doc->find('PPI::Node') || [] } );
    my %got;
    foreach my $name ( sort keys %queries ) {
        foreach my $node (@nodes) {
            push @{ $got{$name} }, [ $summary->( $find->( $node, $queries{$name} ) ), $summary->( $find_first->( $node, $queries{$name} ) ) ];
        }
    }
    return \%got;
};

subtest 'find and find_first give what PPI gives' => sub {
    my %documents = ( fixture => \$fixture );
    @documents{qw{ PPI/Node.pm PPI/Lexer.pm }} = @INC{qw{ PPI/Node.pm PPI/Lexer.pm }};
    foreach my $label ( sort keys %documents ) {
        my $doc = PPI::Document->new( $documents{$label} ) or die "$label: " . PPI::Document->errstr;

        # The nodes are listed before the install, so that both runs ask the
        # same nodes in the same order.
        my $expected = $answers->( $doc, @original{qw{ find find_first }} );
        App::fperlcritic::Index->install;
        my $got = $answers->( $doc, sub { $_[0]->find( $_[1] ) }, sub { $_[0]->find_first( $_[1] ) } );
        foreach my $name ( sort keys %queries ) {
            is( $got->{$name}, $expected->{$name}, "$label: $name gives what PPI gives, from every node" );
        }
        ok( App::fperlcritic::Index->of($doc), "$label: the queries read an index" );
    }
};

subtest install => sub {
    ok( App::fperlcritic::Index->install, 'a second install returns true' );
    my $doc = PPI::Document->new( \'my $x = 1;' );
    is( scalar @{ $doc->find('PPI::Token::Symbol') }, 1, 'a second install does not wrap find twice' );
};

subtest of => sub {
    my $doc       = PPI::Document->new( \'foo(1);' );
    my $statement = $doc->schild(0);
    ref_is( App::fperlcritic::Index->of($statement), App::fperlcritic::Index->of($doc), 'a node and its document share one index' );

    $statement->remove;
    is( App::fperlcritic::Index->of($statement),              undef, 'a node that is in no document has no index' );
    is( $statement->find('PPI::Token::Number')->[0]->content, '1',   'such a node is searched by PPI' );
};

subtest forget => sub {
    my $doc    = PPI::Document->new( \'foo(1); bar(2);' );
    my $before = App::fperlcritic::Index->of($doc);
    ok( App::fperlcritic::Index->forget( 'not an element', $doc ), 'forget passes over what is not an element' );
    ref_is_not( App::fperlcritic::Index->of($doc), $before, 'a forgotten document gets a new index' );

    my $words = sub {
        my @words;
        foreach my $word ( @{ $doc->find('PPI::Token::Word') || [] } ) { push @words, $word->content }
        return \@words;
    };
    is( $words->(), [qw{ foo bar }], 'the words of the document' );

    $doc->schild(1)->remove;
    is( $words->(), ['foo'], 'a statement that is removed is not found' );

    my $word = PPI::Token::Word->new('baz');
    $doc->schild(0)->schild(0)->insert_after($word);
    is( $words->(), [qw{ foo baz }], 'a token that is inserted is found' );

    my $statement = PPI::Statement->new;
    $statement->add_element( PPI::Token::Word->new('qux') );
    $doc->add_element($statement);
    is( $words->(), [qw{ foo baz qux }], 'an element that is added is found' );

    $word->replace( PPI::Token::Word->new('quux') );
    is( $words->(), [qw{ foo quux qux }], 'a token that replaces another is found' );

    push @{ $doc->{children} }, PPI::Statement->new( PPI::Token::Word->new('corge') );
    is( $words->(), [qw{ foo quux qux }], 'a write to the children directly is not seen' );
    App::fperlcritic::Index->forget($doc);
    is( $words->(), [qw{ foo quux qux corge }], 'until forget is called for the document' );
};

done_testing;
