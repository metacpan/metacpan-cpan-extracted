use 5.012;
use strict;
use warnings;
use Test::More;
use FindBin qw($RealBin);
use File::Spec;
use File::Spec::Functions qw(catfile);
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
use lib $RealBin;
use TestFu;

sub write_file {
    my ($path, $content) = @_;
    open(my $fh, '>', $path) or die "Cannot write $path: $!";
    print {$fh} $content;
    close($fh) or die "Cannot close $path: $!";
    return $path;
}

my $dir = tempdir(CLEANUP => 1);

# ------------------------------------------------------------------ fu-uniq --

my $uniq_fa = write_file(
    catfile($dir, 'uniq.fa'),
    ">seq1;size=5;\nACGT\n>seq2;size=3;\nACGT\n>seq3;size=2;\nTTTT\n"
);

{
    my ($rc, $out, $err) = run_bin('fu-uniq', $uniq_fa);
    is($rc, 0, 'fu-uniq default run succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], '>seq1;size=8;', 'fu-uniq combines input size labels and keeps first name by default');
    is($lines[1], 'ACGT', 'fu-uniq prints the dereplicated sequence');
    is($lines[2], '>seq3;size=2;', 'fu-uniq labels the second cluster');
    is($lines[3], 'TTTT', 'fu-uniq prints the second sequence');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '--nokeepname', '-p', 'cl', '-s', '_', $uniq_fa);
    is($rc, 0, 'fu-uniq --nokeepname run succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], '>cl_1;size=8;', 'fu-uniq --nokeepname uses prefix and separator');
    is($lines[2], '>cl_2;size=2;', 'fu-uniq --nokeepname increments cluster counter');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '--size-as-comment', $uniq_fa);
    is($rc, 0, 'fu-uniq --size-as-comment run succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], ">seq1\tsize=8;", 'fu-uniq --size-as-comment writes tab-separated size');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '-m', '5', $uniq_fa);
    is($rc, 0, 'fu-uniq --min-size run succeeds');
    my @lines = split /\n/, $out;
    is(scalar(@lines), 2, 'fu-uniq --min-size keeps only clusters above threshold');
    is($lines[0], '>seq1;size=8;', 'fu-uniq --min-size keeps the abundant cluster');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '-w', '2', $uniq_fa);
    is($rc, 0, 'fu-uniq --line-width run succeeds');
    my @lines = split /\n/, $out;
    is_deeply([@lines[0..3]], ['>seq1;size=8;', 'AC', 'GT', '>seq3;size=2;'],
        'fu-uniq --line-width wraps output sequences');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '--citation');
    is($rc, 0, 'fu-uniq --citation succeeds');
    like($out, qr/SeqFu/, 'fu-uniq --citation prints citation');
    is($err, '', 'fu-uniq --citation writes no stderr');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '--help');
    is($rc, 0, 'fu-uniq --help succeeds');
    like($out, qr/Usage:/, 'fu-uniq --help writes usage to stdout');
    is($err, '', 'fu-uniq --help writes nothing to stderr');
}

{
    my ($rc, $out, $err) = run_bin('fu-uniq', '--debug', '--quiet', $uniq_fa);
    is($rc, 0, 'fu-uniq --debug --quiet succeeds');
    is($err, '', 'fu-uniq --quiet suppresses debug output');
}

# ----------------------------------------------------------------- fu-count --

my $c1 = write_file(catfile($dir, 'c1.fa'), ">a\nA\n");
my $c3 = write_file(catfile($dir, 'c3.fa'), ">a\nA\n>b\nA\n>c\nA\n");

{
    my ($rc, $out, $err) = run_bin('fu-count', '--version', $c1);
    is($rc, 0, 'fu-count --version succeeds');
    like($out, qr/^fu-count \S+/m, 'fu-count --version prints version');
    unlike($out, qr/\Q$c1\E/, 'fu-count --version does not process input files');
}

{
    my ($rc, $out, $err) = run_bin('fu-count');
    ok($rc != 0, 'fu-count without input files exits non-zero');
    like($err, qr/USAGE:/, 'fu-count without input files prints usage');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '--json', '--pretty', $c1);
    is($rc, 0, 'fu-count --json --pretty succeeds');
    my $data = eval { decode_json($out) };
    ok($data, 'fu-count --json --pretty prints valid JSON');
    my $key = File::Spec->rel2abs($c1);
    is($data->{$key}{count}, 1, 'fu-count pretty JSON includes count');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '--pretty', $c1);
    is($rc, 0, 'fu-count --pretty alone succeeds');
    my $data = eval { decode_json($out) };
    ok($data, 'fu-count --pretty alone prints valid JSON');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '-s', 'count', $c1, $c3);
    is($rc, 0, 'fu-count --sortby count succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], "$c3\t3", 'fu-count --sortby count defaults to descending');
    is($lines[1], "$c1\t1", 'fu-count --sortby count places smaller count second');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '-s', 'count', '-r', $c1, $c3);
    is($rc, 0, 'fu-count --sortby count --reverse succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], "$c1\t1", 'fu-count --reverse flips count sort to ascending');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '-s', 'order', $c3, $c1);
    is($rc, 0, 'fu-count --sortby order succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], "$c3\t3", 'fu-count --sortby order defaults to input order');
    is($lines[1], "$c1\t1", 'fu-count --sortby order preserves second input');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '-s', 'name', '-b', $c3, $c1);
    is($rc, 0, 'fu-count --sortby name succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], "c1.fa\t1", 'fu-count --sortby name defaults to ascending');
    is($lines[1], "c3.fa\t3", 'fu-count --sortby name orders names');
}

{
    my ($rc, $out, $err) = run_bin('fu-count', '--definitely-not-an-option');
    ok($rc != 0, 'fu-count rejects unknown options');
}

done_testing();
