package Local::CoverageChecker;

# IMPORTANT: this checker has to tell four different failures apart, because
# responding to one of them as if it were another is what costs whole rounds.
# A coverage SHORTFALL is a fact about the code. An UNREADABLE report is a fact
# about the report. An INSTRUMENT FAILURE is a fact about the environment: the
# coverage database was written by one serializer and is being read by another,
# and re-running produces the identical error. Each gets its own exit status so
# a caller never has to parse prose to know which one it is.

use strict;
use warnings;

use Config;
use File::Spec;
use Getopt::Long qw(GetOptions);

use constant EXIT_CLEAN      => 0;
use constant EXIT_SHORTFALL  => 1;
use constant EXIT_UNREADABLE => 2;
use constant EXIT_INSTRUMENT => 3;
use constant EXIT_STALE       => 4;

# The parse errors Devel::Cover surfaces when the reader's serializer is not the
# one that wrote the database. Neither text names the real cause, which is why
# they are matched here and translated into a verdict that does.
my @INSTRUMENT_SIGNATURES = (
    qr/File is not a perl storable/i,
    qr/Bad Sereal header/i,
    qr/Storable binary image v\d+\.\d+ more recent than I am/i,
    qr/Can't load either JSON or Storable/i,
);


# Purpose: classify a Devel::Cover text report arriving on standard input.
# Input: the raw @ARGV list; --database names the coverage database to sniff
#        when an instrument failure has to be explained, and --report carries
#        the report text directly (the module form's in-process hand-off from
#        Local::CoverageGate, R573); without --report the report is read from
#        standard input, exactly as the script form reads it.
# Output: an exit code - 0 all four metrics at 100.0, 1 a genuine shortfall,
#         2 the report could not be read, 3 the instrument could not read its
#         own database.
sub main {
    my @argv = @_;

    my $database = 'cover_db';
    my $report_text;
    local @ARGV = @argv;
    GetOptions( 'database=s' => \$database, 'report=s' => \$report_text )
        or return _unreadable('unrecognized option; only --database and --report are accepted');
    return _unreadable( 'unexpected argument: ' . join ' ', @ARGV ) if @ARGV;

    my @lines = defined $report_text ? split( /(?<=\n)/, $report_text ) : <STDIN>;

    # Echo the report first and flush it, so the verdict written to standard
    # error cannot appear above the table it is a verdict about. Standard output
    # is block-buffered whenever this runs in a pipeline, which is always.
    local $| = 1;
    print @lines;

    my $signature = _instrument_signature( \@lines );
    return _instrument( $signature, $database ) if defined $signature;

    return _unreadable('no coverage report arrived on standard input; the report was never produced')
        if !grep { /\S/ } @lines;

    return _check_report( \@lines );
}

# Purpose: find the first input line that is a serializer parse error rather
#          than report content.
# Input: an array reference of report lines.
# Output: the offending line with trailing whitespace removed, or undef.
sub _instrument_signature {
    my ($lines) = @_;

    for my $line ( @{$lines} ) {
        for my $signature (@INSTRUMENT_SIGNATURES) {
            next if $line !~ $signature;
            my $trimmed = $line;
            $trimmed =~ s/\s+\z//;
            return $trimmed;
        }
    }

    return undef;
}

# Purpose: report a serializer mismatch as an instrument failure, naming the
#          format on disk, the format this reader would choose, and every
#          Devel::Cover::DB::IO this process can see.
# Input: the offending reader message and the coverage database directory.
# Output: EXIT_INSTRUMENT, after writing the verdict to standard error.
sub _instrument {
    my ( $message, $database ) = @_;

    my ( $written, $source ) = _database_format($database);
    my $read  = _reader_format();
    my @paths = _io_module_paths();

    print {*STDERR} <<"VERDICT";
coverage gate: INSTRUMENT FAILURE - the coverage database could not be read.
coverage gate: the reader said: $message
coverage gate: written as: $written ($source)
coverage gate: read as:    $read (the serializer this process resolves)
coverage gate: Devel/Cover/DB/IO.pm visible here: @{[ join '; ', @paths ]}
coverage gate: Devel::Cover::DB::IO chooses Sereal, then JSON, then Storable at
coverage gate: BEGIN from \@INC, and never records the choice beside the data, so
coverage gate: two commands of one chain that see different library paths cannot
coverage gate: read what the other just wrote.
coverage gate: this is an instrument failure, not a corrupt database - deleting
coverage gate: the database and running again produces the identical error. Run
coverage gate: the whole chain through script/coverage-gate, which gives every
coverage gate: command one environment.
VERDICT

    return EXIT_INSTRUMENT;
}

# Purpose: name the serialization format an on-disk coverage database was
#          written with, from its leading bytes rather than from assumption.
# Input: the coverage database directory.
# Output: the format name and a short phrase saying where it came from.
sub _database_format {
    my ($database) = @_;

    my $file = _database_sample($database);
    return ( 'unknown', "no readable database file under $database" ) if !defined $file;

    open my $handle, '<:raw', $file or return ( 'unknown', "$file could not be read: $!" );
    read $handle, my $magic, 16;
    close $handle or return ( 'unknown', "$file could not be closed: $!" );
    $magic = '' if !defined $magic;

    return ( 'Sereal',   "sniffed from $file" ) if $magic =~ /\A=(?:srl|\xF3rl)/;
    return ( 'Storable', "sniffed from $file" ) if $magic =~ /\A(?:pst0|perl-store)/;
    return ( 'JSON',     "sniffed from $file" ) if $magic =~ /\A\s*[\{\[]/;
    return ( 'unknown',  "unrecognised leading bytes in $file" );
}

# Purpose: pick one representative file out of a coverage database.
# Input: the coverage database directory.
# Output: the path of a readable regular file inside it, or undef.
sub _database_sample {
    my ($database) = @_;

    for my $candidate ( File::Spec->catfile( $database, 'digests' ), _database_members($database) ) {
        return $candidate if -f $candidate && -r _;
    }

    return undef;
}

# Purpose: list the ordinary files a Devel::Cover database keeps under its own
#          subdirectories, without letting a glob pattern build the paths.
# Input: the coverage database directory.
# Output: a list of candidate file paths, empty when nothing can be listed.
sub _database_members {
    my ($database) = @_;

    my @members;
    for my $subdirectory (qw(structure runs)) {
        my $directory = File::Spec->catdir( $database, $subdirectory );
        opendir my $handle, $directory or next;
        my @entries = sort grep { $_ ne '.' && $_ ne '..' && $_ !~ /\.lock\z/ } readdir $handle;
        closedir $handle or next;
        push @members, map { File::Spec->catfile( $directory, $_ ) } @entries;
    }

    return @members;
}

# Purpose: reproduce the format choice Devel::Cover::DB::IO makes at BEGIN, for
#          this process's @INC.
# Input: none.
# Output: the format name this reader would select.
sub _reader_format {
    return 'Sereal'   if eval { require Sereal::Decoder; require Sereal::Encoder; 1 };
    return 'JSON'     if eval { require JSON::MaybeXS;   1 };
    return 'Storable' if eval { require Storable;        1 };
    return 'none';
}

# Purpose: list every Devel::Cover::DB::IO this process could load, so a host
#          carrying more than one installation shows both.
# Input: none.
# Output: a list of descriptive strings, the first marked as the one in use.
sub _io_module_paths {
    my $relative = File::Spec->catfile(qw(Devel Cover DB IO.pm));

    my @search = @INC;
    push @search, split /\Q$Config{path_sep}\E/, $ENV{PERL5LIB} if defined $ENV{PERL5LIB};

    my ( %seen, @found );
    for my $directory (@search) {
        next if ref $directory;
        my $candidate = File::Spec->catfile( $directory, $relative );
        next if !-f $candidate;
        next if $seen{$candidate}++;
        push @found, $candidate;
    }

    return ("none found on \@INC (Devel/Cover/DB/IO.pm is not installed here)") if !@found;

    $found[0] .= ' [in use]';
    return @found;
}

# Purpose: enforce 100.0 on every required metric of a parsed report.
# Input: an array reference of report lines.
# Output: EXIT_CLEAN, EXIT_SHORTFALL, or EXIT_UNREADABLE.
sub _check_report {
    my ($lines) = @_;

    my ($warning) = grep {
        /^Devel::Cover: (?:Warning:|ignoring extra statement\b)/i
    } @{$lines};
    if (defined $warning) {
        $warning =~ s/\s+\z//;
        return _unreadable("report contains Devel::Cover warning: $warning");
    }

    my @headers = grep { /^File\b/ } @{$lines};
    my @totals  = grep { /^Total\b/ } @{$lines};
    return _unreadable('missing Total row')                if !@totals;
    return _unreadable('expected exactly one Total row')   if @totals != 1;
    return _unreadable('missing coverage header')          if !@headers;
    return _unreadable('expected exactly one coverage header') if @headers != 1;

    my @metrics = map {
        my $name = lc $_;
              $name eq 'stmt' ? 'statement'
            : $name eq 'bran' ? 'branch'
            : $name eq 'cond' ? 'condition'
            : $name eq 'sub'  ? 'subroutine'
            :                   $name;
    } split /\s+/, $headers[0];
    shift @metrics if @metrics && $metrics[0] eq 'file';
    my $has_aggregate = @metrics && $metrics[-1] eq 'total';
    pop @metrics if $has_aggregate;

    return _unreadable('duplicate or unknown metric columns')
        if @metrics != 4 || join( ',', @metrics ) ne 'statement,branch,condition,subroutine';

    my @fields = split /\s+/, $totals[0];
    shift @fields if @fields && $fields[0] eq 'Total';
    return _unreadable('expected statement, branch, condition, and subroutine totals')
        if @fields != @metrics + ( $has_aggregate ? 1 : 0 );
    return _unreadable('malformed numeric total')
        if grep { !/\A(?:0|[1-9]\d*)(?:\.\d+)?\z/ } @fields;
    pop @fields if $has_aggregate;

    my %totals;
    @totals{@metrics} = @fields;

    my @required = qw(statement branch condition subroutine);
    my @missing = grep { !exists $totals{$_} } @required;
    return _unreadable( 'missing metrics: ' . join ', ', @missing ) if @missing;

    my @failed;
    for my $metric (@required) {
        push @failed, "$metric $totals{$metric}" if $totals{$metric} != 100;
    }

    if (@failed) {
        print {*STDERR} 'coverage gate: below 100.0: ' . join( ', ', @failed ) . "\n";

        # DD-774: this is exactly when a reader most needs the honestly-excused
        # rows ruled out - hunting for the real gap among every file's detail
        # rows is what cost time isolating one during DD-824's coverage work.
        my $honored = _honored_annotation_lines($lines);
        if ( @{$honored} ) {
            print {*STDERR} "coverage gate: " . scalar( @{$honored} )
                . " line(s) already accounted for by an uncoverable annotation (not a defect):\n";
            print {*STDERR} "coverage gate:   $_\n" for @{$honored};
        }
        return EXIT_SHORTFALL;
    }

    my ( $stale, $examined ) = _stale_annotations($lines);

    if ( @{$stale} ) {
        print {*STDERR} "coverage gate: stale uncoverable annotation(s) - marked unreachable, but the suite "
            . "reached them, so a covered outcome is being excluded from a total that reads 100.0 because "
            . "of the exclusion:\n";
        print {*STDERR} "coverage gate:   $_\n" for @{$stale};
        return EXIT_STALE;
    }

    # An empty subject is not a clean result and must not print the same line as
    # a real one - a scan for a marker is exactly the check that passes because
    # it matched nothing. This is INFORMATIONAL rather than an error, so it goes
    # to standard output: a successful gate emits nothing on standard error, a
    # contract older than this scan and asserted by t/107.
    print "coverage gate: statement, branch, condition, and subroutine totals are 100.0"
        . (
        $examined
        ? "; $examined detail rows examined, no stale uncoverable annotations"
        : '; examined no annotation detail rows, so nothing was checked for stale uncoverable annotations'
        ) . "\n";

    # DD-774: even on a clean pass, an honestly-excused row still LOOKS like a
    # flagged line to anyone glancing at the raw table above. Naming it here
    # is purely informational - it changes nothing about the EXIT_CLEAN verdict.
    my $honored = _honored_annotation_lines($lines);
    if ( @{$honored} ) {
        print "coverage gate: " . scalar( @{$honored} )
            . " line(s) already accounted for by an uncoverable annotation (not a defect):\n";
        print "coverage gate:   $_\n" for @{$honored};
    }

    return EXIT_CLEAN;
}

# Purpose: find uncoverable annotations the suite actually exercised.
# Input: an array reference of report lines.
# Output: a list of "FILE line N" strings, one per stale annotation, and the
#         number of detail rows examined - the second is what distinguishes a
#         clean scan from one whose subject was empty.
#
# Devel::Cover checks its own annotations: when code marked uncoverable IS
# covered, the detail row carries *** in a column headed `err`. That marker is
# on standard output, inside the per-line sections, and coverage-gate already
# forwards the whole report here - so this reads a finding the instrument has
# already made rather than re-deriving it from raw counts.
#
# THE REPORT IS NOT ONE TABLE. Sections whose headers end in `code`, `branch`
# and `condition` each have their own column widths, so the offset of the code
# column is recomputed at every header. A reader that reuses one section's
# offsets silently skips the others, which is where branch and condition
# annotations live - measured at 3 entries found where the true count was far
# larger.
# Purpose: find HONESTLY-EXCUSED uncoverable annotations - the third leg of
#          the honest/stale/genuine-gap split, distinct from both.
# Input: an array reference of report lines (the same report _stale_annotations
#        reads).
# Output: a list of "FILE line N" strings, one per honestly-excused row.
#
# DD-774: an honored annotation's row and a genuine unannotated gap's row both
# print as a sub-100% line in the same detail table, and nothing in the raw
# output tells them apart. Empirically verified (a live experiment against
# real Devel::Cover 1.52 output, three branches - annotated, unannotated,
# fully covered):
#
#   4           - 50      1     -0   if ($x)   <- honest: annotated, excused
#   9     ***     50      1      0   if ($x)   <- genuine gap: no annotation
#
# The discriminator is a leading '-' on the row's own metric value (an excused
# position exists) WITH NO '***' (nothing stale about it - the excused side
# was never hit). A genuine gap carries neither: its low percentage is a plain
# number, and its own '***' is Devel::Cover's "this needs attention" mark
# firing for the opposite reason - no annotation exists to excuse it. This
# reuses _stale_annotations()'s row-parsing skeleton exactly, so both share the
# same section-layout handling this file's own header comment already covers.
sub _honored_annotation_lines {
    my ($lines) = @_;

    my ( @honored, $file, $code_column );

    for my $line ( @{$lines} ) {
        if ( $line =~ m{\A(\S*lib/\S+\.(?:pm|pl))\s*\z} ) {
            $file        = $1;
            $code_column = undef;
            next;
        }

        if ( $line =~ /\Aline\s+err\s+/ ) {
            my ($last) = $line =~ /(\S+)\s*\z/;
            $code_column = defined $last ? rindex( $line, $last ) : undef;
            next;
        }

        next if !defined $code_column;
        next if $line !~ /\A(\d+)[ \t]/;

        my $number  = $1;
        my $metrics = substr $line, 0, $code_column;
        next if index( $metrics, '***' ) >= 0;
        push @honored, sprintf( '%s line %d', ( defined $file ? $file : 'unknown file' ), $number )
            if $metrics =~ /-\d/;
    }

    return \@honored;
}

sub _stale_annotations {
    my ($lines) = @_;

    my ( @stale, $examined, $file, $code_column );
    $examined = 0;

    for my $line ( @{$lines} ) {
        # A bare path line names the file the next sections describe.
        if ( $line =~ m{\A(\S*lib/\S+\.(?:pm|pl))\s*\z} ) {
            $file        = $1;
            $code_column = undef;
            next;
        }

        # Every detail section announces its own layout.
        if ( $line =~ /\Aline\s+err\s+/ ) {
            my ($last) = $line =~ /(\S+)\s*\z/;
            $code_column = defined $last ? rindex( $line, $last ) : undef;
            next;
        }

        next if !defined $code_column;
        # A detail row is a line number followed by COLUMNS, so the separator
        # must be a space or tab - never \s, which also matches the newline and
        # so admits a line consisting solely of digits. Those occur: a Perl
        # source line that is just `1` appears in the report's code column, and
        # counting 8 of them inflated the examined total from 38,647 to 38,655.
        # The number this scan reports is what distinguishes a real clean run
        # from one whose subject was empty, so it has to be exact.
        next if $line !~ /\A(\d+)[ \t]/;

        my $number  = $1;
        my $metrics = substr $line, 0, $code_column;
        $examined++;
        push @stale, sprintf( '%s line %d', ( defined $file ? $file : 'unknown file' ), $number )
            if index( $metrics, '***' ) >= 0;
    }

    return ( \@stale, $examined );
}

# Purpose: report that the gate could not read what it was given, which must
#          never be confused with having nothing to report.
# Input: the reason, without a trailing newline.
# Output: EXIT_UNREADABLE, after writing the reason to standard error.
sub _unreadable {
    my ($reason) = @_;
    print {*STDERR} "coverage gate: $reason\n";
    return EXIT_UNREADABLE;
}

1;

__END__

=head1 NAME

Local::CoverageChecker - enforce 100.0 statement, branch, condition and
subroutine coverage for C<lib/>, and tell an instrument failure apart from a
coverage failure

=head1 WHAT IT IS

A fail-closed filter. It reads a C<Devel::Cover> text report on standard input,
echoes it so the operator still sees the table, and turns it into one of five
verdicts, each with its own exit status. Devel::Cover warning diagnostics make
the report unreadable for release purposes, even when its Total row says 100.0.

=head1 PURPOSE

It is the enforcing half of the repository coverage gate. The collecting half is
C<Local::CoverageGate>, which runs the whole chain and hands its report here.
This module is the test-only form of script/check-all-metric-coverage (R573);
its main() also accepts the report text directly from the gate module, and the
standard-input path below is kept for other callers.

=head1 WHY IT EXISTS

Three failures look alike at a glance and demand opposite responses:

=over 4

=item * A B<coverage shortfall> is a fact about the code. Write more tests.

=item * An B<unreadable report> is a fact about the report. Something upstream
did not produce what it claimed to produce, and the gate must never read that as
a clean result.

=item * A B<report warning> means the instrumentation could not confidently map
runtime counts to source. The Total row is not accepted as proof until the
warning is resolved.

=item * An B<instrument failure> is a fact about the environment.

=item * A B<stale annotation> is a fact about a claim: an C<# uncoverable>
comment asserts an outcome cannot be reached, and this one was. Devel::Cover
marks such a row with C<***> in its C<err> column, and that marker already
arrives here inside the report - it was simply read past until the Total row
was reached.
C<Devel::Cover::DB::IO> picks its on-disk serialization format at C<BEGIN> from
whatever C<@INC> makes visible - Sereal, then JSON, then Storable - and records
that choice nowhere. On a host carrying two C<Devel::Cover> installations whose
available serializers differ, a chain whose commands see different library paths
cannot read the database it has just written. It surfaces as C<File is not a
perl storable> or C<Bad Sereal header>, neither of which names the cause, and
both of which read as a corrupt database. The natural response - delete the
database and run again - fails identically, and each attempt spends another
host-exclusive multi-minute suite slot.

=back

This filter names the third case explicitly, sniffs the format actually on disk,
reports the format this reader would choose, and lists every
C<Devel::Cover::DB::IO> visible to the process, so the mismatch is on the page
rather than inferred.

=head1 WHEN TO USE

Whenever a C<Devel::Cover> report has to be judged: continuous integration,
release workflows, and any local verification run.

=head1 HOW TO USE

Prefer C<script/coverage-gate>, which collects the report and calls this filter
with the right database. Call it directly only when a report already exists.

Exit statuses are the interface:

=over 4

=item * B<0> - statement, branch, condition and subroutine are all 100.0.

=item * B<1> - a genuine shortfall; the failing metrics are named.

=item * B<2> - the report could not be read, never arrived, or contains a
C<Devel::Cover> warning diagnostic.

=item * B<4> - a B<stale uncoverable annotation>: the report marks a line as
uncoverable that the suite actually reached, so a covered outcome is being
excluded from a total that reads 100.0 because of the exclusion. The offending
file and line are named. This is deliberately not folded into B<1>, because a
shortfall is a fact about how much the tests cover and this is a fact about a
claim the tests were told not to check.

=item * B<3> - the instrument could not read its own database.

=back

=head1 WHAT USES IT

C<script/coverage-gate>, the C<test> and C<release-github> workflows, and
C<t/107-all-metric-coverage-gate.t>, which is its acceptance contract.

=head1 EXAMPLES

Example 1:

  perl script/coverage-gate

Run the whole gate; this filter is the last step of it.

Example 2:

  cover cover_db -report text -select_re '^lib/' \
    -coverage statement -coverage branch \
    -coverage condition -coverage subroutine 2>&1 \
    | perl script/check-all-metric-coverage

Judge a report that has already been collected. Merging standard error into the
pipe is what lets a serializer parse error be classified rather than lost.

Example 3:

  perl script/check-all-metric-coverage --database /tmp/scratch-db < report.txt

Judge a report collected against a coverage database somewhere other than
C<cover_db>, so an instrument failure can name that database's format.

=cut
