package Developer::Dashboard::CLI::OpenFileRg;

use strict;
use warnings;

our $VERSION = '6.50';

use Capture::Tiny qw(capture);
use Developer::Dashboard::Platform qw(command_in_path is_real_windows);
use Exporter 'import';
use File::Spec;

our @EXPORT_OK = qw(rg_matching_files rg_not_installed_message);

# rg_not_installed_message()
# The error reported when no rg binary exists on this machine. Unlike
# grep, rg has no native fallback (item 47, R549 ruling): the command
# dies with this message instead of searching with the wrong tool.
# Input: none.
# Output: the message string, ending with a newline.
sub rg_not_installed_message {
    return "ripgrep is not installed: d2 of rg needs the rg executable on PATH\n";
}

# rg_matching_files(%args)
# Runs rg with the caller's argument vector and extracts unique
# matching paths from its line-numbered output, mirroring
# grep_matching_files. The caller's arguments pass to rg untouched
# after two adapter flags, --with-filename and --line-number, which
# make rg output parseable even when searching one file (rg omits
# the file name for a single-file search otherwise) - the same role
# -H and -n play in the grep adapter (item 47, R553).
# Input: hash containing an array reference of rg arguments (excluding argv[0]).
# Output: ordered list of matching file path strings; no-match returns an empty list.
sub rg_matching_files {
    my (%args) = @_;
    my $argv = $args{args} || [];
    die 'rg args must be an array reference' if ref($argv) ne 'ARRAY';
    die "Usage: d2 of rg <rg-options> <pattern> <path...>\n" if !@$argv;
    die rg_not_installed_message() if !command_in_path('rg');

    my ( $stdout, $stderr, $exit_code ) = capture {
        my $status = system 'rg', '--with-filename', '--line-number', @$argv;
        return $status == -1 ? -1 : ( $status >> 8 );
    };

    die "Unable to execute rg: $!\n" if $exit_code < 0;
    if ( $exit_code > 1 ) {
        print STDERR $stderr if defined $stderr && $stderr ne '';
        die "rg failed with exit code $exit_code\n";
    }
    return if $exit_code == 1;

    # The parse contract for exit-0 output (R567): blank lines carry
    # nothing and are skipped; a line resolves by the numbered parse,
    # or by the binary-match shape - "<path>: binary file matches"
    # naming an existing file counts as a match for that file, since
    # rg reports a binary hit without a line number; any other
    # unresolvable line is skipped. Only a total failure is fatal:
    # non-blank output where not one line resolved still dies with
    # the Unable-to-identify message, so a genuinely foreign output
    # shape is never mistaken for no matches.
    my @files;
    my %seen;
    my $saw_content_line;
    my $first_unresolved;
    for my $line ( split /\n/, $stdout ) {
        next if $line =~ /\A\s*\z/;
        $saw_content_line = 1;
        my $file;
        while ( $line =~ /:(\d+):/g ) {
            my $candidate = substr( $line, 0, $-[0] );
            if ( -f $candidate ) {
                $file = $candidate;
                last;
            }
        }
        if ( !defined $file && $line =~ /\A(.*): binary file matches\z/ && -f $1 ) {
            $file = $1;
        }
        if ( !defined $file ) {
            $first_unresolved = $line if !defined $first_unresolved;
            next;
        }
        # rg joins the directory and file name with '/' even on
        # Windows, but the returned paths must use the native separator
        # so callers see the same form File::Spec builds.
        $file =~ s{/}{\\}g if is_real_windows();
        push @files, $file if !$seen{$file}++;
    }
    die "Unable to identify file in rg output: $first_unresolved\n"
      if !@files && $saw_content_line;

    return @files;
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::CLI::OpenFileRg - ripgrep adapter for d2 of

=head1 SYNOPSIS

  use Developer::Dashboard::CLI::OpenFileRg qw(rg_matching_files);
  my @files = rg_matching_files( args => [ 'needle', 'src' ] );

=head1 DESCRIPTION

Runs the C<rg> executable for the C<d2 of rg> mode and returns the
unique files containing matches, mirroring the C<d2 of grep> adapter.
Arguments remain an array rather than shell text, so patterns and
paths are passed literally to the child process. Two adapter flags,
C<--with-filename> and C<--line-number>, go ahead of the user's
arguments so the output is parseable for a single-file search too,
exactly as the grep adapter adds C<-H> and C<-n>; the user's own
arguments follow untouched.

Unlike grep, rg has no Perl-native fallback. When no rg binary exists
on the machine, the adapter dies with a clear message that ripgrep is
not installed, rather than searching with a different tool whose
semantics differ.

=head1 PURPOSE

This module adapts ripgrep results to the file chooser used by the
d2 open-file command, beside the grep adapter.

=head1 WHY IT EXISTS

Michael asked for C<d2 of rg> with the same shapes as C<d2 of grep>.
Keeping rg execution and result decoding in its own adapter, beside
OpenFileGrep, keeps the two tools' failure handling honest: grep's
Windows fallback exists because a missing grep is indistinguishable
from no match there, while rg's missing-binary case is ruled to be an
explicit error.

=head1 WHEN TO USE

Use this module when changing the C<d2 of rg> content-search
interface, rg process failure handling, or conversion of rg output
into file matches.

=head1 HOW TO USE

Call C<rg_matching_files> with the arguments following the C<rg>
token. It returns matching paths in first-seen order, returns an
empty list for rg's normal no-match status, and reports execution
errors or a missing rg binary explicitly.

=head1 WHAT USES IT

C<Developer::Dashboard::CLI::OpenFile> dispatches the public
C<d2 of rg> form to this module, then sends the returned paths to
the regular print or editor-selection flow.

=head1 EXAMPLES

  my @matches = rg_matching_files( args => [ 'needle', 'lib' ] );
  my @case_insensitive = rg_matching_files( args => [ '-i', 'needle', 'lib' ] );

=cut
