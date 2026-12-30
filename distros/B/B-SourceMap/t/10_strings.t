=pod

Perl makes a single op of a string with variables, or of a chain of concatenations. These tell where it comes from.

=cut

use v5.38;
use Test2::V0;
use B ();

use lib 't/lib';
use Compiled qw(write_module);
use B::SourceMap;

# The first characters of each string that is made by a concatenation
sub strings_in ($code) {
    my $path  = write_module("no strict; $code");
    my @lines = split /^/m, "no strict; $code";
    return [
        map { substr $lines[ $_->{line} - 1 ], $_->{column}, 6 }
            sort { $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column} }
            map { $_->{string} // () } B::SourceMap->record($path, sub { require $path })->@*
    ];
}

is strings_in('sub { "a $x" }'), ['"a $x"'], 'a string';
is strings_in('sub { $y = "b $x"; f("c $x", "d $x") }'), [ '"b $x"', '"c $x"', '"d $x"' ], 'several ones';
is strings_in('sub { $y .= "e $x" . $x . "f $x" }'), [ '"e $x"', '"f $x"' ], 'between other operators';
is strings_in('sub { return qq{g$x} . qq  (h$x) }'), [ 'qq{g$x', 'qq  (h' ], 'qq';
is strings_in("sub { \$y = # a \"comment\"\n  \"i \$x\" }"), ['"i $x"'], 'after a comment';
is strings_in("sub { \"j\n \$x\n\" . \"k \$x\" }"), [ qq{"j\n}, '"k $x"' ], 'of several lines';
is strings_in(qq{sub { \$y = << "A" }\n1 \$x\nA\n}), ['<< "A"'], 'a here-document after a space';
is strings_in('sub { $y = 8 << "1 $x"; $y = 8 <<"2 $x" }'), [ '"1 $x"', '"2 $x"' ], 'after a shift, which looks like a here-document';
is strings_in("sub { f(qq#p\$x#,\n\"q\$x\") }"), [ 'qq#p$x', '"q$x")' ], 'a quote that looks like a comment';
is strings_in("sub { \$y = qq\n{r\$x} . qq # comment\n{s\$x} }"), [ "qq\n", 'qq # c' ], 'a line break after the qq';
is strings_in("sub { f(<<A, <<~\"B\") }\n1 \$x\nA\n  2 \$x\n  B\n"), [ '<<A, <', '<<~"B"' ], 'here-documents';
is strings_in('sub { qq{l$x@{[ $x . "m$x" ]}} }'), ['qq{l$x'], 'not the ones inside of another';
is warnings { strings_in(qq{\n#line 100000\nsub { "t \$x" }}) }, [], 'no warning for a line that does not exist';
is strings_in('sub { print $qq "u $x"; print {$::qq} "v $x" }'), [ '"u $x"', '"v $x"' ], 'after a file handle with the name of a quote';
is strings_in('sub { $y =~ s/a/"n $x"/e; $y =~ /o$x/ }'), [], 'not in a pattern or its replacement';
is strings_in('sub { $y . $x; "p" . $x; "$x" }'), [], 'no string with a concatenation';

# Perl takes each line for the one before then. That one also has a "+", but is too short for where the operand starts.
my $lost = qq{sub { "\$h{'q\n1'}\$x" };\n};
is warnings { strings_in($lost . ' ' x 40 . "sub { \$x\n+ \$x\n+ \$x };") }, [], 'no warning when perl has lost count of the lines';

# The addresses of all the ops with this name in the sub
sub addresses_of ($name, $sub) {
    my @found;
    my @left = (B::svref_2object($sub)->ROOT);
    while (my $op = shift @left) {
        push @found, $$op if $op->name eq $name;
        next if !($op->flags & B::OPf_KIDS);
        for (my $kid = $op->first; $$kid; $kid = $kid->sibling) {
            push @left, $kid
        }
    }
    return @found;
}

for my $code (
    '"a $x b $y"',
    'my $z = "a $x b"',
    '$y = "a $x b"',
    '$h{1} = "a $x b"',
    '$y .= "a $x b"',
    '$h{1} .= "a $x b"',
    'f("a $x b")',
    '$x . "-" . $y',
    'my $z = $x . "-" . $y',
    '$y = $x . "-" . $y',
    '$h{1} = $x . "-" . $y',
    '$y .= $x . $y',
    '$h{1} .= $x . $y',
    '$y .= $x',
    "\$y = <<END;\n\$x b\nEND\n",
) {
    our $sub;
    my $path = write_module("no strict; my (\$x, \$y, \%h); \$main::sub = sub { $code }");
    my ($outermost) = grep { $_->{op} eq 'concat' } B::SourceMap->record($path, sub { require $path })->@*;
    my %is_candidate = map { $_ => 1 } $outermost->{multiconcat}->@*;
    my @found        = addresses_of('multiconcat', $sub);
    is scalar(@found), 1, 'one op for ' . $code =~ s/\n/\\n/gr;
    ok $is_candidate{ $found[0] // '' }, 'its address is known';
}

done_testing;
