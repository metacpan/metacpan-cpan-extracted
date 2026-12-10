package DBIx::QuickORM::Iterator;
use strict;
use warnings;

our $VERSION = '0.000035';

use Carp qw/croak/;

use Object::HashBase qw{
    <query
    <state
    +index
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Iterator - Iteration over the rows a query fetched.

=head1 DESCRIPTION

An iterator walks the rows from one run of a handle's query, keeping a
position of its own. Call C<iter()> on a handle to get one. Several iterators
from one handle share its rows, each at its own position.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $it = $orm->handle('users')->order_by('name')->iter;

    my @names;
    while (my $user = $it->next) {
        push @names => $user->field('name');
    }

    $it->reset;    # back to the first row, without running the query again
    my @all = $it->all;

A background handle's iterator is pending until its rows arrive:

    my $later = $orm->handle('users')->async->iter;
    do_something_else() until $later->ready;
    my @rows = $later->all;

B<NOTES:>

=over 4

=item 1.

All rows are fetched at once. Each is built into a row object as it is handed out.

=item 2.

On a pending iterator, the reading methods wait for the rows. If the query failed, every call throws its error.

=item 3.

If the last iterator of a pending query is freed before it collects the rows, the query is cancelled.

=item 4.

Only the process that started a pending query may read it.

=back

For more details see L<DBIx::QuickORM::Manual::Background>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item \%query = $it->query

Returns the hashref that holds one run of the query, including its rows, shared by all iterators of the handle.

B<NOTES:>

=over 4

=item 1.

The keys of the hash are internal.

=back

=item $state = $it->state

Returns the state of the iterator as a string, C<single> or C<multi>, or undef if it has none.

B<NOTES:>

=over 4

=item 1.

With C<single>, the iterator croaks when asked for a second row. With C<multi>, C<only()> croaks. With undef, anything is allowed.

=item 2.

When the query follows a foreign key to a primary or unique key, the state is C<single>.

=back

=item \@rows = $it->rows

Reads C<rows> from the shared C<query> hash.

B<NOTES:>

=over 4

=item 1.

Holds the rows as fetched, before they are built into row objects. The value is undef while the iterator is pending.

=back

=item $code = $it->build

Reads C<build> from the shared C<query> hash.

B<NOTES:>

=over 4

=item 1.

The code turns each row's data into the row the iterator hands out. The value is undef when rows are handed out as fetched.

=back

=back

=cut

# The query hashref, shared by every iterator a handle gives out:
#   rows      => \@rows, the row data in order. Required unless pending,
#                undef until a pending query is collected.
#   build     => \&build, called with each row's data as it is handed out.
#                Rows go out as they are without it. Set on collection.
#   pending   => {ready => \&ready, collect => \&collect, cancel => \&cancel},
#                a query still running: ready checks without waiting, collect
#                (given the reading call's caller(0) frame) waits and returns
#                (\@rows, \&build), cancel gives up. At most
#                one of collect and cancel is called, once, never in global
#                destruction. An optional blocked returns why the query
#                cannot be read now, or undef.
#   frame     => while a handle reader collects, that reader's caller(0)
#                frame, passed to collect in place of the iterator's own
#   pid       => the process that may collect the pending query
#   error     => a failed collection's error, rethrown on every read
#   iterators => how many live iterators hold it. The last one freed cancels
#                a pending query.
sub init {
    my $self  = shift;
    my $query = $self->{+QUERY};
    croak "'query' must be a hashref" unless ref($query) eq 'HASH';

    if (my $pending = $query->{pending}) {
        $query->{pid} //= $$;
        croak "'pending' must be a hashref of ready, collect, and cancel code references" if ref($pending) ne 'HASH' || grep { ref($pending->{$_}) ne 'CODE' } qw/ready collect cancel/;
    }
    elsif (!defined $query->{error}) {
        croak "'rows' must be an arrayref" unless ref($query->{rows}) eq 'ARRAY';
    }
    croak "'build' must be a code reference" if defined($query->{build}) && ref($query->{build}) ne 'CODE';

    my $state = $self->{+STATE};
    croak "'state' must be 'single', 'multi', or undef" if defined($state) && $state !~ m/^(?:single|multi)\z/;

    # Counted only once init succeeds, so DESTROY knows this one holds the query.
    $query->{iterators}++;
    $self->{+INDEX} = 0;
}

sub rows  { $_[0]->{+QUERY}->{rows} }
sub build { $_[0]->{+QUERY}->{build} }

=pod

=over 4

=item $bool = $it->ready

Returns true when the rows have arrived. A pending iterator checks without waiting, and
collects the rows once they have arrived.

    do_something_else() until $later->ready;

B<NOTES:>

=over 4

=item 1.

It always returns true for an iterator that is not pending.

=item 2.

If collecting the rows fails, it throws the query's error.

=back

=back

=cut

sub ready {
    my $self    = shift;
    my $pending = $self->{+QUERY}->{pending} or return 1;
    $self->_check_pid;
    return 0 unless $pending->{ready}->();
    $self->_collect;
    return 1;
}

=pod

=over 4

=item $it->reset

Moves the position back to the first row.

    $it->reset;

B<NOTES:>

=over 4

=item 1.

C<reset()> never waits for a pending iterator's rows, and never throws.

=back

=back

=cut

sub reset { $_[0]->{+INDEX} = 0; return }

=pod

=over 4

=item $row = $it->next

Returns the row at the position, then moves the position on. Returns undef when there are no more rows.

    while (my $user = $it->next) {
        push @names => $user->field('name');
    }

=back

=cut

sub next {
    my $self = shift;
    $self->_collect;
    my $i = $self->{+INDEX};
    return undef unless $i < @{$self->{+QUERY}->{rows}};
    $self->{+INDEX} = $i + 1;
    return $self->_row($i);
}

=pod

=over 4

=item $row = $it->first

=item $row = $it->last

Returns the first or last row, or undef when there are no rows. The position
does not move.

    my $first = $it->first;
    my $last  = $it->last;

=back

=cut

sub first {
    my $self = shift;
    $self->_collect;
    return @{$self->{+QUERY}->{rows}} ? $self->_row(0) : undef;
}

sub last {
    my $self = shift;
    $self->_collect;
    my $rows = $self->{+QUERY}->{rows};
    return @$rows ? $self->_row($#$rows) : undef;
}

=pod

=over 4

=item @rows = $it->all

Returns every row. The position does not move.

    my @all = $it->all;

=back

=cut

sub all {
    my $self = shift;
    $self->_collect;

    # Checks single once, then builds every row without asking again.
    my ($rows, $build) = @{$self->{+QUERY}}{qw/rows build/};
    $self->_row(1) if @$rows > 1 && ($self->{+STATE} // '') eq 'single';    # croaks
    return @$rows unless $build;
    return map { $build->($_) } @$rows;
}

=pod

=over 4

=item $row = $it->only

Returns the one row, or undef when there are no rows.

    my $bob = $orm->handle('users')->where({email => 'bob@example.com'})->iter->only;

B<NOTES:>

=over 4

=item 1.

Croaks if there is more than one row. Under the C<multi> state it always croaks.

=back

=back

=cut

sub only {
    my $self = shift;
    $self->_collect;
    croak "only() cannot be used on a multi-row iterator" if ($self->{+STATE} // '') eq 'multi';
    croak "only() found more than one row"                if @{$self->{+QUERY}->{rows}} > 1;
    return $self->first;
}

sub _collect {
    my $self  = shift;
    my $query = $self->{+QUERY};
    die $query->{error} if defined $query->{error};
    return unless $query->{pending};
    $self->_check_pid;
    my $pending = delete $query->{pending};

    # The public call the rows arrive under: a handle reader's frame when one is reading, else the iterator reader
    # that called this, one frame up.
    my $frame = $query->{frame} // ($query->{debug} ? [(caller(1))[0 .. 3]] : undef);
    return if eval { @{$query}{qw/rows build/} = $pending->{collect}->($frame); 1 };
    die($query->{error} = $@);
}

sub _check_pid {
    my $self = shift;
    my $pid  = $self->{+QUERY}->{pid};
    croak "This iterator's query was started in process $pid, so it cannot be read in process $$" unless $pid == $$;
    my $blocked = $self->{+QUERY}->{pending}->{blocked} or return;
    my $why     = $blocked->()                          or return;
    croak $why;
}

sub _row {
    my $self = shift;
    my ($i) = @_;
    croak "This iterator is for a single row (a primary key or unique key lookup), but the query found more than one" if $i && ($self->{+STATE} // '') eq 'single';

    my ($rows, $build) = @{$self->{+QUERY}}{qw/rows build/};
    my $data = $rows->[$i];
    return $data unless $build;
    return $build->($data);
}

sub DESTROY {
    my $self = shift;
    return unless defined $self->{+INDEX};    # init failed: never counted
    my $query = $self->{+QUERY};
    return if --$query->{iterators};          # another iterator still reads it
    return unless $query->{pending} && $query->{pid} == $$;
    return if ${^GLOBAL_PHASE} eq 'DESTRUCT';

    my $pending = delete $query->{pending};
    local $@;
    eval { $pending->{cancel}->(); 1 } or warn $@;
}

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
