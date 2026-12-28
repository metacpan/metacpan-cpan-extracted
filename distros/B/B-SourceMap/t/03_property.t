=pod

Expressions are made at random, together with the places of their operators.

=cut

use v5.38;
use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';

use lib 't/lib';
use Compiled qw(places_of);
use Test2::Tools::FastCheck;

# Constants used in a condition and the like are of no interest here
$SIG{__WARN__} = sub { };

my $space    = fc->constant_from(' ', "\n", "\t", " # && || ( if\n", '  ');
my $operator = fc->constant_from(qw(&& || // == != < > <= >= <=> eq ne lt gt le ge cmp + - * / % ** . x & | ^ << >> and or xor ?));
my $variable = fc->constant_from(
    '$_[0]',
    '$x',
    'wantarray',
    '!$x',
    'defined($x)',
    '"a$x"',
    '$h{and}',
    '${$x}{or}',
    'f($x, $y)',
    '-$x',
    '[$x, $y]',
    'sub { $x }',
    '&f',
    '$x =~ /&&/',
);
my $constant = fc->constant_from(1, 0, q{'||'}, "'a\n&&\nb'", 'ONE');

sub operation ($operand) {
    return fc->letrec(sub ($tie) {
        my $expression = $tie->('expression');
        return {
            expression => fc->oneof({ depth_size => 'medium', with_cross_shrink => 1 }, $operand, $tie->('operation')),
            operation  => fc->tuple($operator, $expression, $expression, $expression, $space, $space),
        };
    })->{operation};
}

# Adds the source to the text, and returns the places of the operators from the outside to the inside
sub write_source ($text, $node) {
    if (!ref $node) {
        $$text .= $node;
        return $node =~ /^"/ ? 'concat: in a quote' : ()
    }
    my ($operator, $left, $right, $other, $before, $after) = @$node;

    $$text .= '(';
    my @left = write_source($text, $left);
    $$text .= $before;
    my $place = place($text, $operator);
    $$text .= $operator . $after;
    my @right = write_source($text, $right);
    if ($operator eq '?') {
        $$text .= $before . ':' . $after;
        push @right, write_source($text, $other)
    }
    $$text .= ')';
    return ($place, @left, @right);
}

sub place ($text, $token) { return sprintf '%s %d:%d', $token, 1 + ($$text =~ tr/\n//), length($$text) - (rindex($$text, "\n") + 1) }

my $START = 'use constant ONE => 1; my ($x, $y, %h); sub f; sub { ';

property 'every operator is found where it was written' => [ operation($variable) ], sub ($node) {
    my $text   = $START;
    my @places = write_source(\$text, $node);
    is places_of("$text }"), \@places, $text;
};

property 'so is the keyword of a condition' => [ operation($variable), fc->constant_from(qw(if unless while until)), fc->boolean, $space ], sub ($node, $keyword, $is_block, $space) {
    my $text  = $START . ($is_block ? '' : "f(1)$space");
    my $place = place(\$text, $keyword);
    $text .= "$keyword$space(";
    my @places = write_source(\$text, $node);
    $text .= $is_block ? ')' . $space . '{ f(2) }' : ')';
    is places_of("$text }"), [ $place, @places ], $text;
};

property 'constants make operators disappear, but never misplace one' => [ operation(fc->oneof($variable, $constant)) ], sub ($node) {
    my $text   = $START;
    my @places = write_source(\$text, $node);
    for my $found (places_of("$text }")->@*) {
        next if $found =~ /: /;
        shift @places while @places && $places[0] ne $found;
        ok scalar(@places), "$found in $text";
        shift @places;
    }
};

done_testing;
