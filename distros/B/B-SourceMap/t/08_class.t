use v5.38;
use Test2::V0;
use lib 't/lib';
use Compiled qw(write_module);
use B::SourceMap;

# Every operator of the source, with its operands or its condition
sub found_in ($code) {
    my $path      = write_module($code);
    my @lines     = map { "$_\n" } split /\n/, $code, -1;
    my $operators = B::SourceMap->record($path, sub { require $path });
    return [ map {
        my $range = $_->{text} =~ /\A(?:if|while)\z/ ? $_->{condition} : $_->{expression};
        is substr($lines[ $_->{line} - 1 ], $_->{column}, length $_->{text}), $_->{text}, "$_->{text} is at $_->{line}:$_->{column}";
        "$_->{text}: " . (!$range ? 'not known' : $range->{end_line} != $range->{line} ? 'several lines' : substr($lines[ $range->{line} - 1 ], $range->{column}, $range->{end_column} - $range->{column}));
    } sort { $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column} } grep { !$_->{unknown} } @$operators ];
}

my $class = <<'PERL';
use v5.38;
use experimental 'class';
class My::Shop 1.0 {
    field $price :param;
    field $rate  :param //= 2;
    field $is_big = $price > 100 && $rate;
    field @prices = map { $_ * 2 } 1 .. 3;
    our $count = 0;
    ADJUST { $count += 1 if $price < 10 }
    method total ($n = $rate + 1) { return $price * $n if $n }
    method later { return method { $price == 5 || $rate } }
    method loop ($i) { while ($i > 0) { $i -= 1 } }
    sub plain ($x) { return $x ? 1 : 0 }
}
class My::Shop::Small :isa(My::Shop);
field $size = 1 + 2;
method is_small { return $size <= 3 }
PERL
is found_in($class), [
    '>: $price > 100',
    '&&: $price > 100 && $rate',
    '*: $_ * 2',
    '+=: $count += 1',
    'if: $price < 10',
    '<: $price < 10',
    '+: $rate + 1',
    '*: $price * $n',
    'if: $n',
    '==: $price == 5',
    '||: $price == 5 || $rate',
    'while: $i > 0',
    '>: $i > 0',
    '-=: $i -= 1',
    '?: $x ? 1 : 0',
    '<=: $size <= 3',
], 'the class feature';

is found_in(<<'PERL'), [ '+: $_[0] + 1', '||: $x || 2', '&&: $x && $n', '-: $x - 5' ], 'defaults in a signature';
use v5.38;
no warnings;
sub f ($n = $_[0] + 1) { }
sub g ($x, $n = $x || 2, $m = $x && $n) { }
sub h ($x, $n //= $x - 5) { }
PERL

done_testing;
