package DBIx::QuickORM::Debug;
use strict;
use warnings;

our $VERSION = '0.000033';

use Hash::Util::FieldHash qw/fieldhash/;

use Object::HashBase qw{
    caller
    +notes
    +clears
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Debug - What the ORM records with debug => 1.

=head1 DESCRIPTION

The ORM builds one of these when given C<< debug => 1 >>, and passes it to its
Connection, the Connection's lookup table, and its row state. Without
C<debug> none is built, this module is never loaded, and C<< $orm->debug >>
is undef.

It records who made a row hash stop being canonical (see
L<DBIx::QuickORM::LookupTable::Identity/"Who made a hash stop being canon">):

=over 4

=item *

The C<caller> slot: the public call in progress, as a frame of package, file,
line, and the method called.

=item *

Notes on row hashes, keyed by the hash itself (a fieldhash), never stored in
it: why a hash stopped being canon, and which call marked it deleted.

=item *

The call that last cleared each table, or everything. A reconnect counts as
clearing everything.

=back

It refers to nothing else, so anything may hold it strongly. A reconnect
passes the same object to the new Connection, so its notes outlive the old
lookup table.

=head2 The caller slot

Public APIs that may write or replace canonical row data set the slot to
their caller, unless it is already set, so the outermost such call is the one
recorded. It clears when they return:

    my $debug = $orm->debug;
    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};

No call stack is walked. Code that does its work further down passes the
public call's frame down and sets the slot there.

=head1 SYNOPSIS

    my $orm   = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
    my $debug = $orm->debug;

    my $frame = $debug->caller;    # [$package, $file, $line, $method] or undef

=head1 ATTRIBUTES

=over 4

=item $frame = $debug->caller

The public call in progress, or undef. Set with C<local> as shown above.

=back

=cut

sub init {
    my $self = shift;
    fieldhash my %notes;
    $self->{+NOTES}  = \%notes;
    $self->{+CLEARS} = {};
}

=head1 PUBLIC METHODS

=over 4

=item $debug->note_decanon($cause, \%row_data)

Notes that the hash stopped being canonical, and why (C<replaced> or
C<cache_cleared>), with the C<caller> slot's frame. Does nothing for undef.

=item $note = $debug->decanon(\%row_data)

The note: C<[$cause, $frame_or_undef]>, or undef.

    my $debug = DBIx::QuickORM::Debug->new;
    my $data  = {
        id   => 1,
        name => 'Ann',
    };
    {
        local $debug->{caller} = ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find'];
        $debug->note_decanon(replaced => $data);
    }

    my $note = $debug->decanon($data);
    # ['replaced', ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find']]

=back

=cut

sub decanon { my $n = $_[0]->{+NOTES}->{$_[1]} or return undef; $n->{decanon} }

sub note_decanon {
    my $self = shift;
    my ($cause, $data) = @_;
    $self->{+NOTES}->{$data}->{decanon} = [$cause, $self->{+CALLER}] if $data;
    return;
}

=over 4

=item $debug->note_deleted(\%row_data)

Notes the C<caller> slot's frame as the call that marked the hash deleted,
replacing any older note (undef when the slot is empty).

=item $frame = $debug->deleted_by(\%row_data)

That frame, or undef.

    my $debug = DBIx::QuickORM::Debug->new;
    my $data  = {
        id   => 1,
        name => 'Ann',
    };
    {
        local $debug->{caller} = ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'];
        $debug->note_deleted($data);
    }
    my $by = $debug->deleted_by($data);    # ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete']

    $debug->note_deleted($data);            # again, with no call in progress
    my $now = $debug->deleted_by($data);    # undef: the older frame is gone

=back

=cut

sub deleted_by { my $n = $_[0]->{+NOTES}->{$_[1]} or return undef; $n->{deleted_by} }

sub note_deleted {
    my $self = shift;
    my ($data) = @_;
    $self->{+NOTES}->{$data}->{deleted_by} = $self->{+CALLER};    # a delete a rollback undid must not lend its frame to a later one
    return;
}

=over 4

=item $debug->note_clear

=item $debug->note_clear($table)

Records the C<caller> slot as the call that cleared everything (which resets
every table's record) or the table, even when the slot is empty.

=item $frame = $debug->last_clear($table)

The call that last cleared the table or everything, or undef.

    my $debug = DBIx::QuickORM::Debug->new;
    {
        local $debug->{caller} = ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache'];
        $debug->note_clear;    # everything
    }
    $debug->note_clear('posts');    # one table, with no call in progress

    my $users = $debug->last_clear('users');    # ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache']
    my $posts = $debug->last_clear('posts');    # undef: a table's own record wins over an older clear of everything

=back

=cut

sub last_clear {
    my $self    = shift;
    my ($table) = @_;
    my $clears  = $self->{+CLEARS};
    return exists $clears->{$table} ? $clears->{$table} : $clears->{'*'};
}

sub note_clear {
    my $self = shift;
    my ($table) = @_;
    if   (defined $table) { $self->{+CLEARS}->{$table} = $self->{+CALLER} }
    else                  { $self->{+CLEARS}           = {'*' => $self->{+CALLER}} }
    return;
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
