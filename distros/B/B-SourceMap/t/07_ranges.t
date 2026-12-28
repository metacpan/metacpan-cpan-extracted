use v5.38;
use Test2::V0;
use lib 't/lib';
use Compiled qw(write_module);
use B::SourceMap;

my $START = 'no strict; sub f; sub g; sub first(&@); sub h(&@); BEGIN { *main::h = \&h } my ($x, $y, %h, @l); sub { ';

# The source of the condition of the operator at this place, or of all of the expression, or nothing
sub source_at ($name, $code, $place) {
    my $path             = write_module($code);
    local $SIG{__WARN__} = sub { };
    my @lines            = map { "$_\n" } split /\n/, $code, -1;
    my $before           = substr $code, 0, $place;
    my ($line, $column) = (1 + ($before =~ tr/\n//), $place - (rindex($before, "\n") + 1));
    my ($operator)      = grep { !$_->{unknown} && $_->{line} == $line && $_->{column} == $column } B::SourceMap->record($path, sub { require $path })->@*;
    return 'no operator' if !$operator;
    my ($end_line, $end_column);
    ($line, $column, $end_line, $end_column)     = ($operator->{$name} // return)->@{ qw(line column end_line end_column) };
    substr($lines[ $end_line - 1 ], $end_column) = '';
    return substr join('', @lines[ $line - 1 .. $end_line - 1 ]), $column;
}

sub condition_at (@where) { return source_at('condition', @where) }

sub condition ($before, $condition, $after, $text) {
    my $context = context();
    my $code    = "$START$before$condition$after }";
    my $place   = $text eq '?' ? index($code, '?', length "$START$before$condition") : rindex("$START$before", $text);
    is condition_at($code, $place), $condition, "$before$condition$after" =~ s/\n/\\n/gr;
    $context->release;
}

# The operator is the one between <<< and >>>
sub expression ($before, $expression, $after) {
    my $context = context();
    my $code    = "$START$before$expression$after }";
    my $place   = index $code, '<<<';
    s/<<<(.+?)>>>/$1/ for $code, $expression;
    is source_at('expression', $code, $place), $expression, "$before$expression$after" =~ s/\n/\\n/gr;
    $context->release;
}

my @conditions = (
    '$x',
    '!$x',
    '-$x',
    '$$x',
    '$x->{a}[0]',
    '$x->m(1)',
    '@l',
    '$#l',
    '5 + $x',
    '.5 + $x',
    "'a' eq \$x",
    '"a$x"',
    '"\U$x"',
    '"@{[$x]}b"',
    '$x ne ""',
    '$x == 1 && $y || f',
    'defined $x',
    'f($x)',
    'Foo::Bar->new($x)',
    'do { h { $_ } @l }',
    'sub { $x }',
    '($x ? 1 : 0)',
    '[1, $x]',
    '/a$x/',
    '$x =~ /b/',
    'my $z',
    '-f $x',
    '<STDIN>',
    'qq(a$x)',
    'q(a) eq $x',
    '$h{$x ? 1 : 2}',
    '(h { $_ } @l) && $x',
    "\$x # not ? :\n && \$y",
    'wantarray',
    'shift',
);

subtest '? :' => sub {
    condition 'return ', $_, ' ? $y : 2', '?' for @conditions;

    condition $_, '$x == 1', ' ? $y : 2', '?'
            for '', '1; ', '$y = ', '$y += ', '1, ', 'not ', '$y or ', 'g ', 'g 1, ', 'return g ', 'die ', 'Carp::croak ', 'print STDERR ', 'print {$y} ', 'print $y ',
            'push @l, ', 'join "a$x", ', '"b$x", ', 'grep { $_ } ', 'h { $_ } ', '$x ? 1 : ', '$x ? 1 : h { $_ } ', 'if ($x) { 1 } ', 'if ($x) { 1 } else { 2 } ',
            'sub { 1 }, ', "return # c ? d\n  ", "1;\n\n=pod\n\n\$x ? 1 : 2\n\n=cut\n\n";

    # A statement after a block does not always start with a token that the lexer tells of
    condition 'if ($x) { 1 } ', $_, ' ? $y : 2', '?' for '1 == $x', "'a' eq \$x", '"a$x"', 'Foo::Bar->new';
};

subtest 'keywords' => sub {
    for my $keyword (qw(if unless while until)) {
        condition "$keyword (", $_, ') { 1 }', $keyword for @conditions;
        condition "f(1) $keyword ", $_, ';', $keyword for grep { !/^\(/ } @conditions;
        # Neither the string nor the name before the keyword is a token
        condition "Carp::croak 'a' $keyword ", '$x', '', $keyword;
        condition "print {\$x} \"a\$x\"\n $keyword ", '$x', ';', $keyword;
        condition "$keyword ( # a (\n  ", '$x', "\n )\n { 1 }", $keyword;
    }
    condition 'if ($y) { 2 } elsif (', '$x && $y', ') { 3 }', 'elsif';
    condition 'for (my $i = f(";"); ', '$i < 3', '; $i++) { 1 }', 'for';
    condition 'while (', 'my $z = shift @l', ') { 1 }', 'while';
    condition 'return ', '$x', ' ? 1 : CORE::length($y)', '?';
    condition 'if (', 'CORE::length($x)', ') { 1 }', 'if';
};

subtest 'not when it is not sure' => sub {
    is condition_at("$START$_ }", length($START) + index $_, '?'), undef, s/\n/\\n/r for 'CORE::die $x ? 1 : 2', 'return CORE::length($x) ? 1 : 2', 'sort g $x ? @l : 1', "return \$x && q(a # b) # or not\n ? 1 : 2", "return \$x && q#abc#\n ? 1 : 2", "return \$x && defined # or\n CORE::time\n ? 1 : 2";
    is condition_at("$START$_", length($START) + index $_, 'if'), undef, s/\n/\\n/gr for "print <<A if \$x\na\nA\n}", "if (f(<<A)\na\nA\n) { 1 } }", "f <<A if \$x\na\nA\n}", "if (\$x && q#abc#\n) { 1 } }", "if (\$x && \"a\nb#c\"\n) { 1 } }", "if (\$x && 'a\nb::c #'\n) { 1 } }", "if (\$x && '\n1#'\n) { 1 } }";
    is condition_at("$START if ($_\n\n ) { 1 } }", length("$START ")), $_, s/\n/\\n/r . ', and the end of the line' for '$x << 2', '$x > 1.5', '$x++', '$x =~ /foo/', '$h{q}', "f(\n1)";
    is condition_at("$START if ($_ # it's\n\n# :)\n) { 1 } }", length("$START ")), $_, "$_, and a comment" for '$x', '$x > 1.5', 'f($x)', '$h{q}', '$x eq "a"', '$My::f', '$q';
    is source_at('expression', "$START return 0 $_ \$x; }", length "$START return 0 "), undef, "nor is $_ an operator" for qw(if unless while until);
};

subtest 'operators with their operands' => sub {
    for my $around ([ '', '' ], [ 'return ', ';' ], [ 'g ', ';' ], [ 'g 1, ', ', 2' ], [ '$x = ', ' if $y' ], [ '$x || ', ' || $y' ], [ '$x // ', '' ], [ '(1, ', ')' ], [ 'print {$x} ', '' ],
        [ 'if ($x) { 1 } ', '' ], [ 'not ', ' or $y' ], [ 'abs(', ')' ], [ '-(', ')' ], [ 'f(1)->g(', ')' ], [ '$x ? ', ' : 1' ], [ '$x ? 1 : ', '' ], [ '[', ']' ], [ '$h{', '}' ], [ 'if (', ') { 1 }' ]) {
        expression $around->[0], $_, $around->[1]
                for '$x <<<&&>>> $y', '$x && f($y) <<<&&>>> "a$x"', '!$x <<<&&>>> defined $y', "'a' eq \$x <<<&&>>> \$y == 1", '-$x->{a}[0] <<<&&>>> [1, $y]', '$x <<<==>>> 1 + $y', '1 <<<+>>> $x * 2',
                '$x * 2 <<<->>> $y', "'a' <<<.>>> \$x", '$x->m(1) <<<lt>>> q(b)', "\$x # not &&\n <<<&&>>> \$y", 'wantarray <<<&&>>> $x';
    }
    expression '$x = -', '$x <<<**>>> 2', ' * $y';
    expression '$x = ', '(1 + $x) <<<*>>> ($y - 1)', '';
    expression '', 'g (1 + $x) <<<*>>> ($y - 1)', '';
    for my $after (' x3', ' CORE::if $x') {
        my $got = source_at('expression', "$START return \$x * \$y$after; }", length "$START return \$x ");
        ok !defined $got || $got eq '$x * $y', "nothing wrong in front of$after" or diag $got;
    }
    is condition_at("$START if (CORE::time) { 1 } }", length "$START "), 'CORE::time', 'a condition without a token';
    is condition_at("$START if (CORE::time # )\n) { 1 } }", length "$START "), undef, 'but not with a comment';
    expression 'sub x; if ($x) { 1 } ', 'x($y) <<<?>>> $z : 2', '';
    is condition_at("$START return \$x ? 1 : 2 CORE::if \$y; }", length "$START return \$x "), '$x', 'the condition does not depend on what follows';
    expression 'if ($x) { 1 } ', '.5 <<<+>>> $x', '';
    expression '', '$x = 1 <<<and>>> g $x, 1', ' or $y';
    expression '', '$x <<<||=>>> $y && 1', ' if $y';
    expression '', "first { \$_->m('A') } \$x->m <<<or>>> \$y", '';
    expression '', 'my $r = first { $_ } @l <<<or>>> g, 1', ' if $y';
    expression '', '$x = main::h { $_ } @l <<<or>>> $y', '';
    is condition_at("$START h { 1 } if (\$x) || \$y; }", length "$START h { 1 } "), '($x) || $y', 'if after such a block';
    expression '', 'first { 1 } or $x <<<or>>> $y', ' if $x';
    expression '', 'first { 1 } || $x <<<||>>> $y', '';
    expression '', "first { \$x } $_ <<<?>>> 1 : 2", '' for '=~ /abc/', '!~ /abc/', '>> 2', '.. $y', '== 1', '. "a$x"', 'eq "a"', '^ $y', '|| $y', '>= 2';
    expression '', 'first { 1 } @l or $x <<<or>>> $y', '';
    expression 'first { $_ } ', '$x <<<&&>>> $y', ' or 1';
    expression "\$x; $_ ", '$x <<<or>>> $y', '' for 'if ($x) { 1 }', 'if ($x) { 1 } else { 2 }', '{ 1 }', '{ { 1 } }', 'sub n { 1 }', 'BEGIN { 1 }', 'L: { 1 }', 'package Foo { 1 }', 'for (1) { 1 } continue { 2 }';
    expression 'g ', '$x <<<?>>> $y : $x || 1', ', 2';
    expression '$x = ', "\$x <<<&&>>> 'I'", " # it's a comment\n && \$y";
    expression '$x = ', '$x <<<&&>>> $y->{a}', "\n # one\n # and another\n || \$y";
    expression '$x = ', '$x <<<&&>>> "a$y"', " # \"\n || \$y";
};

subtest 'at the end of a file, where Perl adds a ";"' => sub {
    my $path = write_module('');
    open my $out, '>', $path or die $!;
    print $out "sub { 2 if \$_[0] }; 1 if \$path # comment";
    close $out;
    is B::SourceMap->record($path, sub { no strict; do $path }), [ hash { field text => 'if'; field condition => T(); etc }, hash { field text => 'if'; field condition => DNE(); etc } ];
};

done_testing;
