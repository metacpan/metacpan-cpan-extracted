use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;

# The declaration of a :GPU sub is read from the source file, so every form
# Perl accepts between "sub NAME" and the block must be accepted here: the
# subs below are compiled with this file.

my @warnings;

BEGIN {
    $SIG{__WARN__} = sub { push @warnings, @_ }
}

use PerCUDA { engine => 'perl' };

sub comment_after_signature : GPU ($in, $out)    # trailing comment
{
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 2;
}

sub comments_between_parts    # after the name
    : GPU    # after the attribute
    ($in, $out)    # after the signature
{
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 3;
}

sub comment_inside_attribute : GPU(float,    # the input
    float,                                   # the output
    { precision => 'double' }                # options
    ) ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 4;
}

sub comment_in_signature : GPU (
    $in,     # the input (
    $out     # the output )
    )
{
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 5;
}

sub space_separated_attribute : GPU lvalue ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 6;
}

sub space_separated_before : lvalue GPU ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 7;
}

sub colons_and_arguments : GPU(float, float) : lvalue ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 8;
}

sub name_on_its_own_line
    : GPU ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 9;
}

subtest 'comments and attributes' => sub {
    is name_on_its_own_line([ 1, 2 ], []), [ 9, 18 ], 'the name on the line after sub';
    my %expected = (
        comment_after_signature   => 2,
        comments_between_parts    => 3,
        comment_inside_attribute  => 4,
        comment_in_signature      => 5,
        space_separated_attribute => 6,
        space_separated_before    => 7,
        colons_and_arguments      => 8,
    );
    for my $name (sort keys %expected) {
        no strict 'refs';
        is * {$name}{CODE}->([ 1, 2 ], []), [ $expected{$name}, 2 * $expected{$name} ], $name;
    }
};

package Other {
    use PerCUDA { engine => 'perl' };
}

sub Other::qualified : GPU ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] + 10;
}

sub Other::qualified_comment : GPU    # comment
    ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] + 20;
}

subtest 'package-qualified name' => sub {
    is Other::qualified([ 1, 2 ], []),         [ 11, 12 ], 'installed in the package of the name';
    is Other::qualified_comment([ 1, 2 ], []), [ 21, 22 ], 'with comments';
    ok !defined &main::qualified, 'and not in the current package';
};

sub with_prototype : GPU : prototype($$) ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 2;
}

sub prototype_first : prototype($$) : GPU(float, float) ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] * 3;
}

subtest 'prototype' => sub {
    is prototype(\&with_prototype),                 '$$',     'kept after :GPU';
    is prototype(\&prototype_first),                '$$',     'kept before :GPU';
    is with_prototype([ 1, 2 ], []),                [ 2, 4 ], 'runs';
    is prototype_first([ 1, 2 ], []),               [ 3, 6 ], 'runs (with types)';
    is [ grep { /Prototype mismatch/ } @warnings ], [],       'no Prototype mismatch warning';
};

sub bareword_types : GPU({ argument => [ n => int, out => float ], size => [ 'n' ] }) ($n, $out) {
    my $i = thread_index();
    $out->[$i] = $n;
}

sub bareword_types_in_list : GPU(int, float, { size => [ n, 3 ] }) ($n, $out) {
    my ($i, $j) = thread_index();
    $out->[$i][$j] = $n;
}

sub bareword_double : GPU({ precision => double, returns => out, argument => [ out => double ] }) ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i] / 3;
}

sub int_function : GPU({ size => [ int(7 / 2) ], argument => [ out => int ] }) ($out) {
    my $i = thread_index();
    $out->[$i] = $i;
}

subtest 'type names as barewords' => sub {
    is int_function([]), [ 0, 1, 2 ], 'int(...) still calls Perl\'s int in an option';
    is [ PerCUDA::runner(\&bareword_types)->arguments ],         [ n => 'int', out => 'float' ], 'int and float';
    is [ PerCUDA::runner(\&bareword_types_in_list)->arguments ], [ n => 'int', out => 'float' ], 'in the list';
    is bareword_types(2, []),                                    [ 2, 2 ],                       'run';
    is bareword_double([1], [])->[0],                            1 / 3, 'double, as precision and as a type';
    is [ PerCUDA::Kernel::parse_attribute('{ argument => [ a => int, b => double ] }') ],
        [ [], { argument => [ a => 'int', b => 'double' ] } ], 'parse_attribute';
    ok !$PerCUDA::Kernel::{int}, 'int() is not redefined anywhere';
};

subtest 'extract_sub' => sub {
    my $src = <<'SRC';
sub k   # one
    : GPU(f)   # two
    lvalue     # three
    ($a, $b)   # four
    # five
{
    $b->[0] = $a->[0];
}
SRC
    my ($names, $body) = PerCUDA::Kernel::extract_sub($src, 'k', 6);
    is $names, [qw(a b)], 'parameters';
    like $body, qr/\A\n{5}\s*\$b->\[0\] = \$a->\[0\];\s*\z/, 'body at its own line';

    ($names) = PerCUDA::Kernel::extract_sub("sub Foo::Bar::k (\$x) { 1 }\n", 'k', 1);
    is $names, ['x'], 'qualified name';
    ($names) = PerCUDA::Kernel::extract_sub("sub ::k (\$x) { 1 }\n", 'k', 1);
    is $names, ['x'], 'name in main';
    like dies { PerCUDA::Kernel::extract_sub("sub xk (\$x) { 1 }\n", 'k', 1) }, qr/cannot find sub k/,
        'a longer name is another sub';
    ($names) = PerCUDA::Kernel::extract_sub("my \$f = sub\n(\$x, \$y)\n{ 1 }\n", undef, 2);
    is $names, [qw(x y)], 'anonymous sub with its signature on the next line';

    ($names) = PerCUDA::Kernel::extract_sub("sub\nk\n(\$x, \$y) { 1 }\n", 'k', 3);
    is $names, [qw(x y)], 'name on the line after sub';

    like dies { PerCUDA::Kernel::extract_sub("sub k :GPU ; { 1 }\n", 'k', 1) }, qr/cannot parse the declaration/,
        'garbage is still refused';
};

subtest 'parse_attribute with comments' => sub {
    is [ PerCUDA::Kernel::parse_attribute("float, # a\n int # b\n") ], [ [ 'f', 'i' ], {} ], 'between types';
    is [ PerCUDA::Kernel::parse_attribute("# only a comment") ], [ [], {} ], 'only a comment';
    is [ PerCUDA::Kernel::parse_attribute("float, # a\n { check => 1 } # b\n") ],
        [ ['f'], { check => 1 } ], 'before and after the options';
};

subtest 'a lexical sub is refused' => sub {
    my $declaration = <<'PERL';
package LexicalKernels;
use v5.40;
use PerCUDA { engine => 'perl' };
my sub lexical_kernel : GPU ($in, $out) {
    my $i = thread_index();
    $out->[$i] = $in->[$i];
}
1;
PERL
    my $error;
    {
        local $@;
        eval "#line 1 \"declaration.pl\"\n$declaration" or $error = $@;
    }
    like $error, qr/:GPU needs a package sub, but 'lexical_kernel' is a lexical sub .* at declaration\.pl line [4-7]/,
        'croaks at the declaration';
    ok !defined &LexicalKernels::lexical_kernel, 'and installs nothing in the package';
};

done_testing;
