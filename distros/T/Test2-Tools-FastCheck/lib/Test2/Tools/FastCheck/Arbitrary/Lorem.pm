package Test2::Tools::FastCheck::Arbitrary::Lorem;

use v5.36;

# Ported from src/arbitrary/lorem.ts and src/arbitrary/_internals/mappers/WordsToLorem.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Arbitrary::Array qw(array);
use Test2::Tools::FastCheck::Arbitrary::Constant qw(constant);
use Test2::Tools::FastCheck::Arbitrary::Frequency qw(oneof);
use Test2::Tools::FastCheck::Util qw(assert_unmappable fail is_string parse_options);

our @EXPORT_OK = qw(lorem);

# word:weight - the comma is part of the word
my @WORDS = map { [ split /:/ ] } split ' ', <<'WORDS';
    non:6 adipiscing:5 ligula:5 enim:5 pellentesque:5 in:5 augue:5 et:5 nulla:5 lorem:4 sit:4 sed:4 diam:4
    fermentum:4 ut:4 eu:4 aliquam:4 mauris:4 vitae:4 felis:4 ipsum:3 dolor:3 amet,:3 elit:3 euismod:3 mi:3
    orci:3 erat:3 praesent:3 egestas:3 leo:3 vel:3 sapien:3 integer:3 curabitur:3 convallis:3 purus:3 risus:2
    suspendisse:2 lectus:2 nec,:2 ultricies:2 sed,:2 cras:2 elementum:2 ultrices:2 maecenas:2 massa,:2
    varius:2 a,:2 semper:2 proin:2 nec:2 nisl:2 amet:2 duis:2 congue:2 libero:2 vestibulum:2 pede:2 blandit:2
    sodales:2 ante:2 nibh:2 ac:2 aenean:2 massa:2 suscipit:2 sollicitudin:2 fusce:2 tempus:2 aliquam,:2 nunc:2
    ullamcorper:2 rhoncus:2 metus:2 faucibus,:2 justo:2 magna:2 at:2 tincidunt:2 consectetur:1 tortor,:1
    dignissim:1 congue,:1 non,:1 porttitor,:1 nonummy:1 molestie,:1 est:1 eleifend:1 mi,:1 arcu:1
    scelerisque:1 vitae,:1 consequat:1 in,:1 pretium:1 volutpat:1 pharetra:1 tempor:1 bibendum:1 odio:1 dui:1
    primis:1 faucibus:1 luctus:1 posuere:1 cubilia:1 curae,:1 hendrerit:1 velit:1 mauris,:1 gravida:1 ornare:1
    ut,:1 pulvinar:1 varius,:1 turpis:1 nibh,:1 eros:1 id:1 aliquet:1 quis:1 lobortis:1 consectetuer:1 morbi:1
    vehicula:1 tortor:1 tellus,:1 id,:1 eu,:1 quam:1 feugiat,:1 posuere,:1 iaculis:1 lectus,:1 tristique:1
    mollis,:1 nisl,:1 vulputate:1 sem:1 vivamus:1 placerat:1 imperdiet:1 cursus:1 rutrum:1 iaculis,:1 augue,:1
    lacus:1
WORDS

sub _words_unmapper ($word_arb, $value) {
    return map {
        if (!$word_arb->can_shrink_without_context($_)) {
            $_ .= ',';
            assert_unmappable($word_arb->can_shrink_without_context($_));
        }

        $_;
    } split / /, $value, -1;
}

sub lorem (@args) {
    my $c = parse_options('fc->lorem', [ qw(max_count mode size) ], \@args);
    my ($max_count, $mode) = ($c->{max_count}, $c->{mode} // 'words');
    fail('fc->lorem has to produce at least one word or sentence')
        if defined $max_count && $max_count < 1;
    fail("fc->lorem received an unknown mode '$mode'")
        unless $mode eq 'words' || $mode eq 'sentences';

    my $word_arb = oneof(map { { arbitrary => constant($_->[0]), weight => $_->[1] } } @WORDS);
    my @size     = (min_length => 1, max_length => $max_count, size => $c->{size});

    if ($mode eq 'words') {
        return array($word_arb, @size)->map(
            sub ($words) {
                join ' ', map { s/,\z//r } @$words;
            },
            sub ($value) {
                assert_unmappable(is_string($value));
                [ _words_unmapper($word_arb, $value) ];
            },
        );
    }

    my $sentence_arb = array($word_arb, min_length => 1, size => 'small')->map(
        sub ($words) { ucfirst(join(' ', @$words) =~ s/,\z//r) . '.' },
        sub ($value) {
            assert_unmappable(is_string($value) && $value =~ /\A[^a-z].*[^,]\.\z/s
                || $value =~ /\A[^a-z,]\.\z/);
            my @words = split / /, lcfirst(substr $value, 0, -1), -1;

            # The comma can only have been dropped from the last word
            my ($last) = _words_unmapper($word_arb, pop @words);
            return [ @words, $last ];
        },
    );

    return array($sentence_arb, @size)->map(
        sub ($sentences) { join ' ', @$sentences },
        sub ($value) {
            assert_unmappable(is_string($value));
            [ split /(?<=\.) /, $value, -1 ];
        },
    );
}

1;
