package DBIx::QuickORM::Debug;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;
use Hash::Util::FieldHash qw/fieldhash/;

use DBIx::QuickORM::Util qw/user_call/;

use Object::HashBase qw{
    +caller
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

    $orm->clear_cache('users');
    my $frame = $debug->last_clear('users');    # [$package, $file, $line, 'DBIx::QuickORM::clear_cache']

B<NOTES:>

=over 4

=item 1.

Without C<debug>, the ORM builds no Debug object and C<< $orm->debug >> returns undef.

=item 2.

The ORM keeps the same Debug object when it reconnects, so the records made before the reconnect are still available.

=item 3.

The records are kept outside the row hashes, so they never appear in row data.

=back

For more details see L<DBIx::QuickORM/canon_status>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $frame = $debug->caller

Returns the call your code made into the ORM, as an arrayref,
C<[$package, $file, $line, $method]>. This is the frame that the records hold.
Returns undef if there is no such call.

    package My::RowCache;
    use parent 'DBIx::QuickORM::LookupTable::Identity';

    # Also says which call cleared the cache.
    sub forget {
        my $self = shift;
        if (my $debug = $self->debug) {
            my ($package, $file, $line, $method) = @{$debug->caller};
            warn "$method cleared the row cache at $file line $line\n";
        }
        return $self->SUPER::forget(@_);
    }

B<NOTES:>

=over 4

=item 1.

C<caller()> walks up the call stack to the first code outside of DBIx::QuickORM. So a write in the block of C<txn()> is recorded as that write, not as the C<txn()> call.

=item 2.

Packages under C<DBIx::QuickORM::> and lookup table classes count as the ORM's own code.

=back

=item @ret = $debug->with_caller(\@frame, sub { ... })

Runs the code with C<\@frame> as the call to record, so that a method of your
own that wraps the ORM can name its caller instead of itself. Returns what the
code returns, in the context C<with_caller()> was called in. Inside another
C<with_caller()>, the outer frame stays.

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

=back

=cut

sub init {
    my $self = shift;
    fieldhash my %notes;
    $self->{+NOTES}  = \%notes;
    $self->{+CLEARS} = {};
}

sub caller { $_[0]->{+CALLER} // user_call() }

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
    my $frame = ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find'];
    $debug->with_caller($frame, sub { $debug->note_decanon(replaced => $data) });

    my $note = $debug->decanon($data);
    # ['replaced', ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find']]

=back

=cut

sub decanon { my $n = $_[0]->{+NOTES}->{$_[1]} or return undef; $n->{decanon} }

sub note_decanon {
    my $self = shift;
    my ($cause, $data) = @_;
    $self->{+NOTES}->{$data}->{decanon} = [$cause, $self->caller] if $data;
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
    my $frame = ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'];
    $debug->with_caller($frame, sub { $debug->note_deleted($data) });
    my $by = $debug->deleted_by($data);    # ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete']

B<NOTES:>

=over 4

=item 1.

A new note replaces the old one.

=back

=back

=cut

sub deleted_by { my $n = $_[0]->{+NOTES}->{$_[1]} or return undef; $n->{deleted_by} }

sub note_deleted {
    my $self = shift;
    my ($data) = @_;
    $self->{+NOTES}->{$data}->{deleted_by} = $self->caller;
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
or as part of clearing everything. Returns undef if no clear was recorded.

    my $debug  = DBIx::QuickORM::Debug->new;
    my @frames = map { ['main', 'app.pl', $_, 'DBIx::QuickORM::clear_cache'] } 3, 9;
    $debug->with_caller($frames[0], sub { $debug->note_clear });             # everything
    $debug->with_caller($frames[1], sub { $debug->note_clear('posts') });    # one table

    my $users = $debug->last_clear('users');    # ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache']
    my $posts = $debug->last_clear('posts');    # ['main', 'app.pl', 9, 'DBIx::QuickORM::clear_cache']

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
    if   (defined $table) { $self->{+CLEARS}->{$table} = $self->caller }
    else                  { $self->{+CLEARS}           = {'*' => $self->caller} }
    return;
}

no Importer;    # imported functions are not methods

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
