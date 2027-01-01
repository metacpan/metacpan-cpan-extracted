#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use FindBin qw($RealBin);
use lib "$RealBin/../lib";
use File::Temp qw(tempfile);

use Proch::Seqfu;
Proch::Seqfu->import();
use Proch::Seqfu qw($fu_linesize $fu_verbose);

# ------------------------------------------------------------------ helpers --

sub capture_stdout {
    my ($code) = @_;
    my ($fh, $fname) = tempfile(UNLINK => 1);
    open(my $old_stdout, '>&', \*STDOUT) or die "Cannot dup STDOUT: $!";
    open(STDOUT, '>&', $fh)              or die "Cannot redirect STDOUT: $!";
    eval { $code->() };
    my $err = $@;
    open(STDOUT, '>&', $old_stdout)      or die "Cannot restore STDOUT: $!";
    seek($fh, 0, 0);
    my $output = do { local $/; <$fh> };
    close $fh;
    die $err if $err;
    $output //= '';
    $output =~ s/\r//g;
    return $output;
}

sub capture_stderr {
    my ($code) = @_;
    my ($fh, $fname) = tempfile(UNLINK => 1);
    open(my $old_stderr, '>&', \*STDERR) or die "Cannot dup STDERR: $!";
    open(STDERR, '>&', $fh)              or die "Cannot redirect STDERR: $!";
    eval { $code->() };
    my $err = $@;
    open(STDERR, '>&', $old_stderr)      or die "Cannot restore STDERR: $!";
    seek($fh, 0, 0);
    my $output = do { local $/; <$fh> };
    close $fh;
    die $err if $err;
    $output //= '';
    $output =~ s/\r//g;
    return $output;
}

# ------------------------------------------------------------- comment_suffix -

is(comment_suffix(undef), '', 'comment_suffix: undef returns empty string');
is(comment_suffix(''), '', 'comment_suffix: empty string returns empty string');
is(comment_suffix('hello'), ' hello', 'comment_suffix: comment gets default space separator');
is(comment_suffix('hello', "\t"), "\thello", 'comment_suffix: custom separator is used');

# ----------------------------------------------------------------- verbose ---

{
    # verbose is silent when $fu_verbose == 0 (default)
    local $Proch::Seqfu::fu_verbose = 0;
    my $err = capture_stderr(sub { verbose("hello") });
    is($err, '', 'verbose: silent when fu_verbose is 0');
}

{
    # verbose writes to STDERR when $fu_verbose is true
    local $Proch::Seqfu::fu_verbose = 1;
    my $err = capture_stderr(sub { verbose("hello") });
    like($err, qr/hello/, 'verbose: message appears on STDERR when fu_verbose is 1');
    like($err, qr/^ - /,  'verbose: message is prefixed with " - "');
}

# --------------------------------------------------------------- split_string -

{
    local $Proch::Seqfu::fu_linesize = 0;

    is(Proch::Seqfu::split_string(undef), undef,
        'split_string: undef input returns undef');

    is(Proch::Seqfu::split_string('ACGT'), "ACGT\n",
        'split_string: linesize 0 returns sequence + newline');
}

{
    local $Proch::Seqfu::fu_linesize = 4;

    is(Proch::Seqfu::split_string('ACGTACGT'), "ACGT\nACGT\n",
        'split_string: linesize 4 wraps every 4 characters');

    is(Proch::Seqfu::split_string('ACGTA'), "ACGT\nA\n",
        'split_string: last fragment shorter than linesize gets its own line');
}

# ------------------------------------------------------------- fu_printfasta --

{
    local $Proch::Seqfu::fu_linesize = 0;

    my $out = capture_stdout(sub { fu_printfasta('seq1', undef, 'ACGT') });
    like($out, qr/^>seq1\n/,  'fu_printfasta: header line without comment');
    like($out, qr/ACGT\n$/,   'fu_printfasta: sequence on second line');

    $out = capture_stdout(sub { fu_printfasta('seq1', 'my comment', 'ACGT') });
    like($out, qr/^>seq1 my comment\n/, 'fu_printfasta: comment included in header');

    $out = capture_stdout(sub { fu_printfasta('seq1', '', 'ACGT') });
    like($out, qr/^>seq1\n/, 'fu_printfasta: empty comment does not add trailing space');

    # Errors
    eval { fu_printfasta(undef, undef, 'ACGT') };
    like($@, qr/Name parameter required/, 'fu_printfasta: dies when name is undef');

    eval { fu_printfasta('seq1', undef, undef) };
    like($@, qr/Sequence parameter required/, 'fu_printfasta: dies when seq is undef');

    eval { fu_printfasta('seq1', undef, 'MARKWASHERE') };
    like($@, qr/Invalid sequence/, 'fu_printfasta: dies on invalid sequence characters');
}

{
    local $Proch::Seqfu::fu_linesize = 4;

    my $out = capture_stdout(sub { fu_printfasta('s', undef, 'ACGTACGT') });
    my @lines = split /\n/, $out;
    is($lines[0], '>s',    'fu_printfasta: header with linesize set');
    is($lines[1], 'ACGT',  'fu_printfasta: first wrapped line');
    is($lines[2], 'ACGT',  'fu_printfasta: second wrapped line');
}

# ------------------------------------------------------------- fu_printfastq --

{
    local $Proch::Seqfu::fu_linesize = 0;
    my $seq  = 'ACGT';
    my $qual = 'IIII';

    my $out = capture_stdout(sub { fu_printfastq('r1', undef, $seq, $qual) });
    like($out, qr/^\@r1\n/,    'fu_printfastq: header line without comment');
    like($out, qr/ACGT\n/,     'fu_printfastq: sequence present');
    like($out, qr/\+\n/,       'fu_printfastq: separator line present');
    like($out, qr/IIII\n/,     'fu_printfastq: quality present');

    $out = capture_stdout(sub { fu_printfastq('r1', 'cmt', $seq, $qual) });
    like($out, qr/^\@r1 cmt\n/, 'fu_printfastq: comment in header');

    $out = capture_stdout(sub { fu_printfastq('r1', '', $seq, $qual) });
    like($out, qr/^\@r1\n/, 'fu_printfastq: empty comment does not add trailing space');

    # Errors
    eval { fu_printfastq(undef, undef, $seq, $qual) };
    like($@, qr/Name parameter required/, 'fu_printfastq: dies when name is undef');

    eval { fu_printfastq('r1', undef, undef, $qual) };
    like($@, qr/Sequence parameter required/, 'fu_printfastq: dies when seq is undef');

    eval { fu_printfastq('r1', undef, $seq, undef) };
    like($@, qr/Quality string required/, 'fu_printfastq: dies when qual is undef');

    eval { fu_printfastq('r1', undef, 'MARKWASHERE', 'IIIIIIIIIII') };
    like($@, qr/Invalid sequence/, 'fu_printfastq: dies on invalid sequence characters');

    eval { fu_printfastq('r1', undef, $seq, 'II') };
    like($@, qr/length mismatch/, 'fu_printfastq: dies when seq and qual lengths differ');
}

done_testing();
