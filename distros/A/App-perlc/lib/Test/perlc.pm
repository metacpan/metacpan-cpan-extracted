package Test::perlc;

use strict;
use warnings;

BEGIN {
    ## no critic (ProhibitAutomaticExportation) assertions, exported as Test::More's are
    our @EXPORT = qw(
        perlc_ok
    );
    ## use critic
}

use Exporter qw(import);    # first: guards against a future circular use
use Carp qw(confess);
use File::Basename qw(dirname);
use File::Spec;
use File::Temp;
use IPC::Open3 qw(open3);
use Test::Builder;

use App::perlc::Util qw(args_for_spawn);

my $TEST_BUILDER = Test::Builder->new;

# Dir this module loaded from, given to the perlc run so it loads the App::perlc
# installed beside it, whatever PERL5LIB says
my $INSTALLED_LIB_DIR = File::Spec->rel2abs( dirname( dirname( $INC{'Test/perlc.pm'} ) ) );

# Perl running the test, by full path: $^X can be a bare perl, found on a PATH
# the test may change before the perlc run
my $PERL = do {
    my $is_bare_name = ( File::Spec->splitpath($^X) )[1] eq '';
    my ($perl_on_path)
        = $is_bare_name
        ? grep {-f} map { File::Spec->catfile( $_, $^X ) } File::Spec->path
        : ();

    $perl_on_path || File::Spec->rel2abs($^X);
};

sub perlc_ok {
    my %args = @_;

    my $name           = delete $args{name};
    my $options        = delete $args{options} || [];
    my $allow_warnings = delete $args{allow_warnings};
    my $perlc          = delete $args{perlc};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    if ( defined $perlc ) {
        if ( !-f $perlc ) {
            confess "No perlc script at $perlc";
        }

    } else {
        ($perlc) = grep {-f} map { File::Spec->catfile( $_, 'perlc' ) } File::Spec->path
            or confess "No perlc script found on PATH; give its path as perlc => '/path/to/perlc'";
    }

    my $perlc_run = _run_perlc( options => $options, perlc => $perlc );

    # perl's own last line on a clean check, as "perlc-1234.pl syntax OK"
    ( my $stderr_beyond_syntax_ok = $perlc_run->{stderr} ) =~ s/^ [^\n]+ [ ] syntax [ ] OK \n \z//xm;

    my $is_exit_ok   = $perlc_run->{wait_status} == 0;
    my $is_stderr_ok = $allow_warnings || $stderr_beyond_syntax_ok eq '';
    my $is_passing   = $is_exit_ok && $is_stderr_ok;

    # Lib directory checked, from --lib-print's first line of STDOUT; none if
    # perlc failed before finding one
    my ($printed_lib) = $perlc_run->{stdout} =~ /\A ([^\n]+) \n/x;
    my $default_name = defined $printed_lib ? "perlc_ok $printed_lib" : 'perlc_ok';

    $TEST_BUILDER->ok( $is_passing, $name || $default_name );

    if ( !$is_passing ) {
        my $summary
            = !$is_exit_ok
            ? _format_wait_status( $perlc_run->{wait_status} )
            : 'perlc wrote to STDERR more than the syntax OK line';

        $TEST_BUILDER->diag( _format_failure( summary => $summary, perlc_run => $perlc_run ) );
    }

    return $is_passing;
}

# Run perlc as $^X <script>, never by its shebang, which names the perl that
# installed it.  Returns its wait status, STDOUT and STDERR.
sub _run_perlc {
    my %args = @_;

    my $options = delete $args{options} or confess 'options is required';
    my $perlc   = delete $args{perlc}   or confess 'perlc is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    # STDERR to a file, STDOUT through a pipe, so neither fills and blocks the
    # other; a file works on Windows, where select on pipes does not
    my $stderr_fh = File::Temp->new;

    my @perlc_command = ( $PERL, "-I$INSTALLED_LIB_DIR", $perlc, '--lib-print', @$options );

    my $pid = open3( my $stdin_fh, my $stdout_fh, '>&' . fileno $stderr_fh, args_for_spawn(@perlc_command) );

    close $stdin_fh or confess "Unable to close perlc's STDIN: $!";

    # perl on Windows ends lines with \r\n, which the pipe and the temp file
    # keep: read back as \n
    binmode $stdout_fh, ':crlf';
    my $stdout = do { local $/ = undef; <$stdout_fh> };

    waitpid $pid, 0;
    my $wait_status = $?;

    seek $stderr_fh, 0, 0;
    binmode $stderr_fh, ':crlf';
    my $stderr = do { local $/ = undef; <$stderr_fh> };

    my %perlc_run = (
        wait_status => $wait_status,
        stdout      => $stdout,
        stderr      => $stderr,
    );

    return \%perlc_run;
}

sub _format_wait_status {
    my ($wait_status) = @_;

    my $signal      = $wait_status & 127;
    my $exit_status = $wait_status >> 8;

    my $formatted_wait_status
        = $signal
        ? "perlc died with signal $signal"
        : "perlc exited $exit_status";

    return $formatted_wait_status;
}

# Summary, then each of STDOUT and STDERR perlc wrote, one line of it per line
sub _format_failure {
    my %args = @_;

    my $summary   = delete $args{summary}   or confess 'summary is required';
    my $perlc_run = delete $args{perlc_run} or confess 'perlc_run is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $formatted_failure = "  $summary\n";

    for my $stream (qw(STDOUT STDERR)) {
        my $output = $perlc_run->{ lc $stream };

        next if $output eq '';

        ( my $indented_output = $output ) =~ s/^/    /gm;

        $formatted_failure .= "  $stream:\n" . $indented_output;
        $formatted_failure .= "\n" if $output !~ /\n\z/;
    }

    return $formatted_failure;
}

1;

__END__

=head1 NAME

Test::perlc - Compile check a repository with perlc from its test suite

=head1 SYNOPSIS

    # t/00-perlc.t: stop the run early if the repository doesn't compile cleanly
    use Test::More tests => 1;
    use Test::perlc;

    perlc_ok() or BAIL_OUT('perlc compile check failed');

    # A legacy repository with warnings: allow them, until they're fixed
    perlc_ok( allow_warnings => 1 ) or BAIL_OUT('perlc compile check failed');

    # Nightly: find packages that compile only because one checked before them
    # loaded what they use.  A failing test's name has the seed to repeat it.
    for ( 1 .. 100 ) {
        my $seed = int rand 2**32;

        perlc_ok(
            name    => "shuffled with seed $seed",
            options => [ '--plugin', "App::perlc::Plugin::SortShuffle=$seed" ],
        );
    }

=head1 DESCRIPTION

Runs L<perlc> as a test, so a repository's compile check can be the first test of its run.  C<perlc_ok> never bails out; to stop the run on a failure, call C<BAIL_OUT>, as above.

C<perlc_ok> runs the C<perlc> script and records one result.  A failure shows how perlc exited, then its STDOUT and STDERR.

=head1 FUNCTIONS

=head2 perlc_ok

    perlc_ok(
        name           => $name,
        options        => \@options,
        allow_warnings => $allow_warnings,
        perlc          => $perlc_path,
    );

Exported by default.  Passes when perlc exits 0 and writes nothing to STDERR but perl's one C<syntax OK> line, and returns true on a pass.  Any warning fails it, as does any notice from perlc that needs attention, such as an out-of-date F<.perlcrc>.  See L<perlc/"EXIT STATUS">.

Every argument is optional.

=head3 name

The test name.  It defaults to C<perlc_ok> and the lib directory checked, such as C<perlc_ok /path/to/lib>, or C<perlc_ok> alone if perlc failed before it found the lib directory.

=head3 options

A reference to a list of perlc options, such as C<[ '--lib', 't/lib' ]>.  C<perlc_ok> always adds --lib-print.  Without --lib, perlc finds the lib directory from the working directory, which under C<prove> is the repository root.

=head3 allow_warnings

If true, passes when perlc exits 0, whatever it writes to STDERR.

=head3 perlc

The path to the C<perlc> script, such as F<local/bin/perlc> under Carton.  It defaults to the first C<perlc> on C<PATH>; with none, C<perlc_ok> dies.  The script is run by the perl running the test, never by its shebang line, and loads the App::perlc installed beside Test::perlc.

=head1 SEE ALSO

L<perlc>, the command each assertion runs, for its options and exit status.

L<App::perlc::Plugin::SortShuffle>, the random order the nightly example uses.

L<Test::LoadAllModules> and L<Test::UseAllModules> do a C<use_ok> for each module, in the test's own process.

L<Test::Compile> and L<Test::Strict> run C<perl -c> on each file in its own process, which catches more and takes far longer; L<perlc/CAVEATS> compares the two.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perlc/issues>.  Report security vulnerabilities as L<https://github.com/tmhall/perlc/security/policy> says.

=head1 SOURCE

L<https://github.com/tmhall/perlc>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
