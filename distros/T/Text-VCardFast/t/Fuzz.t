use strict;
use warnings;

use Test::More;
use Text::VCardFast qw(vcard2hash hash2vcard);

# What hash2vcard writes from a random hash, vcard2hash reads back as the
# same thing.  The seed is fixed, so a failure can be repeated.
srand(1);

sub pick { my ($from, $max) = @_; return join '', map { $from->[rand @$from] } 1 .. rand($max) }

# as hash2vcard writes text: without control characters but TAB and LF
sub clean { my $s = shift; $s =~ tr/\x00-\x08\x0b-\x1f\x7f//d; return $s }
sub lower { my $s = clean(shift); $s =~ tr/A-Z/a-z/; return $s }

my @name = ("\x01", "\x7f", "\x0b", "\x0c", " ", "\t", qw(b e g i n d begin end END x), "-", "\xe9");
my @text = (@name, "\\", ",", "\"", "^", ":", ";", ".", "=", "\n", "\r", "\0");

sub random_card {
  my $depth = shift;
  my %props;
  for (1 .. rand 4) {
    # now and then a name with characters that must be refused
    my $name = pick(rand() < 0.95 ? \@name : \@text, 5);
    my $prop = { name => $name, value => pick(\@text, rand() < 0.1 ? 120 : 8) };
    $prop->{group} = pick(\@name, 4) if rand() < 0.3;
    $prop->{params} = { map { pick(\@name, 4) => [pick(\@text, 6)] } 1 .. rand 3 } if rand() < 0.4;
    push @{$props{$name}}, $prop;
  }
  my $card = { type => pick(\@text, 6), properties => \%props };
  $card->{objects} = [map { random_card($depth + 1) } 1 .. rand 3] if $depth < 3 and rand() < 0.5;
  return $card;
}

# a card as text to compare: its type, properties in any order, and
# subcards in order
sub summary {
  my $card = shift;
  my @props;
  for my $prop (map { @$_ } values %{$card->{properties}}) {
    my $params = $prop->{params} || {};
    my @params;
    for my $name (keys %$params) {
      push @params, map { lower($name) . '=' . clean($_) } @{$params->{$name}};
    }
    # an empty group is the same as none
    push @props, join '|', lower($prop->{group} // ''), lower($prop->{name}),
      clean($prop->{value}), sort @params;
  }
  return '{' . join("\x1e", lower($card->{type}), sort(@props), map { summary($_) } @{$card->{objects} || []}) . '}';
}

{
  my ($written, $refused, @bad) = (0, 0);
  for (1 .. 10_000) {
    my $card = random_card(0);
    my $text = eval { hash2vcard({ objects => [$card] }) };
    if (!defined $text) {
      $refused++;
      push @bad, "died: $@" unless $@ =~ /can't be written/;
      next;
    }
    $written++;
    my $back = eval { vcard2hash($text) };
    if (!$back) {
      push @bad, "$@ reading:\n$text";
      next;
    }
    my @cards = @{$back->{objects}};
    push @bad, "read back differently:\n$text" unless @cards == 1 and summary($cards[0]) eq summary($card);
  }
  cmp_ok($written, '>', 1000, 'hash2vcard: enough cards written');
  cmp_ok($refused, '>', 100, 'hash2vcard: enough cards refused');
  is(scalar @bad, 0, 'hash2vcard: every card written reads back the same') or diag $bad[0];
}

done_testing;
