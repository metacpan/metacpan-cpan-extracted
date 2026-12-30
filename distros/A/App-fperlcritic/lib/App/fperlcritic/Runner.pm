package App::fperlcritic::Runner 0.005;

# ABSTRACT: Run the collectors of Perl::Critic::Distribution at the same time

use 5.014;

use strict;
use warnings FATAL => 'all';

use List::Util ();
use MCE::Util  ();

use App::fperlcritic::Isolated ();    # loads MCE, and keeps the signal handlers of this process

use Perl::Critic::Distribution ();


# How many workers run the jobs, at most.  Undef means one for each CPU.
# our, so that a caller or a test can set it.
our $WORKERS;

# Set this runner for every refresh of Perl::Critic::Distribution in this
# process, when the installed version takes a runner.
# @returns Bool  true when it is set, false when Perl::Critic::Distribution takes no runner
# @example App::fperlcritic::Runner->install;
sub install {
    return 0 if !Perl::Critic::Distribution->can('runner');
    Perl::Critic::Distribution->runner( \&run );
    return 1;
}

# Run the jobs of a refresh in the workers of MCE, at the same time, and
# give back what each returned.  Fewer than two jobs, one worker allowed, or
# a call from inside a worker of MCE, whose siblings already use the CPUs,
# run the jobs in this process.
# @param   jobs  ArrayRef[CodeRef]  the jobs
# @returns ArrayRef  what each job returned, in the order of the jobs
# @throws  dies with the message of a job that died, or when a job gives back nothing
# @example my $results = App::fperlcritic::Runner::run( \@jobs );
sub run {
    my ($jobs) = @_;
    my $workers = List::Util::min( scalar @$jobs, $WORKERS // MCE::Util::get_ncpu() );
    if ( $workers < 2 || MCE->wid ) {
        my @results;
        foreach my $job (@$jobs) { push @results, scalar $job->() }
        return \@results;
    }

    my ( $results, $returned, $errors ) = App::fperlcritic::Isolated::run(
        sub {
            my ( @results, %returned, @errors );
            MCE->new(
                max_workers => $workers,
                chunk_size  => 1,
                input_data  => [ 0 .. $#$jobs ],
                posix_exit  => 1,
                user_func   => sub {
                    my ( undef, $chunk ) = @_;
                    my $at     = $chunk->[0];
                    my $result = eval { scalar $jobs->[$at]->() };
                    MCE->gather( $at, $@ eq q{} ? ( result => $result ) : ( error => $@ ) );
                },
                gather => sub {
                    my ( $at, $kind, $value ) = @_;
                    $returned{$at} = 1;
                    if ( $kind eq 'error' ) { push @errors, $value }
                    else                    { $results[$at] = $value }
                },
            )->run;
            return ( \@results, \%returned, \@errors );
        }
    );
    die $errors->[0]                                            if @$errors;
    die "A job that collects for a refresh gave back nothing\n" if keys %$returned != @$jobs;
    $#$results = $#$jobs;
    return $results;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Runner - Run the collectors of Perl::Critic::Distribution at the same time

=head1 VERSION

version 0.005

=head1 SYNOPSIS

    use App::fperlcritic::Runner;
    App::fperlcritic::Runner->install;

    # Each refresh of Perl::Critic::Distribution now runs its collectors in
    # the workers of MCE, at the same time.

=head1 DESCRIPTION

A refresh of L<Perl::Critic::Distribution> runs every collector that a
changed file needs, one after another.  For a file that changed in an
editor, that is one job for each collector, on the one parse of the file.
This runner hands the jobs to the workers of L<MCE>, up to one for each CPU,
from one queue: each worker takes the next job when it is free.  So the
refresh takes about as long as its slowest collector, in place of the sum of
them all.  MCE runs in a process group of its own, as
L<App::fperlcritic::Isolated> says, so that a signal to the process that
calls C<run> stops no other process.

The workers share the parse of the file with the parent, as a fork does.
Build what the jobs share before the refresh, such as the index of
L<App::fperlcritic::Index>, so that no worker builds its own.

If a job dies, C<run> dies with its message.  If a worker ends with C<exit>
or a signal that MCE reports, such as SIGSEGV, C<run> dies too.  MCE 1.904
does not notice a worker that ends with C<POSIX::_exit> or SIGKILL, so the
refresh then waits forever.  Put a time limit on the process that runs the
check, as an editor does.

=head1 METHODS

=head2 install

Set this runner for every refresh of Perl::Critic::Distribution in this process, when the installed version takes a runner.

Returns Bool, true when it is set, false when Perl::Critic::Distribution takes no runner.

    App::fperlcritic::Runner->install;

=head2 run(jobs)

Run the jobs of a refresh in the workers of MCE, at the same time, and give back what each returned.  Fewer than two jobs, one worker allowed, or a call from inside a worker of MCE, whose siblings already use the CPUs, run the jobs in this process.

=over 4

=item jobs

ArrayRef[CodeRef] - the jobs

=back

Returns ArrayRef, what each job returned, in the order of the jobs.

Dies with the message of a job that died, or when a job gives back nothing.

    my $results = App::fperlcritic::Runner::run( \@jobs );

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::fperlcritic|App::fperlcritic>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
