use 5.012;
use strict;
use warnings;
use Test::More;
use FindBin qw($RealBin);
use File::Spec::Functions qw(catfile);
use File::Temp qw(tempdir);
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

# ------------------------------------------------------------------- fu-cat --

{
    my $fa = write_file(
        catfile($dir, 'cat_plain.fa'),
        ">a\nACGT\n>b hello\nTTTT\n"
    );
    my ($rc, $out, $err) = run_bin('fu-cat', $fa);
    is($rc, 0, 'fu-cat basic run succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], '>a', 'fu-cat does not add trailing space to header without comment');
    is($lines[2], '>b hello', 'fu-cat preserves non-empty comment');
    is($err, '', 'fu-cat produces no stderr on success');
}

{
    my $fa = write_file(
        catfile($dir, 'cat_filter.fa'),
        ">a\nAC\n>a\nACGTAC\n"
    );
    my ($rc, $out, $err) = run_bin('fu-cat', '-l', '5', $fa);
    is($rc, 0, 'fu-cat --minlen succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], '>a', 'fu-cat does not consume duplicate suffix for filtered sequence');
    is($lines[1], 'ACGTAC', 'fu-cat keeps only the sequence passing minlen');
}

{
    my $fa = write_file(
        catfile($dir, 'cat_dups.fa'),
        ">a\nACGT\n>a\nTTTT\n>a\nGGGG\n"
    );
    my ($rc, $out, $err) = run_bin('fu-cat', $fa);
    is($rc, 0, 'fu-cat duplicate handling succeeds');
    my @headers = grep { /^>/ } split /\n/, $out;
    is_deeply(\@headers, ['>a', '>a.1', '>a.2'],
        'fu-cat numbers duplicate sequence names progressively');
}

{
    my $fa = write_file(catfile($dir, 'cat_noqual.fa'), ">a\nACGT\n");
    my ($rc, $out, $err) = run_bin('fu-cat', '-q', $fa);
    is($rc, 0, 'fu-cat --fastq on FASTA succeeds instead of dying');
    is($out, '', 'fu-cat --fastq skips sequences without quality');
}

{
    my $fa = write_file(catfile($dir, 'cat_mix.fa'), ">a\nACGT\n");
    my $fq = write_file(catfile($dir, 'cat_mix.fq'), "\@r1\nTTTT\n+\nIIII\n");
    my ($rc, $out, $err) = run_bin('fu-cat', '-q', $fa, $fq);
    is($rc, 0, 'fu-cat --fastq with mixed FASTA/FASTQ succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], "\@r1", 'fu-cat --fastq prints only FASTQ-quality sequences');
    is($lines[1], 'TTTT', 'fu-cat --fastq keeps the FASTQ sequence');
    is($lines[2], '+', 'fu-cat --fastq writes FASTQ separator');
    is($lines[3], 'IIII', 'fu-cat --fastq keeps the FASTQ quality');
}

{
    my $fq = write_file(catfile($dir, 'cat_upper.fq'), "\@r1\nacgt\n+\nIIII\n");
    my ($rc, $out, $err) = run_bin('fu-cat', '-u', $fq);
    is($rc, 0, 'fu-cat --uppercase on FASTQ succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], "\@r1", 'fu-cat keeps FASTQ header');
    is($lines[1], 'ACGT', 'fu-cat --uppercase also uppercases FASTQ sequences');
    is($lines[3], 'IIII', 'fu-cat --uppercase leaves FASTQ quality unchanged');
}

# ------------------------------------------------------------------ fu-sort --

{
    my $fa = write_file(
        catfile($dir, 'sort_comments.fa'),
        ">x hello\nACGT\n>y\nAACG\n"
    );

    my ($rc, $out, $err) = run_bin('fu-sort', '--sc', $fa);
    is($rc, 0, 'fu-sort --strip-comments succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], '>x', 'fu-sort --strip-comments removes existing comment');
    ok(!grep(/hello/, $out), 'fu-sort --strip-comments leaves no comment text');

    ($rc, $out, $err) = run_bin('fu-sort', '--al', $fa);
    is($rc, 0, 'fu-sort --add-length succeeds');
    @lines = split /\n/, $out;
    is($lines[0], '>x hello;length=4', 'fu-sort --add-length appends to existing comment');
    is($lines[2], '>y length=4', 'fu-sort --add-length adds comment when absent');
}

{
    my $fa = write_file(catfile($dir, 'sort_rc.fa'), ">x\nAACG\n");
    my ($rc, $out, $err) = run_bin('fu-sort', '--rc', $fa);
    is($rc, 0, 'fu-sort --rc succeeds');
    my @lines = split /\n/, $out;
    is($lines[0], '>x', 'fu-sort --rc preserves header');
    is($lines[1], 'CGTT', 'fu-sort --rc outputs reverse complement, not reverse only');
}

{
    my $fq = write_file(catfile($dir, 'sort_rc.fq'), "\@r1\nAACG\n+\nABCD\n");
    my ($rc, $out, $err) = run_bin('fu-sort', '--rc', $fq);
    is($rc, 0, 'fu-sort --rc on FASTQ succeeds');
    my @lines = split /\n/, $out;
    is($lines[1], 'CGTT', 'fu-sort --rc reverse-complements FASTQ sequence');
    is($lines[3], 'DCBA', 'fu-sort --rc reverses FASTQ quality');
}

{
    my ($rc, $out, $err) = run_bin('fu-sort', '--citation');
    is($rc, 0, 'fu-sort --citation succeeds');
    like($out, qr/SeqFu/, 'fu-sort --citation prints citation text');
    is($err, '', 'fu-sort --citation writes no stderr');
}

{
    my ($rc, $out, $err) = run_bin('fu-sort', '--help');
    is($rc, 0, 'fu-sort --help succeeds');
    like($out, qr/Sort sequences by size/, 'fu-sort --help writes header to stdout');
    like($out, qr/--asc/, 'fu-sort --help writes options to stdout');
    is($err, '', 'fu-sort --help writes nothing to stderr');
}

{
    my $fa = write_file(catfile($dir, 'sort_quiet.fa'), ">x\nACGT\n");
    my ($rc, $out, $err) = run_bin('fu-sort', '--debug', '--quiet', $fa);
    is($rc, 0, 'fu-sort --debug --quiet succeeds');
    is($err, '', 'fu-sort --quiet suppresses debug output');
}

done_testing();
