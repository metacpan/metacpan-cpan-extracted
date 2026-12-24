package App::perlc::Plugin::ProgressBar;

use strict;
use warnings;

use parent 'App::perlc::Plugin';

# Just for fun: a progress bar on STDERR, when a terminal, while the generated
# script uses each package.  Observing hooks only, so the check is unchanged.

my $BAR_WIDTH = 20;

# Scans of %INC wait for the uses to grow by this factor: every use at first,
# when each pulls in many packages, then less often
my $SCAN_GROWTH_FACTOR = 1.05;

# When Term::ReadKey is not installed, or can't tell
my $DEFAULT_TERMINAL_WIDTH = 80;

# Asked once per process, not kept in the instance: the generated script may
# run again later, with STDERR somewhere else
{
    my $stderr_is_terminal;

    sub _stderr_is_terminal {
        if ( !defined $stderr_is_terminal ) {
            $stderr_is_terminal = -t STDERR ? 1 : 0;    ## no critic (ProhibitInteractiveTest) STDERR a terminal, not an interactive session
        }

        return $stderr_is_terminal;
    }
}

# Width of STDERR's terminal, found at build, where modules may load; kept in
# the instance, so the generated script has it
sub on_build_setup {
    my ($self) = @_;

    return if !_stderr_is_terminal();

    my ($detected_width) = eval { require Term::ReadKey; Term::ReadKey::GetTerminalSize( \*STDERR ) };

    $self->{terminal_width} = $detected_width || $DEFAULT_TERMINAL_WIDTH;

    return;
}

sub on_runtime_setup {
    my ($self) = @_;

    return if !_stderr_is_terminal();

    $self->{used_count}       = 0;
    $self->{next_scan_at_use} = 1;

    return;
}

# Bar over the line, naming the package about to load, so a slow or hanging
# one shows.  Progress is lib dir's packages loaded so far, as a use loads
# others with it.  Capped: ignored packages count too, if something loads
# them.  Scanned and drawn only before a package not yet loaded, once the uses
# reach the next scan: an already loaded one is used at once.
sub on_runtime_preprocess_use {
    my ( $self, $file_being_checked ) = @_;

    return if !_stderr_is_terminal();

    my $used_count = ++$self->{used_count};

    if ( !$INC{ $file_being_checked->file } && $used_count >= $self->{next_scan_at_use} ) {
        my $package_count = $self->runtime->package_count;

        # Trailing "/", so lib dir /x/lib doesn't take in /x/library
        my $lib_dir_prefix = $self->runtime->lib_path . '/';

        my $loaded_count = grep { defined && index( $_, $lib_dir_prefix ) == 0 } values %INC;
        $loaded_count = $package_count if $loaded_count > $package_count;

        my $filled_width = int( $BAR_WIDTH * $loaded_count / $package_count );
        my $bar          = '#' x $filled_width . ' ' x ( $BAR_WIDTH - $filled_width );

        my $bar_and_counts = "[$bar] $loaded_count/$package_count ";

        # Short of the last column, as some terminals wrap on reaching it.  A
        # long name keeps its end, which tells packages apart.
        my $pkg_width = $self->{terminal_width} - 1 - length $bar_and_counts;
        my $shown_pkg = $file_being_checked->pkg;

        if ( length $shown_pkg > $pkg_width ) {
            $shown_pkg = '...' . substr $shown_pkg, -( $pkg_width - 3 );
        }

        print STDERR "\r\e[K$bar_and_counts$shown_pkg";

        $self->{next_scan_at_use} = int( $used_count * $SCAN_GROWTH_FACTOR ) + 1;
    }

    return;
}

# Erased after the last use, leaving perl -wc's output as it was
sub on_runtime_finish {
    my ($self) = @_;

    return if !_stderr_is_terminal();

    print STDERR "\r\e[K";

    return;
}

1;

__END__

=head1 NAME

App::perlc::Plugin::ProgressBar - Draw a progress bar during the compile check, just for fun

=head1 SYNOPSIS

    perlc --plugin App::perlc::Plugin::ProgressBar

=head1 DESCRIPTION

Draws a progress bar on STDERR, when it is a terminal, naming the package about to be loaded, and erases it after the last package.  The bar fits the terminal's width when L<Term::ReadKey> is installed, and 80 columns otherwise.

It does not work with --verbose, and a warning or failure prints on the bar's line.

=head1 SEE ALSO

L<App::perlc::Plugin>, L<perlc>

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
