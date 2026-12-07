#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();

# The engine has no floating point number in it: the same bytes on every
# machine rest on that. Every source and header is read for the two words.

my @files = sort(glob('src/*.c'), glob('include/vidfrm/*.h'), glob('include/*.h'));
plan skip_all => 'run from the dist\'s own directory' unless @files > 20;

sub found {
    my ($path) = @_;
    open my $in, '<', $path or die "cannot read $path: $!";
    my $text = do { local $/; <$in> };
    close $in;
    # What a comment or a string says is not code.
    $text =~ s{/\*.*?\*/}{}gs;
    $text =~ s{"(?:[^"\\\n]|\\.)*"}{""}g;
    my @lines;
    my $n = 0;
    for my $line (split /\n/, $text) {
        $n++;
        push @lines, $n if $line =~ /\b(?:float|double|long\s+double|_Float\d+|fenv|math\.h)\b/;
    }
    return @lines;
}

my %where = map { my @l = found($_); @l ? ($_ => \@l) : () } @files;
is_deeply(\%where, {}, 'not one of the ' . scalar(@files) . ' sources and headers of the engine has a float or a double in it')
    or diag(join "\n", map { "$_: line @{ $where{$_} }" } sort keys %where);

# And the reading finds one where there is one.
{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $path = "$dir/has.c";
    open my $out, '>', $path or die;
    print {$out} "/* a float in a comment is nothing */\nstatic const char *s = \"double\";\nint f(void)\n{\n    double x = 0.5;\n    return (int)x;\n}\n";
    close $out;
    is_deeply([ found($path) ], [5], 'a file made to hold one is found to, on the line that has it, and not in its comment or its string');
}

done_testing;
