=pod

Expressions made at random, written without the parentheses that Perl does not need. For each
mutant the same expression is computed here with all of them, to know whether the test can notice.
The source that is shown for the mutant has to give the same too.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate);
use Test2::Mutation::Mutators qw(changed_lines mutations_of);

my %looseness = ('*' => 1, '+' => 2, '-' => 2, '<' => 3, '>=' => 3, '==' => 4, '&&' => 5, '||' => 6, '//' => 6);
my @operators = sort keys %looseness;
my @inputs    = map { my $x = $_; map { my $y = $_; map { [ $x, $y, $_ ] } 0, 1, 3 } 0, 2, 3 } 0, 1, 2;

# An operand, or { operator, left, right }
sub random_tree ($depth) {
    return qw($x $y $z)[ rand 3 ] if !$depth || rand() < 0.15;
    return { operator => $operators[ rand @operators ], left => random_tree($depth - 1), right => random_tree($depth - 1) };
}

# Whether Perl would read the operand another way without parentheses
sub needs_parentheses ($tree, $side) {
    my $operand = $tree->{$side};
    return 0 if !ref $operand;
    my ($inside, $outside) = map { $looseness{ $_->{operator} } } $operand, $tree;
    return $inside > $outside || $inside == $outside && ($side eq 'right' || $outside == 3 || $outside == 4);
}

# Without these parentheses, and with the column of each operator
sub short_text ($tree, $column) {
    return $tree if !ref $tree;
    my $text = '';
    for my $side (qw(left right)) {
        my $open = needs_parentheses($tree, $side) ? '(' : '';
        $text .= $open;
        $text .= short_text($tree->{$side}, $column + length $text) . ($open && ')');
        next if $side eq 'right';
        $tree->{column} = $column + length($text) + 1;
        $text          .= " $tree->{operator} ";
    }
    return $text;
}

sub whole_text ($tree) {
    return ref $tree ? '(' . whole_text($tree->{left}) . " $tree->{operator} " . whole_text($tree->{right}) . ')' : $tree;
}

sub results_of ($tree, @some) { return results_of_source('sub ($x, $y, $z) { ' . whole_text($tree) . ' }', @some) }

sub results_of_source ($source, @some) {
    my $code = eval "no warnings; $source" or die "$source: $@";
    return map { my $input = $_; eval { $code->(@$input) } // 'dies' } @some;
}

sub nodes ($tree) { return ref $tree ? ($tree, nodes($tree->{left}), nodes($tree->{right})) : () }

my $module = "package Random; use v5.38; no warnings;\n";
my $test   = "use v5.38; use Test2::V0; use Random;\n";
my (@trees, @checked, @lines);
while (@trees < 60) {
    my $tree = random_tree(3);
    next if !ref $tree;
    my $number = push @trees, $tree;
    my $start  = "sub f$number (\$x, \$y, \$z) { ";
    push @lines, $start . short_text($tree, length $start) . ' }';
    $module .= "$lines[-1]\n";
    my @some = @inputs[ map { rand @inputs } 1 .. 3 ];
    push @checked, \@some;
    my @results = results_of($tree, @some);
    $test .= "is Random::f$number(" . join(', ', $some[$_]->@*) . "), '$results[$_]';\n" for 0 .. $#some;
}

my $result = mutate('lib/Random.pm' => "${module}1;\n", 't/random.t' => "${test}done_testing;\n");
is $result->{broken}, [], 'the expressions give the same with all the parentheses' or diag map { $_->{output} } $result->{broken}->@*;
my %status = map { ("$_->{line}:$_->{column} $_->{replacement}" => $_->{status}) } $result->{mutants}->@*;

my %shown = map { ("$_->{line}:$_->{column} $_->{replacement}" => changed_lines($_, [ '', @lines ])->{ $_->{line} }) } $result->{mutants}->@*;

my %count;
for my $index (0 .. $#trees) {
    my $tree     = $trees[$index];
    my @expected = results_of($tree, $checked[$index]->@*);
    for my $node (nodes($tree)) {
        my $text = $node->{operator};
        # The op only matters for the ones of B::SourceMap
        for my $replacement (map { $_->{text} } mutations_of({ op => 'and', text => $text })) {
            my ($everything, @changed) = do {
                local $node->{operator} = $replacement;
                (join(' ', results_of($tree, @inputs)), results_of($tree, $checked[$index]->@*));
            };
            my $shown = $shown{ $index + 2 . ":$node->{column} $replacement" } =~ s/\Asub f[0-9]+/sub/r;
            is join(' ', results_of_source($shown, @inputs)), $everything, "$text -> $replacement as it is shown" or diag "$lines[$index]\n$shown";
            my $expected = "@changed" eq "@expected" ? 'survived' : 'killed';
            my $status   = delete $status{ $index + 2 . ":$node->{column} $replacement" } // 'missing';
            $status = 'survived' if $status eq 'not reached';
            $count{$status}++;
            next if $status eq $expected;
            is $status, $expected, "$text -> $replacement at $node->{column}" or diag "$lines[$index]\n", map { "[@$_] " } $checked[$index]->@*;
        }
    }
}
is \%status, {}, 'there are no others';
is $count{missing}, undef, 'none is missing';
ok $count{killed} > 50 && $count{survived} > 50, 'as expected' or diag join ' ', %count;
note join ' ', map { "$_ $count{$_}" } sort keys %count;

done_testing;
