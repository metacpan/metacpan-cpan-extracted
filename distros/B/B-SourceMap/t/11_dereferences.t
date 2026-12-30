=pod

What is dereferenced, or has a method called on it.

=cut

use v5.38;
use utf8;
use Test2::V0;
use B ();

use lib 't/lib';
use Compiled qw(write_module);
use B::SourceMap;

# Each as "op text", from the left to the right, and from the inside to the outside
sub dereferences_in ($code) {
    utf8::encode($code);
    my $path = write_module("no strict; use utf8; $code");
    B::SourceMap->record($path, sub { require $path });
    my @lines = split /^/m, "no strict; use utf8; $code";
    my @found;
    for my $dereference (sort { _end($a) <=> _end($b) || $b->{operand}{column} <=> $a->{operand}{column} } B::SourceMap->dereferences->@*) {
        my $operand = $dereference->{operand};
        my @inside  = @lines[ $operand->{line} - 1 .. $operand->{end_line} - 1 ];
        substr($inside[-1], $operand->{end_column}) = '';
        push @found, "$dereference->{op} " . substr join('', @inside), $operand->{column};
    }
    utf8::decode($_) for @found;
    return \@found;
}

sub _end ($dereference) { return $dereference->{operand}{end_line} * 1000 + $dereference->{operand}{end_column} }

subtest 'a method' => sub {
    is dereferences_in('sub { $x->name }'), ['method_named $x'], 'a variable';
    is dereferences_in('sub { $x->{a}->name(1, f(2)) + 1 }'), [ 'rv2hv $x', 'method_named $x->{a}' ], 'an element, and arguments';
    is dereferences_in('sub { 1 + f($x)->a->b }'), [ 'method_named f($x)', 'method_named f($x)->a' ], 'one after the other';
    is dereferences_in('sub { $x->$y; $x->$y(1); $x->${\ "a"}(2) }'), [ 'method $x', 'method $x', 'method $x', 'rv2sv \ "a"' ], 'with a name that is known later';
    is dereferences_in('sub { $x->SUPER::a; $x->Other::a; $x->Other::SUPER::a }'), [ 'method_super $x', 'method_redir $x', 'method_redir_super $x' ], 'of another class';
    is dereferences_in('sub { Some::Class->new->a }'), [ 'method_named Some::Class', 'method_named Some::Class->new' ], 'a class';
    is dereferences_in('sub { $x->a; new Some 5; new Some::Class(6); new Some $x->{a} }'), ['method_named $x'], 'not in front of the object';
    is dereferences_in("sub { \$x # one\n  ->a\n  ->b }"), [ 'method_named $x', "method_named \$x # one\n  ->a" ], 'on several lines';
};

subtest 'a subscript' => sub {
    is dereferences_in('sub { $x->{a}{b}[0]->[1] }'), [ 'rv2hv $x', 'rv2hv $x->{a}', 'rv2av $x->{a}{b}', 'rv2av $x->{a}{b}[0]' ], 'a chain';
    is dereferences_in('sub { $x{a}{b}; $x[0][1] }'), [ 'rv2hv $x{a}', 'rv2av $x[0]' ], 'of a hash and an array';
    is dereferences_in('sub { $x->{ $y->{a} }[ $y->[0] + 1 ] }'), [ 'rv2hv $x', 'rv2hv $y', 'rv2av $x->{ $y->{a} }', 'rv2av $y' ], 'in another one';
    is dereferences_in('sub { (f())[0]->{a}; ($x || $y)->{a}; f(1)->{a}{b} }'), [ 'rv2hv (f())[0]', 'rv2hv ($x || $y)', 'rv2hv f(1)', 'rv2hv f(1)->{a}' ], 'of an expression';
    is dereferences_in('sub { $$x{a}; $$x[0]; ${$x}{b} }'), [ 'rv2hv $x', 'rv2av $x', 'rv2hv $x' ], 'with the sigil in front';
    is dereferences_in('sub { @$x{qw(a b)}; $x->@{qw(a b)}; $x->@[0, 1]; $x->%{a} }'), [ 'rv2hv $x', 'rv2hv $x', 'rv2av $x', 'rv2hv $x' ], 'a slice';
    is dereferences_in('sub { $x->{a}->(1); $x->{b}(2); $x->() }'), [ 'rv2hv $x', 'rv2cv $x->{a}', 'rv2hv $x', 'rv2cv $x->{b}', 'rv2cv $x' ], 'a call';
};

subtest 'all of it' => sub {
    is dereferences_in('sub { @$x; %$x; $$x; $#$x; $#{$x}; &$x; &$x(1) }'), [ map { "$_ \$x" } qw(rv2av rv2hv rv2sv rv2av rv2av rv2cv rv2cv) ], 'a name';
    is dereferences_in('sub { @$$x; @$Other::x; @$名前; @$Other::; @$a::::b }'), [ 'rv2sv $x', 'rv2av $$x', 'rv2av $Other::x', 'rv2av $名前', 'rv2av $Other::', 'rv2av $a::::b' ], 'other names';
    is dereferences_in('sub { @{ $x->{a} }; %{f()}; ${ $x } }'), [ 'rv2hv $x', 'rv2av $x->{a}', 'rv2hv f()', 'rv2sv $x' ], 'a block';
    is dereferences_in('sub { $x->@*; $x->%*; $x->$*; $x->$#*; $x->&* }'), [ map { "$_ \$x" } qw(rv2av rv2hv rv2sv rv2av rv2cv) ], 'behind it';
};

is dereferences_in('sub { $x; @x; %x; f(1); &f; \&f; $x{a}; $x[0]; "$x->{a} @{$y}"; print {$x} 1 }'), [], 'nothing is, or it is in a quote';
is dereferences_in("sub { \n#line 5\n   \$x->{a}; }\n\n\n"), [], 'not at a place that a #line claims';

# The ops of a sub with this name
sub ops_of ($name, $sub) {
    my @found;
    my @left = (B::svref_2object($sub)->ROOT);
    while (my $op = shift @left) {
        push @found, $op if $op->name eq $name;
        next if !($op->flags & B::OPf_KIDS);
        for (my $kid = $op->first; $$kid; $kid = $kid->sibling) {
            push @left, $kid
        }
    }
    return @found;
}

subtest 'a multideref' => sub {
    my $path = write_module('my (%h, $x); our $y; our @subs = (sub { $x->{a}[0]{b} }, sub { $h{a}{b}[1] }, sub { $y->[0]{a} }, sub { f()->[0]{a} })');
    our @subs;
    B::SourceMap->record($path, sub { require $path });
    my $dereferences = B::SourceMap->dereferences;
    for ([ 0 .. 2 ], [ 0, 1 ], [ 0, 1 ], [ 0, 1 ]) {
        my $sub = shift @subs;
        my ($op) = ops_of('multideref', $sub);
        my $first = ${ $op->first };
        my ($start) = grep { $_->{address} == $first } @$dereferences;
        $first = $start->{innermost} if $start;
        is [ sort map { $_->{level} } grep { ($_->{innermost} // 0) == $first } @$dereferences ], $_, 'its first child leads to all of the levels';
    }
    ref_is(B::SourceMap->dereferences, $dereferences, 'the same when asked again');
};

my $gone = write_module('sub { $x->{a} }' =~ s/\A/no strict; /r);
B::SourceMap->record($gone, sub { require $gone });
unlink $gone or die $!;
is scalar(B::SourceMap->dereferences->@*), 1, 'after the file is gone';

done_testing;
