use 5.012;
use strict;
use warnings;
use Test::More;
use FindBin qw($RealBin);
use File::Spec;
use File::Spec::Functions qw(catfile);
use File::Temp qw(tempdir);
use IPC::Open2 qw(open2);
use lib $RealBin;
use TestFu;

sub write_file {
    my ($path, $content) = @_;
    open(my $fh, '>', $path) or die "Cannot write $path: $!";
    print {$fh} $content;
    close($fh) or die "Cannot close $path: $!";
    return $path;
}

sub read_file {
    my ($path) = @_;
    open(my $fh, '<', $path) or die "Cannot read $path: $!";
    local $/;
    my $content = <$fh>;
    close($fh);
    return $content // '';
}

my $dir = tempdir(CLEANUP => 1);
my $f1 = write_file(
    catfile($dir, 'one.fa'),
    ">s1\n" . ('A' x 8) . "\n>s2\n" . ('C' x 2) . "\n"
);
my $f2 = write_file(
    catfile($dir, 'two.fa'),
    ">t1\n" . ('G' x 5) . "\n>t2\n" . ('T' x 4) . "\n"
);
my $big = write_file(
    catfile($dir, 'big.fa'),
    ">big\n" . ('A' x 1200) . "\n"
);
my $script = catfile($RealBin, '..', 'bin', 'n50');

# --version should exit without processing input files
{
    my ($rc, $out, $err) = run_bin('n50', '--version', $f1);
    is($rc, 0, 'n50 --version exits successfully');
    like($out, qr/FASTX N50/, 'n50 --version prints version information');
    unlike($out, qr/(?:^|\n)8(?:\n|$)/, 'n50 --version does not process input files');
}

# No arguments should be an error
{
    my ($rc, $out, $err) = run_bin('n50');
    ok($rc != 0, 'n50 without input files exits non-zero');
    like($err, qr/Usage: n50/, 'n50 without input files prints usage');
}

# Custom N metric can be used as a sort key
{
    my ($rc, $out, $err) = run_bin('n50', '-f', 'tsv', '-e', '80', '-o', 'N80', $f1, $f2);
    is($rc, 0, 'n50 -e 80 -o N80 runs successfully');
    like($out, qr/^#.*\tN80$/m, 'TSV header includes custom N80 column');

    my @rows = grep { !/^#/ } split /\n/, $out;
    is(scalar(@rows), 2, 'custom-N sort returns both files');
    my @row1 = split /\t/, ($rows[0] // '');
    my @row2 = split /\t/, ($rows[1] // '');
    is($row1[0], $f1, 'custom-N sort first row is the higher-N80 file');
    is($row1[-1], '8', 'custom N80 value for first file');
    is($row2[0], $f2, 'custom-N sort second row is the lower-N80 file');
    is($row2[-1], '4', 'custom N80 value for second file');
}

# Invalid sort keys still fail
{
    my ($rc, $out, $err) = run_bin('n50', '-o', 'NotAField', $f1);
    ok($rc != 0, 'n50 rejects an invalid sort key');
    like($err, qr/Invalid sort key/, 'invalid sort key error message is shown');
}

# -a overrides -b and prints the absolute original path
{
    my ($rc, $out, $err) = run_bin('n50', '-f', 'tsv', '-a', '-b', $f1);
    is($rc, 0, 'n50 -a -b runs successfully');
    my @rows = grep { !/^#/ } split /\n/, $out;
    my @fields = split /\t/, ($rows[0] // '');
    is($fields[0], File::Spec->rel2abs($f1),
        '-a takes precedence over -b and keeps the absolute input path');
}

# -n with multi-file TSV keeps rows separate and has no trailing tab
{
    my ($rc, $out, $err) = run_bin('n50', '-f', 'tsv', '-n', $f1, $f2);
    is($rc, 0, 'n50 -f tsv -n with multiple files runs successfully');
    my @lines = split /\n/, $out;
    is(scalar(@lines), 3, '-n multi-file TSV has a header and two separate rows');
    my @fields1 = split /\t/, ($lines[1] // '');
    my @fields2 = split /\t/, ($lines[2] // '');
    is(scalar(@fields1), 9, '-n first row has the expected field count');
    is(scalar(@fields2), 9, '-n second row has the expected field count');
    unlike($lines[1] // '', qr/\t$/, '-n first row has no trailing separator');
    unlike($lines[2] // '', qr/\t$/, '-n second row has no trailing separator');
    is($fields1[3], '8', '-n first row N50 is correct');
    is($fields2[3], '5', '-n second row N50 is correct');
}

# Multi-file default output with -q formats large values correctly
{
    my ($rc, $out, $err) = run_bin('n50', '-q', $big, $f1);
    is($rc, 0, 'n50 multi-file default output with -q runs successfully');
    my @lines = split /\n/, $out;
    is(scalar(@lines), 2, 'multi-file default output has one line per file');
    is($lines[0], "$big\t1,200", 'large N50 is formatted once with a comma');
    is($lines[1], "$f1\t8", 'small N50 is not altered');
}

# STDIN ('-') still works after a regular file argument
{
    my ($out_fh, $in_fh);
    my $pid = open2($out_fh, $in_fh, $^X, $script, '-f', 'tsv', $f1, '-');
    print {$in_fh} read_file($f2);
    close($in_fh);
    local $/;
    my $stdout = <$out_fh>;
    close($out_fh);
    waitpid($pid, 0);
    my $status = $? >> 8;

    is($status, 0, 'n50 reads a regular file and STDIN via -');
    my @rows = grep { !/^#/ } split /\n/, ($stdout // '');
    is(scalar(@rows), 2, 'n50 outputs regular file and STDIN rows');
    my @r1 = split /\t/, ($rows[0] // '');
    my @r2 = split /\t/, ($rows[1] // '');
    is($r1[0], $f1, 'first row is the regular file');
    is($r1[3], '8', 'regular file N50 is correct');
    is($r2[0], '-', 'second row is STDIN');
    is($r2[3], '5', 'STDIN N50 is read from standard input, not the previous file');
}

done_testing();
