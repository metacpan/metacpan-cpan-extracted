package DBIx::QuickORM::Debug;
use strict;
use warnings;

our $VERSION = '0.000034';

use Carp qw/croak/;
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

The record an ORM built with C<< debug => 1 >> keeps of who made a row hash
stop being canonical, who marked it deleted, and who last cleared each table.
The ORM shares it with its connection, lookup table, and row state.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm   = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
    my $debug = $orm->debug;

    my $frame = $debug->caller;    # [$package, $file, $line, $method] or undef

B<NOTES:>

=over 4

=item 1.

Without C<debug>, the ORM builds no Debug object and C<< $orm->debug >> returns undef.

=item 2.

A reconnect keeps the same object, so its notes outlive the old lookup table.

=item 3.

Notes are keyed by the row hash itself (a fieldhash), never stored in it.

=back

For more details see L<DBIx::QuickORM/canon_status>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $frame = $debug->caller

Returns the public call in progress as an arrayref, C<[$package, $file, $line, $method]>, or undef if there is none.

B<NOTES:>

=over 4

=item 1.

Each public method that may change canonical row data sets it while it runs, unless it is already set, so the outermost call is the one recorded. See C<with_caller()>.

=back

=item @ret = $debug->with_caller(\@frame, sub { ... })

Runs the code with C<caller> set to C<\@frame>, unless it is already set, and
returns what the code returns, in the caller's context.

B<Arguments:>

=over 4

=item 1.

\@frame - Required: C<[$package, $file, $line, $method]>, as C<< (caller(0))[0 .. 3] >> gives.

=item 2.

sub { ... } - Required: The work that may change canonical row data.

=back

    my $debug = $orm->debug;
    $debug->with_caller([(caller(0))[0 .. 3]], sub { $orm->clear_cache('users') });
    my $who = $debug->last_clear('users');    # names this frame

The faster, less safe form sets the slot with C<local>, as the distribution's
own hot paths do. It skips a sub call, but reaches into the object's hash:

    local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};

=back

=cut

sub init {
    my $self = shift;
    fieldhash my %notes;
    $self->{+NOTES}  = \%notes;
    $self->{+CLEARS} = {};
}

sub with_caller {
    my $self = shift;
    my ($frame, $code) = @_;
    croak "with_caller() takes a frame arrayref and a code reference" unless ref($frame) eq 'ARRAY' && ref($code) eq 'CODE';
    local $self->{+CALLER} = $frame                                   unless $self->{+CALLER};
    return $code->();
}

=pod

=over 4

=item $debug->note_decanon($cause, \%row_data)

Records that the hash stopped being canonical, the cause (C<replaced> or
C<cache_cleared>), and the C<caller> frame. Does nothing if the hash is undef.

=item $note = $debug->decanon(\%row_data)

Returns the note as C<[$cause, $frame_or_undef]>, or undef if there is none.

    my $debug = DBIx::QuickORM::Debug->new;
    my $data  = {id => 1, name => 'Ann'};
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

=pod

=over 4

=item $debug->note_deleted(\%row_data)

Records the C<caller> frame as the call that marked the hash deleted.

=item $frame = $debug->deleted_by(\%row_data)

Returns that frame, or undef if there is none.

    my $debug = DBIx::QuickORM::Debug->new;
    my $data  = {id => 1, name => 'Ann'};
    {
        local $debug->{caller} = ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'];
        $debug->note_deleted($data);
    }
    my $by = $debug->deleted_by($data);    # ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete']

B<NOTES:>

=over 4

=item 1.

A new note replaces the old one, even when no call is in progress (the frame is then undef).

=back

=back

=cut

sub deleted_by { my $n = $_[0]->{+NOTES}->{$_[1]} or return undef; $n->{deleted_by} }

sub note_deleted {
    my $self = shift;
    my ($data) = @_;
    $self->{+NOTES}->{$data}->{deleted_by} = $self->{+CALLER};    # a delete a rollback undid must not lend its frame to a later one
    return;
}

=pod

=over 4

=item $debug->note_clear

=item $debug->note_clear($table)

Records the C<caller> frame as the call that cleared everything, or one
table.

=item $frame = $debug->last_clear($table)

Returns the call that last cleared the table or everything, or undef.

    my $debug = DBIx::QuickORM::Debug->new;
    {
        local $debug->{caller} = ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache'];
        $debug->note_clear;    # everything
    }
    $debug->note_clear('posts');    # one table, with no call in progress

    my $users = $debug->last_clear('users');    # ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache']
    my $posts = $debug->last_clear('posts');    # undef, because the table's own record is newer

B<NOTES:>

=over 4

=item 1.

Clearing everything resets every table's record.

=item 2.

A reconnect counts as clearing everything.

=back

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
