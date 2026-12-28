use v5.38;
use Test2::V0;
use Test2::Mutation;

# The mutant is at the first place where the text is
sub diff_of ($source, $text, $replacement, @range) {
    my @lines = split /^/, $source;
    my ($line) = grep { $lines[ $_ - 1 ] =~ /\Q$text\E/ } 1 .. @lines;
    my $mutant = {
        path        => 'lib/My.pm',
        status      => 'survived',
        line        => $line,
        column      => index($lines[ $line - 1 ], $text),
        text        => $text,
        replacement => $replacement,
        (@range ? (range => [ grep { /[0-9]/ } @range ]) : ()),
    };
    return Test2::Mutation->format_mutant($mutant, \@lines) =~ s/\A.*\n//r;
}

is diff_of("one;\n\t\$x == 1;\ntwo;\n", '==', '!='), "-   \t\$x == 1;\n+   \t\$x != 1;\n", 'an operator';
is diff_of("return if \$x;\r\n", 'if', 'unless'), "-   return if \$x;\n+   return unless \$x;\n", 'a keyword, with the ends of the lines that Windows has';

is diff_of('$x && $y && $z', '&&', '||', 1, 0, 1, 8), "-   \$x && \$y && \$z\n+   (\$x || \$y) && \$z\n", 'parentheses around the operator';
is diff_of('$x // $y||$z', '||', '&&', 1, 0, 1, 8), "-   \$x // \$y||\$z\n+   (\$x // \$y)&&\$z\n", 'parentheses in front of it';
is diff_of('f($x ** 2, 1)', '**', '*', 1, 2, 1, 9), "-   f(\$x ** 2, 1)\n+   f(\$x * 2, 1)\n", 'a power that needs none';
is diff_of('f(-$x ** 2)', '**', '*', 1, 3, 1, 10), "-   f(-\$x ** 2)\n+   f(-(\$x * 2))\n", 'and one that does';
for my $front ('print', 'main::f', 'not', "print # it\n ") {
    my $line = () = $front =~ /\n/g;
    like diff_of("$front \$x && \$y && \$z", '&&', '||', 1 + $line, length($front =~ s/.*\n//r) + 1, 1 + $line, length($front =~ s/.*\n//r) + 9), qr/ \+\(\$x \|\| \$y\) && \$z/, "+( after $front" =~ s/\n/\\n/r;
}
for my $front ('return', '$x eq', 'print $out', 'f(1),', '$x and') {
    like diff_of("$front \$x && \$y && \$z", '&&', '||', 1, length($front) + 1, 1, length($front) + 9), qr/ \(\$x \|\| \$y\) && \$z/, "( after $front";
}
is diff_of('$x+-1', '+', '-'), "-   \$x+-1\n+   \$x- -1\n", 'two signs';
is diff_of('f($x) ? 1 : 0', '?', 'not ?', 1, 0, 1, 5), "-   f(\$x) ? 1 : 0\n+   !(f(\$x)) ? 1 : 0\n", '? :';
is diff_of('1 while $x or $y;', 'while', 'never while', 1, 8, 1, 16), "-   1 while \$x or \$y;\n+   1 while (\$x or \$y) and 0;\n", 'while';
is diff_of('while (<$in>) { 1 }', 'while', 'never while', 1, 7, 1, 12), "-   while (<\$in>) { 1 }\n+   while (defined(\$_ = <\$in>) and 0) { 1 }\n", 'what Perl adds to a while';
for my $condition ('<STDIN>', 'readline($in)', 'readline $in', 'each %$h', 'glob("*.c")', 'readdir(f(1))', 'glob "*"') {
    like diff_of("while ($condition) { 1 }", 'while', 'never while', 1, 7, 1, 7 + length $condition), qr/while \(defined\(\$_ = \Q$condition\E\) and 0\)/, "also to $condition";
}
for my $condition ('readline($in) ne ""', 'readline($a) || (1)', '<$in> && 1', 'each %{$h}', 'readline $h->{in}', '(<$in>)') {
    unlike diff_of("while ($condition) { 1 }", 'while', 'never while', 1, 7, 1, 7 + length $condition), qr/^\+/m, "nobody knows for $condition";
}
for my $condition ('$x = <$in>', 'my $x = <$in>', '$h->{x} = readline($in)', '($x = readdir $in)') {
    like diff_of("while ($condition) { 1 }", 'while', 'never while', 1, 7, 1, 7 + length $condition), qr/while \(defined\(\Q$condition\E\) and 0\)/, "defined for $condition";
}
for my $condition ('$x = $y', 'my ($x) = <$in>', '$x = f(<$in>)', 'readlines($in)', 'f(<$in>)', 'globally') {
    like diff_of("while ($condition) { 1 }", 'while', 'never while', 1, 7, 1, 7 + length $condition), qr/while \(\(\Q$condition\E\) and 0\)/, "not to $condition";
}
like diff_of("while (readline(\n  \$in)) { 1 }", 'while', 'never while', 1, 7, 2, 6), qr/^\+   while \(defined\(\$_ = readline\(\n-     \$in\)\) \{ 1 \}\n\+     \$in\)\) and 0\)/m, 'on two lines';
is diff_of('until ($x) { 1 }', 'until', 'never until', 1, 7, 1, 9), "-   until (\$x) { 1 }\n+   until ((\$x) or 1) { 1 }\n", 'until';
is diff_of(<<'PERL', 'while', 'never while', 2, 4, 4, 9), <<'DIFF', 'a condition of several lines';
while (
    $x
    && # and
    f($y)
) { 1 }
PERL
-       $x
+       ($x
        && # and
-       f($y)
+       f($y)) and 0
DIFF

is diff_of("\t\$x ? 1 : 0", '?', 'not ?'), "    \t\$x ? 1 : 0\n    \t   ^\n", 'only its place, when nobody knows where the condition is';

is diff_of('$x && $y && $z', '&&', '||', '-'), "    \$x && \$y && \$z\n       ^^\n", 'or where the parentheses go';

# Perl would take "length <" for the start of length <$in>
for my $case (
    [ 'length > 3', '(length) <= 3' ],
    [ 'if (length > 3) { }', 'if ((length) <= 3) { }' ],
    [ 'return shift > 3', 'return (shift) <= 3' ],
    [ 'print length > 3', 'print +(length) <= 3' ],
    [ 'grep { -s > 3 } @files', 'grep { (-s) <= 3 } @files' ],
    [ 'f(My::size > 3)', 'f((My::size) <= 3)' ],
    map({ [ $_, s/>/<=/r ] } '$length > 3', '$x->length > 3', '$x->{length} > 3', 'length($x) > 3', 'length $x > 3', '@$x > 3', '$#list > 3', 'time > 3', 'LIMIT > 3', '$My::x > 3', '&f > 3'),
) {
    my ($source, $expected) = @$case;
    is diff_of($source, '>', '<='), "-   $source\n+   $expected\n", $source;
}
for my $source ('$x =~ s{a}{b}g > 3', '$x =~ s/a/b/g > 3', '$x -e > 3', "length\n    > 3") {
    unlike diff_of($source, '>', '<='), qr/^\+/m, "nobody knows for $source" =~ s/\n/\\n/r;
}

is diff_of("\"\xc3\xa9\xe6\x97\xa5\t\"; \$x ? 1 : 0", '?', 'not ?') =~ s/.*\n//r, "        \t      ^\n", 'the place after characters of several bytes';
like(Test2::Mutation->format_mutant({ path => 'lib/My.pm', status => 'survived', line => 1, column => 3, text => '==', replacement => '!=' }, ['$x == 1']), qr/\Alib\/My\.pm:1:4: survived\n/, 'the first column is 1');

subtest 'the summary' => sub {
    my $score = sub ($killed, $timeout, $survived) {
        my @statuses = (('killed') x $killed, ('timeout') x $timeout, ('survived') x $survived);
        return Test2::Mutation->format_summary([ map { { status => $_ } } @statuses ]) =~ s/.*score: //sr;
    };
    is $score->(1, 1, 1), "67%\n", 'rounded';
    is $score->(475, 0, 2), "99%\n", 'not 100% when some have survived';
    is $score->(3, 1, 0), "100%\n", 'only without any';
};

done_testing;
