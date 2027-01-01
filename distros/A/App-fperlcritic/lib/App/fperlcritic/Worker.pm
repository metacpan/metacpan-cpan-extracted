package App::fperlcritic::Worker 0.006;

# ABSTRACT: Run the policies of one check in parallel, from a queue

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use Cpanel::JSON::XS ();
use IO::Pipe         ();
use MCE::Util        ();
use POSIX            ();
use Readonly         ();
use Scalar::Util     ();
use Time::HiRes      ();

use Perl::Critic::Document  ();
use Perl::Critic::Violation ();

use App::fperlcritic::Cost     ();
use App::fperlcritic::Index    ();
use App::fperlcritic::Isolated ();    # loads MCE, and keeps the signal handlers of this process


# The cost of a policy that no check measured: more than any measured one.
Readonly::Scalar my $UNKNOWN => POSIX::DBL_MAX;

# A worker for the policies of one Perl::Critic.
# @param   critic  Perl::Critic  the policies and the configuration of the check
# @param   jobs    Int  how many workers, by default the number of CPUs
# @param   cost    App::fperlcritic::Cost  where the costs of the policies are kept, by default the store in its default file
# @returns App::fperlcritic::Worker  the worker
# @throws  dies when no critic is given
# @example my $worker = App::fperlcritic::Worker->new( critic => $critic, jobs => 4 );
sub new {
    my ( $class, %opts ) = @_;
    die "A Perl::Critic is required\n" if !Scalar::Util::blessed( $opts{critic} ) || !$opts{critic}->isa('Perl::Critic');
    return bless { critic => $opts{critic}, jobs => $opts{jobs} // MCE::Util::get_ncpu(), cost => $opts{cost} // App::fperlcritic::Cost->new }, $class;
}

# The store of the costs of the policies.
# @returns App::fperlcritic::Cost  the store that the worker orders its queue by
# @example my $per_line = $worker->cost->per_line( ref $policy );
sub cost {
    my ($self) = @_;
    return $self->{cost};
}

# Check a source once in a child, one policy after another, then keep what
# each policy cost and load in this process the modules that the check
# loaded.  No policy runs in this process.
# @param   source  Str|ScalarRef|InstanceOf["PPI::Document"]|InstanceOf["Perl::Critic::Document"]  what Perl::Critic->critique takes
# @returns HashRef  the cost of each policy in seconds, by its class
# @throws  dies when the check in the child fails
# @example my $cost = $worker->warm('lib/Foo.pm');
sub warm {
    my ( $self, $source ) = @_;
    my %before = %INC;
    my $pipe   = IO::Pipe->new or die "Cannot make a pipe: $!\n";
    my $pid    = fork // die "Cannot fork: $!\n";

    if ( !$pid ) {
        $pipe->writer;
        my %cost;
        my $lines;
        my $ok = eval {
            my $doc = $self->_document($source);
            $lines = _lines($doc);
            my ( $queue, $last ) = $self->_policies;
            foreach my $policy ( @$queue, @$last ) { _timed( $policy, $doc, \%cost ) }
            1;
        };
        my @modules = grep { !exists $before{$_} && m/[.]pm\z/xs } sort keys %INC;
        print {$pipe} Cpanel::JSON::XS->new->encode( { cost => \%cost, lines => $lines, modules => \@modules } ) if $ok;
        $pipe->close;
        POSIX::_exit( $ok ? 0 : 1 );
    }

    $pipe->reader;
    my $json = do { local $/ = undef; <$pipe> };
    $pipe->close;
    waitpid $pid, 0;
    die "The check that warms the worker failed\n" if ( $json // q{} ) eq q{};

    my $warm = Cpanel::JSON::XS->new->decode($json);
    $self->{cost}->record( @{$warm}{qw( lines cost )} );
    $self->{cost}->save;

    # A module that does not load here did not load in the child either, and
    # a check loads it again if a policy wants it.
    foreach my $module ( @{ $warm->{modules} } ) {
        next if eval { require $module; 1 };
    }
    $self->load_cache($source) if !ref $source;
    return $warm->{cost};
}

# Read the cache of Perl::Critic::Distribution for the distribution of a
# file into this process, so that no child forked after it reads the cache
# again.  Each child still compares the stamp of every file, so this is safe
# in the parent, which runs no policy.  Call it again after a check, to read
# what that check wrote to the cache.
# @param   file  Str  a file of the distribution
# @returns Bool  true when the cache was read
# @example $worker->load_cache('lib/Foo.pm');
sub load_cache {
    my ( $self, $file ) = @_;
    return 0 if !defined $file || !'Perl::Critic::Distribution'->can('for_file');
    my $dist = 'Perl::Critic::Distribution'->for_file($file) or return 0;
    return $dist->can('load_cache') ? !!$dist->load_cache : 0;
}

# Check a source with the policies in parallel.
# @param   source  Str|ScalarRef|InstanceOf["PPI::Document"]|InstanceOf["Perl::Critic::Document"]  what Perl::Critic->critique takes
# @returns InstanceOf["Perl::Critic::Violation"]  each violation that Perl::Critic->critique gives for it, as a list
# @example my @violations = $worker->critique('lib/Foo.pm');
sub critique {
    my ( $self, $source ) = @_;
    my $doc = $self->_document($source);
    my ( $queue, $last ) = $self->_policies;

    my ( @violations, %cost );
    if ( $self->{jobs} < 2 ) {
        foreach my $policy (@$queue) { push @violations, _timed( $policy, $doc, \%cost ) }
    }
    else {
        $self->_refresh_distribution( $doc, $queue );
        my ( $found, $suppressed, $measured ) = App::fperlcritic::Isolated::run(
            sub {
                my ( %found, @suppressed, %measured );
                MCE->new(
                    max_workers => $self->{jobs},
                    chunk_size  => 1,
                    input_data  => [ $self->_order($queue) ],
                    posix_exit  => 1,
                    user_func   => sub {
                        my ( undef, $chunk ) = @_;
                        my %took;
                        my @of_policy = _timed( $queue->[ $chunk->[0] ], $doc, \%took );
                        MCE->gather( cost  => %took );
                        MCE->gather( found => $chunk->[0], @of_policy ) if @of_policy;
                    },
                    user_end => sub { MCE->gather( suppressed => $doc->suppressed_violations ) },
                    gather   => sub {
                        my ( $kind, @gathered ) = @_;
                        if ( $kind eq 'cost' ) {
                            my %took = @gathered;
                            @measured{ keys %took } = values %took;
                            return;
                        }
                        if ( $kind eq 'found' ) {
                            my ( $at, @of_policy ) = @gathered;
                            $found{$at} = \@of_policy;
                            return;
                        }
                        push @suppressed, @gathered;
                    },
                )->run;

                # In the order of the queue, which is the order of Perl::Critic,
                # so that violations at one place sort as Perl::Critic sorts them.
                my @found = map { @{ $found{$_} } } sort { $a <=> $b } keys %found;
                return ( \@found, \@suppressed, \%measured );
            }
        );
        push @violations, @$found;
        %cost = %$measured;
        foreach my $violation (@$suppressed) { $doc->add_suppressed_violation($violation) }
    }
    foreach my $policy (@$last) { push @violations, _timed( $policy, $doc, \%cost ) }
    $self->{cost}->record( _lines($doc), \%cost );
    $self->{cost}->save;
    return $self->_finish( $doc, \@violations );
}

# The positions in the queue, the most expensive policy first.  A policy with
# no cost goes first, since it can be the most expensive, and ties keep the
# order of the profile.
sub _order {
    my ( $self, $queue ) = @_;
    my $cost = $self->{cost};
    $cost->load;
    my %saving;
    foreach my $at ( 0 .. $#$queue ) {
        my $per_line = $cost->per_line( ref $queue->[$at] );
        $saving{$at} = defined $per_line ? -$per_line : -$UNKNOWN;
    }
    my @order = sort { $saving{$a} <=> $saving{$b} || $a <=> $b } 0 .. $#$queue;
    return @order;
}

# The violations of one policy, and in a hash by its class, the seconds that
# it took.
sub _timed {
    my ( $policy, $doc, $took ) = @_;
    my $started    = Time::HiRes::time();
    my @violations = _critique( $policy, $doc );
    $took->{ ref $policy } = Time::HiRes::time() - $started;
    return @violations;
}

# How many lines a document has, which is the line of its last token.  The
# Perl::Critic::Document indexed the locations already, so this costs nothing.
sub _lines {
    my ($doc) = @_;
    my $token = $doc->ppi_document->last_token or return 1;
    return $token->location->[0] || 1;
}

# The violations of one policy, as Perl::Critic finds them.  _critique is the
# one call of Perl::Critic that runs one policy and records what the
# annotations suppressed.
sub _critique {
    my ( $policy, $doc ) = @_;
    return Perl::Critic::_critique( $policy, $doc );    ## no critic (ProtectPrivateSubs) -- Perl::Critic has no public call for one policy
}

# The document of a source, with its annotations read unless -force is on,
# as Perl::Critic->critique makes it.
sub _document {
    my ( $self, $source ) = @_;
    my $config = $self->{critic}->config;
    my $doc =
      Scalar::Util::blessed($source) && $source->isa('Perl::Critic::Document')
      ? $source
      : Perl::Critic::Document->new( -source => $source, '-program-extensions' => [ $config->program_extensions_as_regexes ] );
    $doc->process_annotations if !$config->force;
    return $doc;
}

# Bring the Perl::Critic::Distribution of the document up to date before the
# workers fork, so that they share one refresh.  Its policies register their
# collectors under their own class names, so the first policy that has one
# names a collector to ask for.
sub _refresh_distribution {
    my ( $self, $doc, $queue ) = @_;
    my $file = $doc->filename;
    return if !defined $file || !'Perl::Critic::Distribution'->can('for_file');
    my $dist = 'Perl::Critic::Distribution'->for_file($file) or return;

    # The collectors can run in children, which would each build the index.
    App::fperlcritic::Index->of( $doc->ppi_document ) if App::fperlcritic::Index->installed;
    foreach my $policy (@$queue) {
        return if eval { $dist->collected( ref $policy ); 1 };
    }
    return;
}

# The policies for the queue, and the ones that must run after it: those
# that read what the others suppressed.
sub _policies {
    my ($self) = @_;
    my ( @queue, @last );
    foreach my $policy ( $self->{critic}->policies ) {
        push @{ $policy->isa('Perl::Critic::Policy::Miscellanea::ProhibitUselessNoCritic') ? \@last : \@queue }, $policy;
    }
    return ( \@queue, \@last );
}

# The statistics, -top and the order of the violations, as Perl::Critic
# gives them.
sub _finish {
    my ( $self, $doc, $violations ) = @_;
    my $critic = $self->{critic};
    $critic->statistics->accumulate( $doc, $violations );
    my @violations = @$violations;
    if ( @violations && ( my $top = $critic->config->top ) ) {
        my $limit = @violations < $top ? $#violations : $top - 1;
        @violations = ( reverse Perl::Critic::Violation::sort_by_severity(@violations) )[ 0 .. $limit ];
    }
    return Perl::Critic::Violation->sort_by_location(@violations);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Worker - Run the policies of one check in parallel, from a queue

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use Perl::Critic;
    use App::fperlcritic::Worker;

    my $critic = Perl::Critic->new( -profile => '.perlcriticrc' );
    my $worker = App::fperlcritic::Worker->new( critic => $critic );

    # Once, in a process that forks a child for each check.
    $worker->warm('lib/Foo.pm');

    # In each child: what $critic->critique gives, sooner.
    my @violations = $worker->critique('lib/Foo.pm');

=head1 DESCRIPTION

A check runs each policy over one document, one policy after another.  This
module runs them in parallel, in workers that L<MCE> forks after the document
is parsed, so that each worker shares the document with the others.  The
policies wait in one queue, the most expensive first, and each worker takes
the next one when it is free.  MCE runs in a process group of its own, as
L<App::fperlcritic::Isolated> says, so that a signal to the process that
calls C<critique> stops no other process.

L<Perl::Critic::Policy::Miscellanea::ProhibitUselessNoCritic> reads which
violations each annotation suppressed, which each worker records in its own
copy of the document.  So each worker hands those violations back with its
own, and that policy runs last, after the queue, in the process that called
C<critique>.

Before the workers fork, C<critique> brings the L<Perl::Critic::Distribution>
of the file of the document up to date, if that module is loaded.  The
workers then share one refresh, and do not each make their own.  A policy
that asks for its Distribution with other cache options still makes its own
refresh in its worker, which is slower and gives the same result.  A program
that parses the source itself must give the document to
C<< Perl::Critic::Distribution->use_document >> first, as for plain
Perl::Critic.

=head2 The order of the queue

The cost of each policy decides its place in the queue.  Each check measures
what each policy took, and saves it in the L<App::fperlcritic::Cost> of the
worker, so that the next check, in this process or in another one, knows the
order.  A policy that no check measured yet goes before the ones that have a
cost, in the order of the profile, because it can be the most expensive.
C<critique> reads the store again when another process saved it, which
costs a C<stat> when none did.

=head2 What warm is for

A worker learns nothing that the process that forked it can keep, except
through the store of costs.  Some policies load modules the first time that
they run.  So in a program that forks a child for each check, call C<warm>
once in the parent.  The children then inherit the modules.

C<warm> runs its check in a child, and keeps only the costs and the names of
the modules that the check loaded, which it then loads.  Some policies keep
what they learn in their package for the life of the process, such as an
index of every sub of a distribution.  A parent that ran them would give each
child that index, which misses each edit made after it.

=head1 METHODS

=head2 cost

The store of the costs of the policies.

Returns a App::fperlcritic::Cost object, the store that the worker orders its queue by.

    my $per_line = $worker->cost->per_line( ref $policy );

=head2 critique(source)

Check a source with the policies in parallel.

=over 4

=item source

Str|ScalarRef|InstanceOf["PPI::Document"]|InstanceOf["Perl::Critic::Document"] - what Perl::Critic->critique takes

=back

Returns a Perl::Critic::Violation object, each violation that Perl::Critic->critique gives for it, as a list.

    my @violations = $worker->critique('lib/Foo.pm');

=head2 load_cache(file)

Read the cache of Perl::Critic::Distribution for the distribution of a file into this process, so that no child forked after it reads the cache again.  Each child still compares the stamp of every file, so this is safe in the parent, which runs no policy.  Call it again after a check, to read what that check wrote to the cache.

=over 4

=item file

Str - a file of the distribution

=back

Returns Bool, true when the cache was read.

    $worker->load_cache('lib/Foo.pm');

=head2 new(critic, jobs, cost)

A worker for the policies of one Perl::Critic.

=over 4

=item critic

InstanceOf["Perl::Critic"] - the policies and the configuration of the check

=item jobs

Int - how many workers, by default the number of CPUs

=item cost

InstanceOf["App::fperlcritic::Cost"] - where the costs of the policies are kept, by default the store in its default file

=back

Returns a App::fperlcritic::Worker object, the worker.

Dies when no critic is given.

    my $worker = App::fperlcritic::Worker->new( critic => $critic, jobs => 4 );

=head2 warm(source)

Check a source once in a child, one policy after another, then keep what each policy cost and load in this process the modules that the check loaded.  No policy runs in this process.

=over 4

=item source

Str|ScalarRef|InstanceOf["PPI::Document"]|InstanceOf["Perl::Critic::Document"] - what Perl::Critic->critique takes

=back

Returns HashRef, the cost of each policy in seconds, by its class.

Dies when the check in the child fails.

    my $cost = $worker->warm('lib/Foo.pm');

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
