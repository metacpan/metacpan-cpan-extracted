package DBIx::QuickORM::Debug;
use strict;
use warnings;

our $VERSION = '0.000039';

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

This object holds the debugging records of an ORM built with C<< debug => 1 >>.
For each row hash, it records which call made the hash stop being canonical
and which call marked it deleted. For each table, it records which call last
cleared it.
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

The ORM keeps the same Debug object when it reconnects, so the notes recorded before the reconnect are still available.

=item 3.

Notes are keyed by the row hash itself (a fieldhash), never stored in it.

=back

For more details see L<DBIx::QuickORM/canon_status>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $frame = $debug->caller

Returns the public call in progress as an arrayref, C<[$package, $file, $line, $method]>. Returns undef if no public call is in progress.

B<NOTES:>

=over 4

=item 1.

Each public method that may change canonical row data sets C<caller()> while the method runs, unless C<caller()> is already set, so the outermost call is the one recorded. See C<with_caller()>.

=back

=item @ret = $debug->with_caller(\@frame, sub { ... })

Runs the code and returns its return value, in the context C<with_caller()>
was called in. While the code runs, C<caller()> returns C<\@frame>, unless a
frame was already set.

B<Arguments:>

=over 4

=item 1.

\@frame - Required: C<[$package, $file, $line, $method]>, the first four values returned by C<caller(0)>.

=item 2.

sub { ... } - Required: The work that may change canonical row data.

=back

    my $debug = $orm->debug;
    $debug->with_caller([(caller(0))[0 .. 3]], sub { $orm->clear_cache('users') });
    my $who = $debug->last_clear('users');    # names this frame

A faster form sets the hash slot directly with C<local>. It saves a sub call,
but it depends on the object's internal layout:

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
C<cache_cleared>), and the frame from C<caller()>. Does nothing if the hash is undef.

=item $note = $debug->decanon(\%row_data)

Returns the note recorded by C<note_decanon()> for the hash, as C<[$cause, $frame_or_undef]>. Returns undef if no note was recorded.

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

Records the frame from C<caller()> as the call that marked the hash deleted.

=item $frame = $debug->deleted_by(\%row_data)

Returns the frame recorded by C<note_deleted()> for the hash. Returns undef if the hash has no such note.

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
    # a rolled-back delete must not pass its frame to a later delete
    $self->{+NOTES}->{$data}->{deleted_by} = $self->{+CALLER};
    return;
}

=pod

=over 4

=item $debug->note_clear

=item $debug->note_clear($table)

Records the frame from C<caller()> as the call that cleared everything, or one
table.

=item $frame = $debug->last_clear($table)

Returns the frame of the most recent call that cleared the table, either alone
or as part of clearing everything. Returns undef if no clear was recorded, or
if the most recent clear happened with no call in progress.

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
