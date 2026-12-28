=pod

Each example prints one of the paragraphs of the documentation, and nothing else.

=cut

use v5.38;
use Test2::V0;

use B::SourceMap;

sub read_file ($path) { open my $in, '<', $path or die "$path: $!"; local $/; return <$in> }

my $pod = read_file($INC{'B/SourceMap.pm'}) =~ s/^    //gmr;

for my $name (qw(operators mutants with-b)) {
    open my $out, '-|', $^X, (map { "-I$_" } @INC), "eg/$name.pl" or die $!;
    my $output = join '', <$out>;
    ok close $out, "$name ends well";
    like $pod, qr/\n\n\Q$output\E\n/, "what $name prints";
}

my $source = read_file('eg/lib/Price.pm') =~ s/\n1;\n\z//r;
like $pod, qr/\n\n\Q$source\E\n/, 'the source of Price.pm';
my ($program) = read_file('eg/operators.pl') =~ /(\nmy \$operators.*)\z/s;
like $pod, qr/\Q$program\E\n/, 'and the program';

done_testing;
