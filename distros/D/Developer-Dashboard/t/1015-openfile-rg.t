use strict;
use warnings;

use FindBin;
use File::Spec;

# Load the fresh checkout lib first, ahead of the node's blib build, so
# this process runs the tip's Perl modules exactly like the CLI
# subprocesses already do (prove's -I only names the blib). Same
# pattern as t/05.
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Spec::Functions qw(catdir catfile);
use File::Temp qw(tempdir);
use Test::More;

use Developer::Dashboard::CLI::OpenFile qw(build_path_registry run_open_file_command);

# _spew($path, $content)
# Writes one fixture file.
sub _spew {
    my ( $path, $content ) = @_;
    open my $fh, '>:raw', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh or die "close $path: $!";
    return $path;
}

# _install_fake_rg()
# Puts a deterministic fake ripgrep first on PATH and returns the bin
# directory. The fake understands the two shapes this pin exercises:
# "rg --help" prints a marker and exits 0; "rg PATTERN DIR" walks DIR
# and prints "path:line:content" for literal matches in sorted path
# order, exiting 0 when anything matched and 1 when nothing did -
# the observable contract of the real tool, with no dependency on a
# ripgrep binary being installed on the test box.
sub _install_fake_rg {
    my $bin = tempdir( CLEANUP => 1 );
    my $script = catfile( $bin, 'rg.pl' );
    _spew( $script, <<'FAKE' );
use strict;
use warnings;
use File::Find;
if ( grep { $_ eq '--help' } @ARGV ) {
    print "FAKE RG HELP\n";
    exit 0;
}
my ( $pattern, $target ) = @ARGV[ $#ARGV - 1, $#ARGV ];
exit 1 if !defined $pattern || !defined $target;
if ( defined $ENV{FAKE_RG_EMIT} ) {
    # R567 emit modes: canned output shapes for the adapter-level
    # pins, all exiting 0 like a successful rg run.
    my $mode = $ENV{FAKE_RG_EMIT};
    if ( $mode eq 'empty' ) {
        exit 0;
    }
    if ( $mode eq 'blank' ) {
        print "\n\n";
        exit 0;
    }
    if ( $mode eq 'binary' ) {
        print "$target: binary file matches\n";
        exit 0;
    }
    if ( $mode eq 'junk' ) {
        print "totally unparseable line\n";
        exit 0;
    }
    if ( $mode eq 'mixed' ) {
        print "totally unparseable line\n";
        # fall through to the normal search for the real matches
    }
}
my $with_filename = grep { $_ eq '--with-filename' } @ARGV;
my @files;
if ( -f $target ) {
    @files = ($target);
}
else {
    find( { no_chdir => 1, wanted => sub { push @files, $_ if -f $_ } }, $target );
}
my $matched = 0;
for my $file ( sort @files ) {
    open my $fh, '<', $file or next;
    my $line_no = 0;
    while ( my $line = <$fh> ) {
        $line_no++;
        $line =~ s/\r?\n\z//;
        next if index( $line, $pattern ) < 0;
        # Like the real tool: a single-file search prints no filename
        # unless --with-filename was given; a directory search always
        # prints it.
        if ( -f $target && !$with_filename ) {
            print "$line_no:$line\n";
        }
        else {
            print "$file:$line_no:$line\n";
        }
        $matched = 1;
    }
    close $fh;
}
exit( $matched ? 0 : 1 );
FAKE
    if ( $^O eq 'MSWin32' ) {
        _spew( catfile( $bin, 'rg.bat' ), "\@echo off\nperl \"%~dp0rg.pl\" %*\n" );
    }
    else {
        my $rg = catfile( $bin, 'rg' );
        _spew( $rg, "#!/bin/sh\nexec perl \"$script\" \"\$\@\"\n" );
        chmod 0755, $rg or die "chmod fake rg: $!";
    }
    return $bin;
}

my $paths = build_path_registry();
my $bin   = _install_fake_rg();
local $ENV{PATH} = $bin . ( $^O eq 'MSWin32' ? ';' : ':' ) . $ENV{PATH};

my $rg_root = tempdir( CLEANUP => 1 );
make_path( catdir( $rg_root, 'nested' ) );
my $match_a = _spew( catfile( $rg_root, 'nested', 'a.txt' ), "needle in nested file\nneedle repeated in one file\n" );
my $match_b = _spew( catfile( $rg_root, 'b.txt' ), "needle in second file\n" );
_spew( catfile( $rg_root, 'miss.txt' ), "other text\n" );

# The --print shape: matches print and the command exits 0, exactly
# like of grep --print.
{
    my $print_error;
    my ($printed) = capture {
        local *Developer::Dashboard::CLI::OpenFile::_command_exit = sub { die "EXIT:$_[0]\n" };
        eval { run_open_file_command( paths => $paths, args => [ '--print', 'rg', 'needle', $rg_root ] ) };
        $print_error = $@;
    };
    like( $print_error, qr/^EXIT:0/, 'd2 of --print rg exits successfully after printing matches (R549)' );
    is_deeply(
        [ sort split /\n/, $printed ],
        [ sort ( $match_a, $match_b ) ],
        'd2 of --print rg prints the unique matching files (R549)',
    );
}

# The chooser shape: matches go through the same chooser as grep and
# the chosen files open in the editor, tabs where supported.
{
    my @editor_command;
    my $editor_error;
    capture {
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::OpenFile::_select_open_file_matches = sub {
            return ( $match_a, $match_b );
        };
        local *Developer::Dashboard::CLI::OpenFile::_default_editor = sub { return 'vim'; };
        local *Developer::Dashboard::CLI::OpenFile::_editor_supports_tabs = sub { return 1; };
        local *Developer::Dashboard::CLI::OpenFile::_command_exec = sub {
            @editor_command = @_;
            die "EDITOR EXECUTED\n";
        };
        eval { run_open_file_command( paths => $paths, args => [ 'rg', 'needle', $rg_root ] ) };
        $editor_error = $@;
    };
    like( $editor_error, qr/^EDITOR EXECUTED/, 'd2 of rg reaches the editor launch after matching content (R549)' );
    is_deeply( \@editor_command, [ 'vim', '-p', $match_a, $match_b ],
        'd2 of rg opens the chosen matching files in vim tabs, like grep (R549)' );
}

# The --help shape: execs rg --help untouched, like of grep --help.
{
    my @exec_command;
    my $exec_error;
    capture {
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::OpenFile::_command_exec = sub {
            @exec_command = @_;
            die "HELP EXECUTED\n";
        };
        eval { run_open_file_command( paths => $paths, args => [ 'rg', '--help' ] ) };
        $exec_error = $@;
    };
    like( $exec_error, qr/^HELP EXECUTED/, 'd2 of rg --help execs the tool help (R549)' );
    is_deeply( \@exec_command, [ 'rg', '--help' ], 'd2 of rg --help passes --help to rg untouched (R549)' );
}

# No matches: the same explicit error as grep.
{
    my $no_match_error;
    eval { run_open_file_command( paths => $paths, args => [ 'rg', 'absent-pattern', $rg_root ] ); 1 };
    $no_match_error = $@;
    like( $no_match_error, qr/^No files found\n/, 'd2 of rg reports an explicit error when no file matches (R549)' );
}

# No arguments: a usage line naming the rg shape.
{
    my $usage_error;
    eval { run_open_file_command( paths => $paths, args => ['rg'] ); 1 };
    $usage_error = $@;
    like( $usage_error, qr/^Usage: d2 of rg/, 'd2 of rg with no arguments dies with its usage line (R549)' );
}

# The single-file shape (R552): searching ONE file, ripgrep prints
# no filename unless --with-filename is forced, and a parser reading
# path:line:content dies on the bare lines. The adapter may add
# --with-filename --line-number ahead of the user's arguments (Ryan's
# ruling), so the single-file search works end to end.
{
    my $print_error;
    my ($printed) = capture {
        local *Developer::Dashboard::CLI::OpenFile::_command_exit = sub { die "EXIT:$_[0]\n" };
        eval { run_open_file_command( paths => $paths, args => [ '--print', 'rg', 'needle', $match_b ] ) };
        $print_error = $@;
    };
    like( $print_error, qr/^EXIT:0/, 'd2 of --print rg on one file exits successfully after printing the match (R552)' );
    is( $printed, "$match_b\n", 'd2 of --print rg on one file prints that file (R552)' );

    my @editor_command;
    my $editor_error;
    capture {
        no warnings 'redefine';
        local *Developer::Dashboard::CLI::OpenFile::_select_open_file_matches = sub {
            return ($match_b);
        };
        local *Developer::Dashboard::CLI::OpenFile::_default_editor = sub { return 'vim'; };
        local *Developer::Dashboard::CLI::OpenFile::_editor_supports_tabs = sub { return 1; };
        local *Developer::Dashboard::CLI::OpenFile::_command_exec = sub {
            @editor_command = @_;
            die "EDITOR EXECUTED\n";
        };
        eval { run_open_file_command( paths => $paths, args => [ 'rg', 'needle', $match_b ] ) };
        $editor_error = $@;
    };
    like( $editor_error, qr/^EDITOR EXECUTED/, 'd2 of rg on one file reaches the editor launch (R552)' );
    is_deeply( \@editor_command, [ 'vim', '-p', $match_b ],
        'd2 of rg on one file opens that file in the editor (R552)' );
}

# R567 (Q review 6186501460 on PR 140, re-ruled by Ryan on the
# evidence): the adapter's parse contract for exit-0 output. Empty or
# blank-only output returns an empty list with no death (a labelled
# regression guard for Q's scenario as stated - on this Perl the
# empty-output death does not reproduce, because split of an empty
# string yields an empty list). A "<path>: binary file matches" line
# naming an existing file counts as a match for that file. Any other
# unresolvable line is skipped, not fatal. But when the output was
# non-empty and not one line resolved to a file, the adapter still
# dies with the existing "Unable to identify file in rg output"
# message - the diagnostic survives a total parse failure.
{
    require Developer::Dashboard::CLI::OpenFileRg;
    my $run_adapter = sub {
        my ( $mode, @args ) = @_;
        local $ENV{FAKE_RG_EMIT} = $mode;
        my @files;
        my $lived = eval { @files = Developer::Dashboard::CLI::OpenFileRg::rg_matching_files( args => \@args ); 1 };
        my $err   = $@;
        return ( $lived, $err, \@files );
    };

    my ( $lived, $err, $files ) = $run_adapter->( 'empty', 'needle', $rg_root );
    ok( $lived, 'adapter: exit-0 with empty output does not die (R567 guard)' );
    is_deeply( $files, [], 'adapter: exit-0 with empty output returns an empty list (R567 guard)' );

    ( $lived, $err, $files ) = $run_adapter->( 'blank', 'needle', $rg_root );
    ok( $lived, 'adapter: exit-0 with only blank lines does not die (R567)' );
    is_deeply( $files, [], 'adapter: exit-0 with only blank lines returns an empty list (R567)' );

    ( $lived, $err, $files ) = $run_adapter->( 'binary', 'needle', $match_a );
    ok( $lived, 'adapter: a binary-file-matches line does not die (R567)' );
    is_deeply( $files, [$match_a], 'adapter: a binary-file-matches line counts as a match for that file (R567)' );

    ( $lived, $err, $files ) = $run_adapter->( 'mixed', 'needle', $rg_root );
    ok( $lived, 'adapter: an unparseable line beside real matches does not die (R567)' );
    is_deeply( [ sort @{$files} ], [ sort ( $match_a, $match_b ) ],
        'adapter: an unparseable line is skipped and the real matches are returned (R567)' );

    ( $lived, $err, $files ) = $run_adapter->( 'junk', 'needle', $rg_root );
    ok( !$lived, 'adapter: non-empty output with no resolvable line still dies (R567)' );
    like( $err, qr/^Unable to identify file in rg output/, 'adapter: the total-parse-failure death keeps the existing message (R567)' );
}

# No rg binary anywhere on PATH: there is no native fallback for rg
# (Ryan's ruling on the R549 pin). The command dies with a clear
# message that ripgrep is not installed, on both the --print shape
# and the plain shape.
{
    my $empty_bin = tempdir( CLEANUP => 1 );
    local $ENV{PATH} = $empty_bin;

    my $print_error;
    eval { run_open_file_command( paths => $paths, args => [ '--print', 'rg', 'needle', $rg_root ] ); 1 };
    $print_error = $@;
    like( $print_error, qr/ripgrep[^.]*not installed/i,
        'd2 of --print rg with no rg binary dies saying ripgrep is not installed (R549)' );

    my $plain_error;
    eval { run_open_file_command( paths => $paths, args => [ 'rg', 'needle', $rg_root ] ); 1 };
    $plain_error = $@;
    like( $plain_error, qr/ripgrep[^.]*not installed/i,
        'd2 of rg with no rg binary dies saying ripgrep is not installed (R549)' );
}

done_testing();

__END__

=head1 NAME

t/1015-openfile-rg.t - d2 of rg mirrors the d2 of grep shapes
(item 47, R549).

=head1 PURPOSE

Michael's feature: d2 of grep works today; he wants d2 of rg with
the same shapes - of rg PATTERN DIR, the --print shape, the --help
shape, and matches into the same chooser. This file pins those
shapes at the open-file command surface, mirroring the grep pins in
t/98, driven through a deterministic fake ripgrep on PATH so the pin
does not depend on a ripgrep binary being installed.

=head1 WHY IT EXISTS

Without a pin, an rg adapter could land with any subset of the grep
behaviour - printing differently, skipping the chooser, or handling
--help through the generic option parser, where rg's own flags would
be mangled. Writing the tests first gives the implementation the
exact target the grep shapes already meet.

=head1 WHEN TO USE

Run this file when changing the open-file command dispatch, the grep
adapter, or any rg adapter. It is part of the standard test suite
and runs wherever t/ runs.

=head1 HOW TO USE

Run it like any other test file:

    prove -Ilib t/1015-openfile-rg.t

The fake ripgrep is a small Perl script installed first on PATH for
the duration of the file; it prints path:line:content for literal
matches and answers --help with a marker.

=head1 WHAT USES IT

Nothing in lib/ uses this file. It is a test.

=head1 EXAMPLES

of rg needle DIR prints the matching files under --print, opens the
chooser's picks in the editor without it, execs rg --help for
--help, dies "No files found" on no match, and dies with a
"Usage: d2 of rg" line on no arguments.

=head1 EXPECTED STATE

On the master this pin was written against, the rg shapes do not
exist: the rg token falls through to the generic open-file path and
the rg assertions fail. Once of rg mirrors of grep, the whole file
passes.

=cut
