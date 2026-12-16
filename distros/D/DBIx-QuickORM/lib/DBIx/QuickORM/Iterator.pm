package DBIx::QuickORM::Iterator;
use strict;
use warnings;

our $VERSION = '0.000038';

use Carp qw/croak/;

use Object::HashBase qw{
    <query
    <state
    +index
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Iterator - Iterate over the rows fetched by a query.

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

If the last iterator of a pending query is freed before it collects the rows, the query is canceled.

=item 4.

Only the process that started a pending query may read it.

=back

For more details see L<DBIx::QuickORM::Manual::Background>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item \%query = $it->query

Returns the hashref that holds one run of the query, including its rows. All iterators of the handle share this hashref.

B<NOTES:>

=over 4

=item 1.

The keys of the hash are internal.

=back

=item $state = $it->state

Returns the state of the iterator as a string, C<single> or C<multi>. Returns undef if no state is set.

B<NOTES:>

=over 4

=item 1.

With C<single>, the iterator croaks when asked for a second row. With C<multi>, C<only()> croaks. With undef, anything is allowed.

=item 2.

When the query follows a foreign key to a primary or unique key, the state is C<single>.

=back

=item \@rows = $it->rows

Returns an arrayref of the rows as fetched, before they are built into row
objects. Returns undef while the iterator is pending.

=item $code = $it->build

Returns the code reference that turns the data of each row into the row
returned by the iterator. Returns undef when rows are returned as fetched.

=back

=cut

# The query hashref is shared by every iterator a handle returns. Keys: rows (row data, unset while pending or after an
# error), build (optional, applied to each row), pending ({ready, collect, cancel}, optional blocked), frame (the handle
# reader's caller(0) frame for collect), pid (the process allowed to collect), error (rethrown on every read),
# iterators, debug (set when rows should record the frame that read them). collect gets the reading call's frame under
# debug and returns (\@rows, \&build). At most one of collect and cancel runs, once, never in global destruction. The
# last iterator freed cancels a pending query.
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

    # The query counts this iterator only after init() succeeds. Setting the index marks it as counted, so DESTROY()
    # lowers the count only when the index is set.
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

C<ready()> always returns true for an iterator that is not pending.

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

    # Checks the single-row state once, then builds every row without checking it again.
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

    # With debug on, the rows are attributed to the handle reader's frame while a handle reader collects, and
    # otherwise to the iterator reader that called this, one frame up. With debug off they get no frame.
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
    return unless defined $self->{+INDEX};    # init() failed, so it was never counted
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
